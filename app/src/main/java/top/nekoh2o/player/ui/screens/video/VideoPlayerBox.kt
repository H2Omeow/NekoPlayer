package top.nekoh2o.player.ui.screens.video

import top.nekoh2o.player.ui.components.NekoDropdownMenu

import android.content.Context
import android.content.ContextWrapper
import android.content.pm.ActivityInfo
import android.media.AudioManager
import android.view.ViewGroup
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.MergingMediaSource
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.isActive
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.bilibili.BiliSession
import top.nekoh2o.player.data.bilibili.PlaySource
import top.nekoh2o.player.data.store.DanmakuSettings
import top.nekoh2o.player.data.store.PlayerSettings
import top.nekoh2o.player.i18n.NekoI18n.tr

private const val UA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

private val RetryableErrors = setOf(
    PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS,
    PlaybackException.ERROR_CODE_IO_UNSPECIFIED,
    PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED,
    PlaybackException.ERROR_CODE_DECODER_INIT_FAILED,
    PlaybackException.ERROR_CODE_DECODING_FAILED,
    PlaybackException.ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES,
    PlaybackException.ERROR_CODE_DECODING_FORMAT_UNSUPPORTED
)

/** B 站视频源需要的请求头；缺失会被 403。 */
private fun biliHeaders(): Map<String, String> {
    val headers = mutableMapOf(
        "Referer" to "https://www.bilibili.com/",
        "Origin" to "https://www.bilibili.com",
        "User-Agent" to UA,
        "Accept" to "*/*",
        // B 站 CDN 对没有 Range 的请求会直接返回 567/403，必须带上初始 Range
        "Range" to "bytes=0-"
    )
    val cookie = runCatching { BiliSession.cookieHeader() }.getOrDefault("")
    if (cookie.isNotBlank()) headers["Cookie"] = cookie
    return headers
}

/** 播放器的暂停状态和恢复入口，供视频页收起播放器、显示「继续播放」条时使用。 */
@Stable
class VideoPlayerHandle {
    /** 用户暂停或已播放完毕；缓冲中不算暂停。 */
    var paused by mutableStateOf(false)
        internal set
    var ended by mutableStateOf(false)
        internal set
    internal var onResume: () -> Unit = {}
    internal var readPosition: () -> Long? = { null }

    fun resume() = onResume()

    /** 此刻的播放进度；播放器还没建好时为 null。 */
    fun currentPosition(): Long? = readPosition()
}

private const val LONG_PRESS_MS = 420L

@OptIn(UnstableApi::class)
@Composable
fun VideoPlayerBox(
    source: PlaySource?,
    title: String,
    danmaku: List<DanmakuItem>,
    danmakuSettings: DanmakuSettings,
    playerSettings: PlayerSettings,
    startPositionMs: Long,
    fullscreen: Boolean,
    onToggleFullscreen: () -> Unit,
    onBack: () -> Unit,
    onEnded: () -> Unit,
    onProgress: (positionMs: Long, durationMs: Long) -> Unit,
    onOpenDanmakuSettings: () -> Unit,
    onOpenPlayerSettings: () -> Unit,
    onSelectQuality: (Int) -> Unit = {},
    onFatalError: () -> Unit = {},
    /** 连播放地址都没取到时的原因，点画面重试。 */
    loadError: String? = null,
    onRetryLoad: () -> Unit = {},
    onToggleDanmaku: (Boolean) -> Unit = {},
    handle: VideoPlayerHandle = remember { VideoPlayerHandle() },
    /** 播放器正在收起（高度小于完整高度）：不显示控制条，也不响应亮度/音量滑动。 */
    collapsing: Boolean = false,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val activity = remember(context) { context.findActivity() }

    val dataSource = remember {
        val http = DefaultHttpDataSource.Factory()
            .setDefaultRequestProperties(biliHeaders())
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(20_000)
            .setReadTimeoutMs(20_000)
        DefaultDataSource.Factory(context, http)
    }
    val exo = remember {
        ExoPlayer.Builder(context)
            .setMediaSourceFactory(DefaultMediaSourceFactory(dataSource))
            // 申请音频焦点：开始放视频时后台音乐会暂停，不再两路声音叠在一起（叠加后响处容易削波破音）
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                    .build(),
                true
            )
            .build()
            .apply {
                repeatMode = Player.REPEAT_MODE_OFF
                playWhenReady = true
                setHandleAudioBecomingNoisy(true)
            }
    }
    DisposableEffect(exo) {
        onDispose { exo.release() }
    }

    var isPlaying by remember { mutableStateOf(false) }
    var durationMs by remember { mutableLongStateOf(0L) }
    var positionMs by remember { mutableLongStateOf(startPositionMs) }
    var bufferedMs by remember { mutableLongStateOf(0L) }
    var buffering by remember { mutableStateOf(true) }
    var errorText by remember { mutableStateOf<String?>(null) }
    var ended by remember { mutableStateOf(false) }
    var speed by remember { mutableFloatStateOf(playerSettings.defaultSpeed) }

    // 监听器和手势识别器都只创建一次，里面要用到最新的回调、设置和收起状态
    val currentOnEnded by rememberUpdatedState(onEnded)
    val currentOnFatalError by rememberUpdatedState(onFatalError)
    val currentOnProgress by rememberUpdatedState(onProgress)
    val currentLoadError by rememberUpdatedState(loadError)
    val currentOnRetryLoad by rememberUpdatedState(onRetryLoad)
    val currentSettings by rememberUpdatedState(playerSettings)
    val currentCollapsing by rememberUpdatedState(collapsing)

    // 播放器事件
    DisposableEffect(exo) {
        val listener = object : Player.Listener {
            override fun onPlaybackStateChanged(state: Int) {
                buffering = state == Player.STATE_BUFFERING
                // 播完后往回拖进度会离开 ENDED，「已播放完毕」要跟着消失
                ended = state == Player.STATE_ENDED
                if (ended) currentOnEnded()
                if (state == Player.STATE_READY) {
                    errorText = null
                    durationMs = exo.duration.coerceAtLeast(0L)
                }
            }

            override fun onIsPlayingChanged(playing: Boolean) {
                isPlaying = playing
            }

            override fun onEvents(player: Player, events: Player.Events) {
                val finished = player.playbackState == Player.STATE_ENDED
                handle.ended = finished
                handle.paused = finished || !player.playWhenReady
            }

            override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                errorText = error.errorCodeName + "：" + (error.message ?: tr("播放失败"))
                buffering = false
                // 直链失效、或本机解不了这一档（如 4K）时，交给上层换链接并降一档清晰度
                if (error.errorCode in RetryableErrors) currentOnFatalError()
            }
        }
        exo.addListener(listener)
        // 切到另一个视频会换一个播放器，别把上一个的暂停状态带过来
        handle.paused = false
        handle.ended = false
        handle.readPosition = { exo.currentPosition.coerceAtLeast(0L) }
        handle.onResume = {
            if (exo.playbackState == Player.STATE_ENDED) {
                ended = false
                exo.seekTo(0)
            }
            exo.play()
        }
        onDispose {
            exo.removeListener(listener)
            handle.onResume = {}
            handle.readPosition = { null }
        }
    }

    // 媒体源切换：只在首次使用导航带入的进度，之后换源/重试都从当前位置继续
    var startConsumed by remember { mutableStateOf(false) }
    LaunchedEffect(source?.url, source?.audioUrl) {
        val src = source ?: return@LaunchedEffect
        val resumeAt = when {
            !startConsumed && startPositionMs > 0 -> startPositionMs
            else -> exo.currentPosition.coerceAtLeast(0L)
        }
        startConsumed = true
        ended = false
        errorText = null
        if (src.audioUrl.isNotEmpty()) {
            // DASH：视频和音频是两条 fMP4，各自按字节范围加载，合成一个播放源
            val progressive = ProgressiveMediaSource.Factory(dataSource)
            exo.setMediaSource(
                MergingMediaSource(
                    true,
                    true,
                    progressive.createMediaSource(MediaItem.fromUri(src.url)),
                    progressive.createMediaSource(MediaItem.fromUri(src.audioUrl))
                )
            )
        } else {
            exo.setMediaItem(MediaItem.fromUri(src.url))
        }
        exo.prepare()
        if (resumeAt > 0) exo.seekTo(resumeAt)
        exo.playWhenReady = true
        exo.setPlaybackSpeed(speed)
    }

    // 播放进度轮询（驱动控制条与弹幕层）
    LaunchedEffect(exo) {
        while (isActive) {
            positionMs = exo.currentPosition.coerceAtLeast(0L)
            bufferedMs = exo.bufferedPosition.coerceAtLeast(0L)
            if (exo.duration > 0) durationMs = exo.duration
            delay(120)
        }
    }

    // 进度回传（每 2 秒一次，供历史记录落盘）
    LaunchedEffect(exo) {
        while (isActive) {
            delay(2000)
            if (durationMs > 0) currentOnProgress(positionMs, durationMs)
        }
    }

    // 播放中常亮，离开页面时恢复
    DisposableEffect(isPlaying) {
        activity?.window?.let { w ->
            if (isPlaying) w.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            else w.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        onDispose {
            activity?.window?.let { w ->
                w.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                w.attributes = w.attributes.apply { screenBrightness = -1f }
            }
        }
    }

    var controlsVisible by remember { mutableStateOf(true) }
    var seekPreviewMs by remember { mutableStateOf<Long?>(null) }
    var gestureHint by remember { mutableStateOf<String?>(null) }
    var hintValue by remember { mutableFloatStateOf(0f) }
    var draggingBrightness by remember { mutableStateOf(false) }
    var speedBeforeBoost by remember { mutableFloatStateOf(1f) }
    // 双击快进/后退的提示没有「松手」时机，显示一会儿自己消失
    var seekHint by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(seekHint) {
        if (seekHint != null) {
            delay(800)
            seekHint = null
        }
    }

    // 拖进度条或开着菜单时不自动隐藏控制条
    var menuOpen by remember { mutableStateOf(false) }
    val holdControls = seekPreviewMs != null || menuOpen
    LaunchedEffect(controlsVisible, isPlaying, holdControls) {
        if (controlsVisible && isPlaying && !holdControls) {
            delay((playerSettings.autoHideControlsSec.coerceIn(1, 12) * 1000).toLong())
            controlsVisible = false
        }
    }

    val audioManager = remember { context.getSystemService(Context.AUDIO_SERVICE) as AudioManager }

    Box(
        modifier
            .background(Color.Black)
            .pointerInput(Unit) {
                detectVideoGestures(
                    longPressMillis = LONG_PRESS_MS,
                    boostEnabled = { currentSettings.longPressSpeed > 1f },
                    dragEnabled = { !currentCollapsing },
                    onTap = {
                        if (errorText != null) {
                            // 出错后播放器仍保留当前播放源（DASH 时是合并后的音视频），原地重新准备即可
                            errorText = null
                            exo.prepare()
                            exo.playWhenReady = true
                        } else if (currentLoadError != null) {
                            currentOnRetryLoad()
                        } else if (currentCollapsing) {
                            // 收起途中没有控制条，点画面就是继续播放（随后自动展开）
                            handle.resume()
                        } else {
                            controlsVisible = !controlsVisible
                        }
                    },
                    onDoubleTap = { offset ->
                        val half = size.width / 2f
                        val step = currentSettings.doubleTapSeekSec.coerceIn(3, 60) * 1000L
                        if (offset.x < half * 0.72f) {
                            exo.seekTo((exo.currentPosition - step).coerceAtLeast(0))
                            seekHint = tr("◀◀ 后退 {seconds} 秒", "seconds" to step / 1000)
                        } else if (offset.x > size.width - half * 0.72f) {
                            exo.seekTo((exo.currentPosition + step).coerceAtMost(durationMs.coerceAtLeast(0)))
                            seekHint = tr("快进 {seconds} 秒 ▶▶", "seconds" to step / 1000)
                        } else {
                            if (handle.paused) handle.resume() else exo.pause()
                        }
                    },
                    onBoostStart = {
                        speedBeforeBoost = speed
                        speed = currentSettings.longPressSpeed
                        exo.setPlaybackSpeed(speed)
                        gestureHint = tr("{speed}× 倍速播放中", "speed" to speed)
                    },
                    onBoostEnd = {
                        speed = speedBeforeBoost
                        exo.setPlaybackSpeed(speed)
                        gestureHint = null
                    },
                    onDragStart = { offset ->
                        draggingBrightness = offset.x < size.width / 2f
                        hintValue = if (draggingBrightness) {
                            activity?.window?.attributes?.screenBrightness?.takeIf { it > 0f } ?: 0.5f
                        } else {
                            audioManager.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat() /
                                audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                        }
                    },
                    onDragEnd = { gestureHint = null },
                    onDrag = { dragAmount ->
                        val delta = -dragAmount / size.height * currentSettings.gestureSensitivity
                        val window = activity?.window
                        if (!draggingBrightness) {
                            val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                            val nextRatio = (hintValue + delta * 1.4f).coerceIn(0f, 1f)
                            audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, (nextRatio * max).toInt(), 0)
                            hintValue = nextRatio
                            gestureHint = tr("音量 {percent}%", "percent" to (nextRatio * 100).toInt())
                        } else if (window != null) {
                            val next = (hintValue + delta * 1.4f).coerceIn(0.02f, 1f)
                            window.attributes = window.attributes.apply { screenBrightness = next }
                            hintValue = next
                            gestureHint = tr("亮度 {percent}%", "percent" to (next * 100).toInt())
                        }
                    }
                )
            }
    ) {
        AndroidView(
            factory = { ctx ->
                PlayerView(ctx).apply {
                    player = exo
                    useController = false
                    resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                    setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
                    layoutParams = ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT
                    )
                    setBackgroundColor(android.graphics.Color.BLACK)
                }
            },
            modifier = Modifier.fillMaxSize(),
            onRelease = { it.player = null }
        )

        // 弹幕层（在画面之上、控制条之下）
        DanmakuOverlay(
            items = danmaku,
            settings = danmakuSettings,
            positionProvider = { positionMs },
            modifier = Modifier.fillMaxSize().padding(horizontal = 6.dp, vertical = 2.dp)
        )

        // 顶部/底部渐隐遮罩 + 控制条
        AnimatedVisibility(visible = controlsVisible && !collapsing, enter = fadeIn(), exit = fadeOut()) {
            Box(Modifier.fillMaxSize()) {
                Box(
                    Modifier
                        .fillMaxSize()
                        .background(
                            Brush.verticalGradient(
                                0f to Color.Black.copy(alpha = 0.55f),
                                0.28f to Color.Transparent,
                                0.62f to Color.Transparent,
                                1f to Color.Black.copy(alpha = 0.78f)
                            )
                        )
                )
                PlayerChrome(
                    title = title,
                    isPlaying = !handle.paused,
                    positionMs = seekPreviewMs ?: positionMs,
                    durationMs = durationMs,
                    bufferedMs = bufferedMs,
                    speed = speed,
                    qualityLabel = source?.qualityLabel.orEmpty().ifBlank { tr("自动") },
                    acceptQuality = source?.acceptQuality.orEmpty(),
                    acceptLabels = source?.acceptLabels.orEmpty(),
                    onSelectQuality = onSelectQuality,
                    danmakuOn = danmakuSettings.enabled,
                    fullscreen = fullscreen,
                    onBack = onBack,
                    onTogglePlay = { if (handle.paused) handle.resume() else exo.pause() },
                    onSeekPreview = { seekPreviewMs = it },
                    onSeek = { ms ->
                        // 先把显示的进度挪过去，不然松手后圆点会闪回原来的位置
                        positionMs = ms
                        exo.seekTo(ms)
                    },
                    onToggleDanmaku = onToggleDanmaku,
                    onOpenDanmakuSettings = onOpenDanmakuSettings,
                    onSpeed = { next ->
                        speed = next
                        exo.setPlaybackSpeed(next)
                    },
                    onMenuOpen = { menuOpen = it },
                    onToggleFullscreen = onToggleFullscreen,
                    onOpenPlayerSettings = onOpenPlayerSettings
                )
            }
        }

        val problem = errorText ?: loadError
        if (buffering && problem == null) {
            CircularProgressIndicator(
                color = MaterialTheme.colorScheme.primary,
                strokeWidth = 3.dp,
                modifier = Modifier.align(Alignment.Center).size(36.dp)
            )
        }

        if (problem != null) {
            Column(
                Modifier
                    .align(Alignment.Center)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Color.Black.copy(alpha = 0.72f))
                    .padding(20.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Icon(Icons.Filled.CloudOff, null, tint = Color.White.copy(alpha = 0.8f), modifier = Modifier.size(30.dp))
                Spacer(Modifier.height(8.dp))
                Text(problem, color = Color.White, style = MaterialTheme.typography.bodySmall)
                Spacer(Modifier.height(12.dp))
                Text(
                    tr("点击重试"),
                    color = MaterialTheme.colorScheme.primary,
                    style = MaterialTheme.typography.labelLarge,
                    modifier = Modifier
                        .clip(RoundedCornerShape(50))
                        .background(Color.White.copy(alpha = 0.12f))
                        .padding(horizontal = 16.dp, vertical = 6.dp)
                )
            }
        }

        (gestureHint ?: seekHint)?.let { hint ->
            Box(
                Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 16.dp)
                    .clip(RoundedCornerShape(50))
                    .background(Color.Black.copy(alpha = 0.6f))
                    .padding(horizontal = 14.dp, vertical = 6.dp)
            ) {
                Text(hint, color = Color.White, style = MaterialTheme.typography.labelMedium)
            }
        }

        if (ended) {
            Box(
                Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f)),
                contentAlignment = Alignment.Center
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(tr("已播放完毕"), color = Color.White, style = MaterialTheme.typography.titleMedium)
                    Spacer(Modifier.height(10.dp))
                    Text(
                        tr("重新播放"),
                        color = MaterialTheme.colorScheme.onPrimary,
                        style = MaterialTheme.typography.labelLarge,
                        modifier = Modifier
                            .clip(RoundedCornerShape(50))
                            .background(MaterialTheme.colorScheme.primary)
                            .clickableNoRipple {
                                ended = false
                                exo.seekTo(0)
                                exo.play()
                            }
                            .padding(horizontal = 20.dp, vertical = 8.dp)
                    )
                }
            }
        }
    }
}

private fun Modifier.clickableNoRipple(onClick: () -> Unit): Modifier =
    this.then(Modifier.pointerInput(Unit) { detectTapGestures { onClick() } })

private val SpeedSteps = listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f, 3f)

private fun speedText(speed: Float): String =
    if (speed == speed.toInt().toFloat()) "${speed.toInt()}×" else "${speed}×"

/** 控制条上的时间；刚开始播放时是 0:00，而不是「--:--」。 */
private fun clockText(ms: Long): String = if (ms < 1000) "0:00" else formatPosition(ms)

/**
 * 控制条。竖屏小窗里上面一行是返回、清晰度、倍速、更多，下面一行是播放、进度、时间、全屏，中间完全留给画面；
 * 标题和弹幕开关在小窗下方就有，只有全屏时才放进来。
 */
@Composable
internal fun PlayerChrome(
    title: String,
    isPlaying: Boolean,
    positionMs: Long,
    durationMs: Long,
    bufferedMs: Long,
    speed: Float,
    qualityLabel: String,
    acceptQuality: List<Int>,
    acceptLabels: List<String>,
    onSelectQuality: (Int) -> Unit,
    danmakuOn: Boolean,
    fullscreen: Boolean,
    onBack: () -> Unit,
    onTogglePlay: () -> Unit,
    onSeekPreview: (Long?) -> Unit,
    onSeek: (Long) -> Unit,
    onToggleDanmaku: (Boolean) -> Unit,
    onOpenDanmakuSettings: () -> Unit,
    onSpeed: (Float) -> Unit,
    onMenuOpen: (Boolean) -> Unit,
    onToggleFullscreen: () -> Unit,
    onOpenPlayerSettings: () -> Unit
) {
    val qualities = remember(acceptQuality, acceptLabels) {
        acceptQuality.mapIndexed { i, qn ->
            qn to (acceptLabels.getOrNull(i)?.takeIf { it.isNotBlank() } ?: "${qn}P")
        }
    }
    val speeds = SpeedSteps.map { it to speedText(it) }
    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 2.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.Filled.ArrowBackIosNew, tr("返回"), tint = Color.White, modifier = Modifier.size(18.dp))
            }
            if (fullscreen) {
                Text(
                    title,
                    color = Color.White,
                    style = MaterialTheme.typography.bodyMedium,
                    maxLines = 1,
                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
            } else {
                Spacer(Modifier.weight(1f))
                ChromeMenu(qualityLabel, tr("选择清晰度"), qualities, onSelectQuality, onMenuOpen)
                ChromeMenu(speedText(speed), tr("倍速"), speeds, onSpeed, onMenuOpen)
            }
            IconButton(onClick = onOpenPlayerSettings) {
                Icon(Icons.Outlined.MoreVert, tr("更多"), tint = Color.White)
            }
        }
        Spacer(Modifier.weight(1f))
        Row(
            Modifier.fillMaxWidth().padding(horizontal = if (fullscreen) 12.dp else 4.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onTogglePlay) {
                Icon(
                    if (isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                    if (isPlaying) tr("暂停") else tr("播放"),
                    tint = Color.White
                )
            }
            VideoSeekBar(
                positionMs = positionMs,
                bufferedMs = bufferedMs,
                durationMs = durationMs,
                onPreview = onSeekPreview,
                onSeek = onSeek,
                modifier = Modifier.weight(1f)
            )
            Text(
                "${clockText(positionMs)} / ${formatPosition(durationMs)}",
                color = Color.White.copy(alpha = 0.92f),
                style = MaterialTheme.typography.labelSmall,
                maxLines = 1,
                modifier = Modifier.padding(start = 6.dp)
            )
            if (fullscreen) {
                Spacer(Modifier.width(8.dp))
                IconButton(onClick = { onToggleDanmaku(!danmakuOn) }) {
                    Icon(
                        if (danmakuOn) Icons.Filled.Subtitles else Icons.Outlined.SubtitlesOff,
                        tr("显示弹幕"),
                        tint = if (danmakuOn) MaterialTheme.colorScheme.primary else Color.White.copy(alpha = 0.7f)
                    )
                }
                IconButton(onClick = onOpenDanmakuSettings) {
                    Icon(Icons.Outlined.Tune, tr("弹幕设置"), tint = Color.White)
                }
                ChromeMenu(qualityLabel, tr("选择清晰度"), qualities, onSelectQuality, onMenuOpen)
                ChromeMenu(speedText(speed), tr("倍速"), speeds, onSpeed, onMenuOpen)
            }
            IconButton(onClick = onToggleFullscreen) {
                Icon(
                    if (fullscreen) Icons.Filled.FullscreenExit else Icons.Filled.Fullscreen,
                    if (fullscreen) tr("退出全屏") else tr("全屏"),
                    tint = Color.White
                )
            }
        }
    }
}

/** 控制条上的文字按钮，点开是一个单选菜单（清晰度、倍速）。 */
@Composable
private fun <T> ChromeMenu(
    label: String,
    description: String,
    options: List<Pair<T, String>>,
    onSelect: (T) -> Unit,
    onOpen: (Boolean) -> Unit
) {
    var expanded by remember { mutableStateOf(false) }
    fun show(open: Boolean) {
        expanded = open
        onOpen(open)
    }
    Box {
        Box(
            Modifier
                .height(40.dp)
                .clip(RoundedCornerShape(50))
                .clickable(enabled = options.size > 1, role = Role.Button, onClickLabel = description) { show(true) }
                .padding(horizontal = 10.dp),
            contentAlignment = Alignment.Center
        ) {
            Text(label, color = Color.White, style = MaterialTheme.typography.labelMedium, maxLines = 1)
        }
        NekoDropdownMenu(expanded = expanded, onDismissRequest = { show(false) }) {
            options.forEach { (value, text) ->
                DropdownMenuItem(
                    text = {
                        Text(text, color = if (text == label) MaterialTheme.colorScheme.primary else Color.Unspecified)
                    },
                    onClick = { show(false); onSelect(value) }
                )
            }
        }
    }
}

private fun Context.findActivity(): ComponentActivity? {
    var ctx: Context? = this
    while (ctx is ContextWrapper) {
        if (ctx is ComponentActivity) return ctx
        ctx = ctx.baseContext
    }
    return null
}
