package top.nekoh2o.player.ui.screens.video

import android.content.Context
import androidx.annotation.OptIn
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.VideoSize
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import top.nekoh2o.player.audio.TempoRenderersFactory
import top.nekoh2o.player.data.bilibili.BiliClient
import top.nekoh2o.player.data.bilibili.BiliSession
import top.nekoh2o.player.data.bilibili.PlaySource
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.playback.ExoSide
import top.nekoh2o.player.playback.SoundSide
import top.nekoh2o.player.playback.TransferMeter

private val RetryableErrors = setOf(
    PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
    PlaybackException.ERROR_CODE_IO_UNSPECIFIED,
    PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
    PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
    PlaybackException.ERROR_CODE_DECODING_FAILED,
    PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES,
    PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED
)

/** 给人看的一句话，错误码只进日志。2 开头是取数据，4 开头是解码。 */
internal fun videoProblem(code: Int): String = when (code) {
    in 2000..2999 -> tr("网络不太好，视频没加载出来")
    in 4000..4999 -> tr("这台手机放不了这种格式的视频。")
    else -> tr("播放失败")
}

private val VideoAudio = AudioAttributes.Builder()
    .setUsage(C.USAGE_MEDIA)
    .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
    .build()

/** B 站视频源需要的请求头；缺失会被 403。 */
private fun biliHeaders(live: Boolean = false): Map<String, String> {
    val headers = mutableMapOf(
        "Referer" to "https://www.bilibili.com/",
        "Origin" to "https://www.bilibili.com",
        "User-Agent" to BiliClient.USER_AGENT,
        "Accept" to "*/*",
        // B 站 CDN 对没有 Range 的请求会直接返回 567/403，必须带上初始 Range
        "Range" to "bytes=0-"
    )
    if (live) {
        // 直播没有头尾，谈不上从哪个字节开始
        headers.remove("Range")
        headers["Referer"] = "https://live.bilibili.com/"
        headers["Origin"] = "https://live.bilibili.com"
    }
    val cookie = runCatching { BiliSession.cookieHeader() }.getOrDefault("")
    if (cookie.isNotBlank()) headers["Cookie"] = cookie
    return headers
}

/**
 * 视频播放器本体和它的状态。不属于任何页面：离开视频页后继续播放，
 * 回来时画面重新接上即可。由 [VideoSession] 创建和释放。
 */
@OptIn(UnstableApi::class)
@Stable
class VideoCore(context: Context, scope: CoroutineScope, defaultSpeed: Float) {
    private val meter = TransferMeter()
    private val dataSource = network(context, live = false)

    private fun network(context: Context, live: Boolean) = DefaultDataSource.Factory(
        context,
        DefaultHttpDataSource.Factory()
            .setDefaultRequestProperties(biliHeaders(live))
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(if (live) 8_000 else 20_000)
            .setReadTimeoutMs(if (live) 10_000 else 20_000)
            .setTransferListener(meter)
    )

    val exo: ExoPlayer = ExoPlayer.Builder(context, TempoRenderersFactory(context))
        .setMediaSourceFactory(DefaultMediaSourceFactory(dataSource))
        // 申请音频焦点：开始放视频时后台音乐会暂停，不再两路声音叠在一起（叠加后响处容易削波破音）
        .setAudioAttributes(VideoAudio, true)
        .build()
        .apply {
            repeatMode = Player.REPEAT_MODE_OFF
            playWhenReady = true
            setHandleAudioBecomingNoisy(true)
            setPlaybackSpeed(defaultSpeed)
        }

    /** 声音要换给音乐播放器时用。 */
    internal val sound: SoundSide = ExoSide(exo)

    /** 正在出画面和声音；缓冲时为 false。 */
    var isPlaying by mutableStateOf(false)
        private set
    /** 用户暂停或已播放完毕；缓冲中不算暂停。 */
    var paused by mutableStateOf(false)
        private set
    var ended by mutableStateOf(false)
        private set
    var buffering by mutableStateOf(true)
        private set
    var errorText by mutableStateOf<String?>(null)
        private set
    var durationMs by mutableLongStateOf(0L)
        private set
    var positionMs by mutableLongStateOf(0L)
        private set
    var bufferedMs by mutableLongStateOf(0L)
        private set
    /** 缓冲时的下载速度，字节/秒。 */
    var bytesPerSecond by mutableLongStateOf(0L)
        private set
    var speed by mutableFloatStateOf(defaultSpeed)
        private set
    /** 画面的宽高比；还没出画面时为 null。 */
    var aspect by mutableStateOf<Float?>(null)
        private set

    internal var onEnded: () -> Unit = {}
    internal var onPaused: () -> Unit = {}
    internal var onPlaying: () -> Unit = {}
    internal var onFatalError: () -> Unit = {}
    /** 出了任何错；直播断了不管什么原因都要重连。 */
    internal var onError: () -> Unit = {}

    private var hasSource = false

    private val listener = object : Player.Listener {
        override fun onPlaybackStateChanged(state: Int) {
            buffering = state == Player.STATE_BUFFERING
            // 播完后往回拖进度会离开 ENDED，「已播放完毕」要跟着消失
            ended = state == Player.STATE_ENDED
            if (state == Player.STATE_READY) {
                errorText = null
                durationMs = exo.duration.coerceAtLeast(0L)
            }
            if (ended) onEnded()
        }

        override fun onIsPlayingChanged(playing: Boolean) {
            isPlaying = playing
            if (playing) onPlaying()
        }

        override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
            if (!playWhenReady && hasSource) onPaused()
        }

        override fun onEvents(player: Player, events: Player.Events) {
            paused = player.playbackState == Player.STATE_ENDED || !player.playWhenReady
            readClock()
        }

        override fun onVideoSizeChanged(size: VideoSize) {
            if (size.width > 0 && size.height > 0) aspect = size.width * size.pixelWidthHeightRatio / size.height
        }

        override fun onPlayerError(error: PlaybackException) {
            AppLog.warn("video", "视频放不了：${error.errorCodeName}", error)
            errorText = videoProblem(error.errorCode)
            buffering = false
            // 直链失效、或本机解不了这一档（如 4K）时，交给上层换链接并降一档清晰度
            if (error.errorCode in RetryableErrors) onFatalError()
            onError()
        }
    }

    init {
        exo.addListener(listener)
        // 播放进度轮询（驱动控制条与弹幕层）
        scope.launch {
            while (isActive) {
                if (hasSource) readClock()
                if (buffering) bytesPerSecond = meter.bytesPerSecond()
                delay(if (isPlaying) 120 else 400)
            }
        }
    }

    private fun readClock() {
        if (!hasSource) return
        positionMs = exo.currentPosition.coerceAtLeast(0L)
        bufferedMs = exo.bufferedPosition.coerceAtLeast(0L)
        if (exo.duration > 0) durationMs = exo.duration
    }

    /** 换成 [source] 并从 [startMs] 开始放。 */
    fun load(source: PlaySource, startMs: Long, play: Boolean = true) {
        ended = false
        errorText = null
        hasSource = true
        if (source.audioUrl.isNotEmpty()) {
            // DASH：视频和音频是两条 fMP4，各自按字节范围加载，合成一个播放源
            val progressive = ProgressiveMediaSource.Factory(dataSource)
            exo.setMediaSource(
                MergingMediaSource(
                    true,
                    true,
                    progressive.createMediaSource(MediaItem.fromUri(source.url)),
                    progressive.createMediaSource(MediaItem.fromUri(source.audioUrl))
                )
            )
        } else {
            exo.setMediaItem(MediaItem.fromUri(source.url))
        }
        exo.prepare()
        if (startMs > 0) exo.seekTo(startMs)
        positionMs = startMs
        exo.playWhenReady = play
        exo.setPlaybackSpeed(speed)
    }

    /** 放直播流。每次都从最新的画面开始，没有进度可言。 */
    fun loadLive(context: Context, url: String) {
        ended = false
        errorText = null
        hasSource = true
        exo.setMediaSource(DefaultMediaSourceFactory(network(context, live = true)).createMediaSource(MediaItem.fromUri(url)))
        exo.prepare()
        exo.playWhenReady = true
        changeSpeed(1f)
    }

    /** 不再下载，画面停在最后一帧。 */
    fun halt() = exo.stop()

    /** 已经下载好、还没放出来的有多长；直播里这就是比现场慢了多少。 */
    val aheadMs: Long get() = if (hasSource) exo.totalBufferedDuration else 0

    /** 停下当前内容，等下一个地址（切分 P、换剧情）；画面留黑。 */
    fun clear() {
        hasSource = false
        exo.stop()
        exo.clearMediaItems()
        ended = false
        errorText = null
        aspect = null
        buffering = true
        positionMs = 0
        durationMs = 0
        bufferedMs = 0
    }

    /** 播完后再点就从头放。 */
    fun resume() {
        if (exo.playbackState == Player.STATE_ENDED) {
            ended = false
            exo.seekTo(0)
        }
        exo.play()
    }

    fun pause() = exo.pause()

    fun togglePlay() = if (paused) resume() else pause()

    fun seekTo(ms: Long) {
        // 先把显示的进度挪过去，不然松手后圆点会闪回原来的位置
        positionMs = ms
        exo.seekTo(ms)
    }

    fun changeSpeed(value: Float) {
        speed = value
        exo.setPlaybackSpeed(value)
    }

    /** 出错后播放器仍保留当前播放源（DASH 时是合并后的音视频），原地重新准备即可。 */
    fun retry() {
        errorText = null
        exo.prepare()
        exo.playWhenReady = true
    }

    /** 此刻的播放进度，比 [positionMs] 更准。 */
    fun currentPosition(): Long = if (hasSource) exo.currentPosition.coerceAtLeast(0L) else positionMs

    /** 换声音时音乐会静音跑一小会儿，这时不能让它抢走音频焦点。 */
    internal fun shareFocus(shared: Boolean) = exo.setAudioAttributes(VideoAudio, !shared)

    /** 声音还给视频自己管。 */
    internal fun ownSound() {
        sound.setGain(1f)
        shareFocus(false)
    }

    fun release() {
        hasSource = false
        exo.removeListener(listener)
        exo.release()
    }
}
