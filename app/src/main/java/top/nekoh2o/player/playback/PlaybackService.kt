package top.nekoh2o.player.playback

import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CoroutineScope
import top.nekoh2o.player.i18n.NekoI18n.tr

import top.nekoh2o.player.data.net.CookieStore

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.Uri
import android.os.Bundle
import androidx.core.app.ServiceCompat
import androidx.media3.common.AudioAttributes
import androidx.media3.common.AuxEffectInfo
import androidx.media3.common.C
import androidx.media3.common.ForwardingPlayer
import androidx.media3.common.Player
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.ResolvingDataSource
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.RenderersFactory
import androidx.media3.exoplayer.audio.MediaCodecAudioRenderer
import androidx.media3.exoplayer.mediacodec.MediaCodecSelector
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.video.MediaCodecVideoRenderer
import androidx.media3.session.CommandButton
import androidx.media3.session.DefaultMediaNotificationProvider
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService
import androidx.media3.session.SessionCommand
import androidx.media3.session.SessionResult
import com.google.common.collect.ImmutableList
import com.google.common.util.concurrent.Futures
import com.google.common.util.concurrent.ListenableFuture
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import top.nekoh2o.player.MainActivity
import top.nekoh2o.player.PlayerApp
import top.nekoh2o.player.R
import top.nekoh2o.player.audio.NativeAudioProcessor
import top.nekoh2o.player.audio.SpectrumAudioSink
import top.nekoh2o.player.audio.SystemAudioEffectsManager
import top.nekoh2o.player.audio.audioSink
import top.nekoh2o.player.data.cache.MusicCache
import top.nekoh2o.player.data.local.isLocal
import top.nekoh2o.player.data.model.AudioEffectEngine
import top.nekoh2o.player.data.model.AudioEffectSettings
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.DownloadIndex
import top.nekoh2o.player.data.repo.MusicRepository
import top.nekoh2o.player.data.stats.StatsCenter
import top.nekoh2o.player.data.storage.StorageCenter
import top.nekoh2o.player.data.store.SettingsStore
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.social.SocialPush
import top.nekoh2o.player.ui.PlayMode
import top.nekoh2o.player.widget.Widgets
import android.os.Handler
import android.os.Looper
import android.util.Log
import java.io.File
import kotlin.math.max

@UnstableApi
class PlaybackService : MediaSessionService() {

    private var mediaSession: MediaSession? = null
    private var exoPlayer: ExoPlayer? = null
    private val fadeHandler = Handler(Looper.getMainLooper())
    private var fadeRunnable: Runnable? = null
    private var fadeToken = 0
    private var fadeMode = FadeMode.NONE
    private var pendingFadeIn = false
    private var userVolume = 1f
    private val repo = MusicRepository()
    private var audioEffectsManager: SystemAudioEffectsManager? = null
    private var nativeAudioProcessor: NativeAudioProcessor? = null
    private var effectsSessionId = C.AUDIO_SESSION_ID_UNSET

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val listening = ListenReporter(scope)
    private val settingsStore by lazy { SettingsStore(this) }

    /** 正在和视频换声音：两边同时在放，音乐还没真正接手。 */
    private var swapping = false

    private lateinit var notification: PlaybackNotification

    /** 系统承认这是正在放的，不会随便关掉。 */
    private var inForeground = false

    override fun onCreate() {
        super.onCreate()
        val gone = Intent(this, PlaybackService::class.java).setAction(ACTION_NOTIFICATION_GONE)
        notification = PlaybackNotification(
            this, PendingIntent.getService(this, 1, gone, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        )
        setMediaNotificationProvider(notification)

        // 缓存数据库损坏时必须继续提供播放能力，否则 MediaController 连接失败会导致应用启动闪退
        runCatching { MusicCache.init(this) }
            .onFailure {
                Log.e(TAG, "音乐缓存初始化失败，本次启动不启用缓存", it)
                AppLog.error("playback", "音乐缓存初始化失败，本次启动不启用缓存", it)
            }

        val httpFactory = DefaultHttpDataSource.Factory()
            .setUserAgent(top.nekoh2o.player.data.plugins.GatewayPlaybackHeaders.browserUserAgent)
            .setAllowCrossProtocolRedirects(true)
            .setTransferListener(TransferMeter.music)

        // 上游使用 DefaultDataSource，同时支持网络、file:// 与 content:// URI。
        val localAndHttpFactory = DefaultDataSource.Factory(this, httpFactory)
        val cacheFactory = MusicCache.dataSourceFactory(localAndHttpFactory)

        val playbackFactory = androidx.media3.datasource.DataSource.Factory {
            val direct = localAndHttpFactory.createDataSource()
            if (!settingsStore.load().cacheEnabled) direct
            else runCatching { LocalFirstDataSource(cacheFactory.createDataSource(), direct) }.getOrDefault(direct)
        }
        val resolvingFactory = ResolvingDataSource.Factory(playbackFactory) { dataSpec ->
            val raw = dataSpec.uri.toString()

            if (!raw.startsWith("neko:")) return@Factory dataSpec

            val song = SongPlaybackUri.decode(dataSpec.uri) ?: return@Factory dataSpec
            if (song.isLocal) return@Factory dataSpec.withUri(localAddress(this, PlayerApp.instance.localLibrary, song))
            val key = MusicCache.cacheKeyForSong(song)

            // 已下载文件优先直读。兼容旧版本保存的裸绝对路径。
            DownloadIndex.get(song)?.let { downloaded ->
                normalizeReadableUri(downloaded.audioUri)?.let { return@Factory dataSpec.withUri(it) }
            }

            val audio = ReadyAddress.of(song) ?: try { runBlocking {
                top.nekoh2o.player.data.repo.SongQualityRepository().resolvePlayback(song, CookieStore.level)
            } } catch (e: Exception) {
                AppLog.error("playback", "解析播放地址失败 source=${song.source} id=${song.id}", e)
                if (settingsStore.load().cacheEnabled) {
                    MusicCache.offlineKey(song, CookieStore.level)?.let { cached ->
                        noteCached(cached, song)
                        return@Factory dataSpec.buildUpon().setKey(cached).build()
                    }
                }
                throw java.io.IOException(e.message ?: tr("歌曲音质查询失败"), e)
            }
            if (audio == null) {
                AppLog.warn("playback", "没有可播放音质 source=${song.source} id=${song.id}")
                throw UnplayableSongException(tr("当前账号没有该歌曲的可播放音质"))
            }
            val qualityKey = key + ":quality:" + audio.quality.id
            if (settingsStore.load().cacheEnabled) noteCached(qualityKey, song)
            dataSpec.buildUpon().setUri(Uri.parse(audio.url)).setKey(qualityKey)
                .setHttpRequestHeaders(dataSpec.httpRequestHeaders + audio.headers).build()
        }

        val player = ExoPlayer.Builder(this)
            .setRenderersFactory(createRenderersFactory())
            .setMediaSourceFactory(
                DefaultMediaSourceFactory(resolvingFactory).setLoadErrorHandlingPolicy(BrokenAddressPolicy())
            )
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MUSIC)
                    .build(),
                true
            )
            .setHandleAudioBecomingNoisy(true)
            // 网络播放时持有 WifiLock + WakeLock，避免 CPU/WiFi 休眠导致后台断流
            .setWakeMode(C.WAKE_MODE_NETWORK)
            .build()
        exoPlayer = player
        userVolume = player.volume
        // 列表正在换的一瞬间两边对不上，先接着算原来那首
        StatsCenter.follow(player) {
            PlayQueue.songs.getOrNull(player.currentMediaItemIndex).takeIf { player.mediaItemCount == PlayQueue.songs.size }?.let(StatsCenter::song)
        }
        // 本地视频只听声音时也从这里放，画面不用解
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setTrackTypeDisabled(C.TRACK_TYPE_VIDEO, true).build()
        val notice = SkipNotice()
        player.addListener(SkipUnplayable(player, allowed = { !swapping }) { index, error ->
            PlayQueue.songs.getOrNull(index)?.let { skipped.tryEmit(notice.of(it, error.isMissingFile())) }
        })
        player.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                if (isPlaying) notice.forget()
            }
        })
        scope.launch {
            while (true) {
                delay(POSITION_SAVE_MS)
                if (player.isPlaying) savePosition()
            }
        }

        player.addListener(object : Player.Listener {
            override fun onEvents(player: Player, events: Player.Events) {
                if (events.containsAny(
                        Player.EVENT_TIMELINE_CHANGED, Player.EVENT_MEDIA_ITEM_TRANSITION,
                        Player.EVENT_POSITION_DISCONTINUITY, Player.EVENT_IS_PLAYING_CHANGED
                    )
                ) {
                    savePosition()
                    noteUse(player)
                }
                if (events.containsAny(
                        Player.EVENT_TIMELINE_CHANGED, Player.EVENT_MEDIA_ITEM_TRANSITION, Player.EVENT_POSITION_DISCONTINUITY,
                        Player.EVENT_PLAY_WHEN_READY_CHANGED, Player.EVENT_PLAYBACK_STATE_CHANGED
                    )
                ) Widgets.refresh()
            }

            override fun onAudioSessionIdChanged(audioSessionId: Int) {
                runCatching { initAudioEffects(audioSessionId) }
                    .onFailure { Log.e(TAG, "初始化系统音效失败", it) }
            }

            override fun onPlaybackStateChanged(playbackState: Int) {
                if (playbackState == Player.STATE_READY && audioEffectsManager == null) {
                    runCatching { initAudioEffects(player.audioSessionId) }
                        .onFailure { Log.e(TAG, "初始化系统音效失败", it) }
                }
            }

            override fun onIsPlayingChanged(isPlaying: Boolean) {
                listening.onPlaying(isPlaying)
                if (isPlaying && pendingFadeIn) {
                    startFadeIn(fadeDuration())
                } else if (!isPlaying && pendingFadeIn) {
                    // 还没真正开始出声就结束（例如加载失败），恢复用户音量。
                    pendingFadeIn = false
                    cancelFade(resetVolume = true)
                }
            }

            override fun onPlayerError(error: androidx.media3.common.PlaybackException) {
                AppLog.error(
                    "playback",
                    "播放器错误 code=${error.errorCodeName} ${error.message.orEmpty()}",
                    error
                )
                pendingFadeIn = false
                cancelFade(resetVolume = true)
            }
        })

        // MediaSession 使用包装后的播放器，使通知栏、耳机按键和蓝牙控制
        // 与界面按钮走同一套淡入淡出逻辑。
        val fadingPlayer = object : ForwardingPlayer(player) {
            override fun play() = requestPlay()

            override fun pause() = requestPause()

            override fun setPlayWhenReady(playWhenReady: Boolean) {
                if (playWhenReady) requestPlay() else requestPause()
            }

            override fun setVolume(volume: Float) {
                userVolume = volume.coerceIn(0f, 1f)
                cancelFade(resetVolume = true)
                player.volume = userVolume
            }

            override fun getVolume(): Float = userVolume
        }

        // 点播放通知要能回到软件
        val openApp = PendingIntent.getActivity(
            this, 0, Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val close = CommandButton.Builder().setDisplayName(tr("关闭")).setIconResId(R.drawable.ic_close).setSessionCommand(CLOSE).build()
        val session = runCatching {
            MediaSession.Builder(this, fadingPlayer).setSessionActivity(openApp)
                .setCallback(SessionCallback()).setCustomLayout(ImmutableList.of(close)).build()
        }
            .onFailure { error ->
                Log.e(TAG, "创建媒体会话失败", error)
                AppLog.error("playback", "创建媒体会话失败", error)
                runCatching { player.release() }
                exoPlayer = null
            }
            .getOrNull()
        mediaSession = session
        if (session != null) {
            running = this
            sound = MusicSide(player)
        } else {
            // 连接方会收到失败并自行重试，不能在这里抛异常导致整个进程崩溃
            stopSelf()
        }
    }

    private inner class SessionCallback : MediaSession.Callback {
        override fun onConnect(session: MediaSession, controller: MediaSession.ControllerInfo): MediaSession.ConnectionResult =
            MediaSession.ConnectionResult.AcceptedResultBuilder(session)
                .setAvailableSessionCommands(
                    MediaSession.ConnectionResult.DEFAULT_SESSION_COMMANDS.buildUpon().add(CLOSE).build()
                )
                .build()

        override fun onCustomCommand(
            session: MediaSession, controller: MediaSession.ControllerInfo, customCommand: SessionCommand, args: Bundle
        ): ListenableFuture<SessionResult> {
            if (customCommand.customAction == CLOSE.customAction) close()
            return Futures.immediateFuture(SessionResult(SessionResult.RESULT_SUCCESS))
        }

        /** 软件被系统关掉后，通知还留着；这时点它的播放，接着放上次的列表。 */
        override fun onPlaybackResumption(
            mediaSession: MediaSession, controller: MediaSession.ControllerInfo
        ): ListenableFuture<MediaSession.MediaItemsWithStartPosition> {
            val saved = savedList() ?: return Futures.immediateFailedFuture(UnsupportedOperationException("没有存过播放列表"))
            return Futures.immediateFuture(saved)
        }
    }

    /** 上次的列表和放到哪了，没存过是 null。循环方式和倍速也照上次的来。 */
    private fun savedList(): MediaSession.MediaItemsWithStartPosition? {
        val saved = settingsStore.loadPlaybackState() ?: return null
        PlayQueue.songs.clear()
        PlayQueue.songs.addAll(saved.queue)
        exoPlayer?.run {
            setMode(PlayMode.of(settingsStore.playMode))
            setPlaybackSpeed(settingsStore.load().playbackSpeed)
        }
        return MediaSession.MediaItemsWithStartPosition(
            saved.queue.map { it.toMediaItem() }, saved.currentIndex.coerceIn(saved.queue.indices), saved.position.coerceAtLeast(0)
        )
    }

    /** 小组件和快捷开关上的播放、上一首、下一首。播放器是刚被叫起来的话，先把上次的列表放回去。 */
    private fun resume(step: Int) {
        // 系统规定被这样叫起来就得马上挂出通知，否则当作出错关掉软件；正式的那份准备好了会盖上来
        ServiceCompat.startForeground(
            this, DefaultMediaNotificationProvider.DEFAULT_NOTIFICATION_ID, notification.latest(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK
        )
        val player = exoPlayer
        val session = mediaSession
        val saved = if (player == null || player.mediaItemCount > 0) null else savedList()
        if (player == null || session == null || (player.mediaItemCount == 0 && saved == null)) {
            ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
            stopSelf()
            return
        }
        addSession(session)
        if (saved != null) player.setMediaItems(saved.mediaItems, saved.startIndex, saved.startPositionMs)
        if (step > 0) player.seekToNext() else if (step < 0) player.seekToPrevious()
        requestPlay()
        // 正在打电话之类的放不出来：别一直占着
        scope.launch {
            delay(RESUME_MS)
            if (!inForeground) ServiceCompat.stopForeground(this@PlaybackService, ServiceCompat.STOP_FOREGROUND_DETACH)
        }
    }

    /** 通知上的「关闭」：停下来，收走通知。列表和位置都留着，回到软件里能接着放。 */
    private fun close() {
        pendingFadeIn = false
        cancelFade(resetVolume = true)
        exoPlayer?.run {
            pause()
            stop()
        }
        stopSelf()
    }

    override fun onUpdateNotification(session: MediaSession, startInForegroundRequired: Boolean) {
        super.onUpdateNotification(session, startInForegroundRequired)
        inForeground = startInForegroundRequired
        // 放着歌时系统不会冻住软件，私信可以一直连着
        SocialPush.hold(this, "music", startInForegroundRequired)
    }

    /** 播放地址里只带编号，名字和封面要从播放列表里找。 */
    private fun noteCached(key: String, song: Song) {
        scope.launch {
            val same = MusicCache.cacheKeyForSong(song)
            val full = PlayQueue.songs.firstOrNull { MusicCache.cacheKeyForSong(it) == same } ?: song
            withContext(Dispatchers.IO) { MusicCache.opened(key, full) }
            exoPlayer?.let(::noteUse)
        }
    }

    /** 告诉存储管理现在放的是哪首：它不能被删，也算用了一次。 */
    private fun noteUse(player: Player) {
        val song = PlayQueue.songs.getOrNull(player.currentMediaItemIndex).takeIf { player.mediaItemCount > 0 }
        StorageCenter.played(song, player.isPlaying)
    }

    /** 换声音时音量由 [SoundHandoff] 管，不走淡入淡出。 */
    private inner class MusicSide(player: ExoPlayer) : ExoSide(player) {
        override fun play() {
            cancelFade(resetVolume = false)
            player.play()
        }

        override fun pause() {
            cancelFade(resetVolume = false)
            player.pause()
        }

        override fun setGain(gain: Float) {
            swapping = gain < 1f
            player.volume = userVolume * gain
        }
    }

    /** 放到哪随时记着，软件被系统关掉后也能接着听。列表正在换的一瞬间两边对不上，先不记。 */
    private fun savePosition() {
        val player = exoPlayer ?: return
        if (player.mediaItemCount == 0 || player.mediaItemCount != PlayQueue.songs.size) return
        settingsStore.savePlaybackPosition(player.currentMediaItemIndex, player.currentPosition.coerceAtLeast(0))
    }

    // ==================== 播放 / 暂停淡入淡出 ====================

    private enum class FadeMode { NONE, IN, OUT }

    private fun fadeDuration(): Int =
        SettingsStore(this).load().fadeMilliseconds.coerceIn(0, 2000)

    private fun fadeEnabled(): Boolean = SettingsStore(this).load().fadePlayback

    private fun requestPlay() {
        val player = exoPlayer ?: return
        // 出错停住后要重新加载，不然点播放没有反应
        if (player.playbackState == Player.STATE_IDLE && player.mediaItemCount > 0) player.prepare()
        if (player.playWhenReady) {
            // 播放中再次收到 play（例如淡出尚未结束），取消淡出并恢复音量。
            if (fadeMode == FadeMode.OUT) cancelFade(resetVolume = true)
            player.play()
            return
        }
        val duration = fadeDuration()
        if (!fadeEnabled() || duration <= 0 || userVolume <= 0f) {
            cancelFade(resetVolume = true)
            player.play()
            return
        }
        cancelFade(resetVolume = false)
        pendingFadeIn = true
        player.volume = 0f
        player.play()
    }

    private fun requestPause() {
        val player = exoPlayer ?: return
        pendingFadeIn = false
        if (!player.playWhenReady || !player.isPlaying) {
            cancelFade(resetVolume = true)
            player.pause()
            return
        }
        val duration = fadeDuration()
        if (!fadeEnabled() || duration <= 0 || userVolume <= 0f) {
            cancelFade(resetVolume = true)
            player.pause()
            return
        }
        if (fadeMode == FadeMode.OUT) return
        startFadeOut(duration)
    }

    private fun startFadeIn(duration: Int) {
        val player = exoPlayer ?: return
        pendingFadeIn = false
        if (!fadeEnabled() || duration <= 0 || userVolume <= 0f) {
            player.volume = userVolume
            return
        }
        cancelFade(resetVolume = false)
        fadeMode = FadeMode.IN
        val token = ++fadeToken
        val steps = max(1, duration / FADE_STEP_MS)
        val interval = max(1L, duration.toLong() / steps)
        var step = 0
        val runnable = object : Runnable {
            override fun run() {
                if (token != fadeToken) return
                step++
                val progress = step.toFloat() / steps
                player.volume = userVolume * progress
                if (step >= steps) {
                    fadeMode = FadeMode.NONE
                    fadeRunnable = null
                    player.volume = userVolume
                } else {
                    fadeHandler.postDelayed(this, interval)
                }
            }
        }
        fadeRunnable = runnable
        fadeHandler.postDelayed(runnable, interval)
    }

    private fun startFadeOut(duration: Int) {
        val player = exoPlayer ?: return
        val startVolume = player.volume.coerceIn(0f, userVolume)
        cancelFade(resetVolume = false)
        if (startVolume <= 0f) {
            // Keep the output muted while paused so buffered frames cannot
            // leak through at full volume; the next play restores it.
            player.pause()
            return
        }
        fadeMode = FadeMode.OUT
        val token = ++fadeToken
        val steps = max(1, duration / FADE_STEP_MS)
        val interval = max(1L, duration.toLong() / steps)
        var step = 0
        val runnable = object : Runnable {
            override fun run() {
                if (token != fadeToken) return
                step++
                val progress = step.toFloat() / steps
                player.volume = startVolume * (1f - progress)
                if (step >= steps) {
                    fadeMode = FadeMode.NONE
                    fadeRunnable = null
                    // Stay at zero until the next play. Restoring the user
                    // volume right after pause() can briefly unmute buffered
                    // audio frames.
                    player.pause()
                } else {
                    fadeHandler.postDelayed(this, interval)
                }
            }
        }
        fadeRunnable = runnable
        fadeHandler.postDelayed(runnable, interval)
    }

    private fun cancelFade(resetVolume: Boolean) {
        fadeToken++
        fadeRunnable?.let(fadeHandler::removeCallbacks)
        fadeRunnable = null
        fadeMode = FadeMode.NONE
        pendingFadeIn = false
        if (resetVolume) exoPlayer?.volume = userVolume
    }

    private fun createRenderersFactory(): RenderersFactory {
        return RenderersFactory { eventHandler, videoRendererEventListener, audioRendererEventListener, textRendererOutput, metadataRendererOutput ->
            val settings = SettingsStore(this).load()

            // Native processor 常驻为透明旁路，运行时切换引擎无需销毁播放器。
            // 某些 ABI/ROM 上 JNI 库可能不可用；此时退化为无音效播放而不是让服务崩溃。
            val processor = runCatching { NativeAudioProcessor() }
                .onFailure { Log.e(TAG, "专业音效处理器不可用，已回退到普通播放", it) }
                .getOrNull()
            if (processor != null) {
                nativeAudioProcessor = processor
                processor.applySettings(settings.audioEffects)
            }
            val audioSink = audioSink(this, speech = false, *listOfNotNull<AudioProcessor>(processor).toTypedArray())

            arrayOf(
                MediaCodecVideoRenderer(
                    this,
                    MediaCodecSelector.DEFAULT,
                    50000L,
                    eventHandler,
                    videoRendererEventListener,
                    50
                ),
                MediaCodecAudioRenderer(
                    this,
                    MediaCodecSelector.DEFAULT,
                    eventHandler,
                    audioRendererEventListener,
                    SpectrumAudioSink(audioSink)
                )
            )
        }
    }

    private fun normalizeReadableUri(raw: String): Uri? {
        val uri = runCatching {
            val parsed = Uri.parse(raw)
            if (parsed.scheme.isNullOrBlank()) Uri.fromFile(File(raw)) else parsed
        }.getOrNull() ?: return null

        return runCatching {
            when (uri.scheme) {
                "content" -> {
                    contentResolver.openFileDescriptor(uri, "r")?.use { } ?: return null
                    uri
                }
                "file" -> {
                    val file = File(uri.path ?: return null)
                    uri.takeIf { file.isFile && file.canRead() }
                }
                else -> null
            }
        }.getOrNull()
    }

    private fun initAudioEffects(audioSessionId: Int) {
        if (effectsSessionId != audioSessionId) {
            audioEffectsManager?.release()
            audioEffectsManager = null
            effectsSessionId = audioSessionId
        }
        updateAudioEffects(SettingsStore(this).load().audioEffects)
    }

    private fun updateAudioEffects(settings: AudioEffectSettings) {
        val safe = settings.normalized()
        val player = exoPlayer ?: return
        if (safe.engine != AudioEffectEngine.SYSTEM) {
            player.setAuxEffectInfo(AuxEffectInfo(0, 0f))
            audioEffectsManager?.release()
            audioEffectsManager = null
        }
        nativeAudioProcessor?.applySettings(safe)
        if (safe.engine == AudioEffectEngine.SYSTEM) {
            val sessionId = player.audioSessionId
            if (sessionId <= 0) return
            if (audioEffectsManager == null || effectsSessionId != sessionId) {
                audioEffectsManager?.release()
                effectsSessionId = sessionId
                audioEffectsManager = SystemAudioEffectsManager(sessionId).apply { initialize() }
            }
            audioEffectsManager?.let { manager ->
                manager.applySettings(safe)
                try {
                    player.setAuxEffectInfo(AuxEffectInfo(manager.auxEffectId, manager.reverbSendLevel))
                } catch (_: Exception) {
                    manager.disableReverb()
                    player.setAuxEffectInfo(AuxEffectInfo(0, 0f))
                }
            }
        }
    }


    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == "top.nekoh2o.player.ACTION_UPDATE_AUDIO_EFFECTS") {
            runCatching { handleAudioEffectsUpdate(intent) }
                .onFailure { Log.e(TAG, "更新音效设置失败", it) }
        }
        if (intent?.action == ACTION_PLAY) resume(intent.getIntExtra(EXTRA_STEP, 0))
        // 还在放就把通知贴回去；暂停着就当用户不想要了
        if (intent?.action == ACTION_NOTIFICATION_GONE) mediaSession?.let { session ->
            if (exoPlayer?.playWhenReady == true) onUpdateNotification(session, true) else close()
        }
        return super.onStartCommand(intent, flags, startId)
    }

    private fun handleAudioEffectsUpdate(intent: Intent) {
        val engineValue = intent.getIntExtra("engine", 0)
        val engine = AudioEffectEngine.entries.getOrNull(engineValue) ?: return

        val settings = AudioEffectSettings(
            engine = engine,
            eqBands = intent.getFloatArrayExtra("eq_bands")?.toList() ?: List(10) { 0f },
            bassBoost = intent.getIntExtra("bass_boost", 0),
            virtualizer = intent.getIntExtra("virtualizer", 0),
            reverbWet = intent.getIntExtra("reverb_wet", 0),
            reverbRoomSize = intent.getIntExtra("reverb_room_size", 50),
            reverbDamping = intent.getIntExtra("reverb_damping", 30),
            loudnessGain = intent.getIntExtra("loudness_gain", 0),
            masteringPresetId = intent.getIntExtra("mastering_preset", 0),
            masteringMix = intent.getIntExtra("mastering_mix", 100)
        )

        updateAudioEffects(settings)
    }

    override fun onGetSession(
        controllerInfo: MediaSession.ControllerInfo
    ): MediaSession? = mediaSession

    override fun onDestroy() {
        savePosition()
        SocialPush.hold(this, "music", false)
        if (running === this) {
            running = null
            sound = null
            StorageCenter.played(null, false)
            Widgets.refresh()
        }
        scope.cancel()
        cancelFade(resetVolume = false)
        fadeHandler.removeCallbacksAndMessages(null)
        runCatching { audioEffectsManager?.release() }
        audioEffectsManager = null
        nativeAudioProcessor = null
        runCatching {
            mediaSession?.release()
            exoPlayer?.release()
        }.onFailure { Log.e(TAG, "释放媒体会话失败", it) }
        mediaSession = null
        exoPlayer = null
        super.onDestroy()
    }

    companion object {
        /** 正在运行的音乐播放器。和视频换声音要准到几十毫秒，绕道 MediaController 不够准。 */
        internal var sound: SoundSide? = null
            private set

        private var running: PlaybackService? = null

        /** 有歌放不了、自动换到了下一首；内容是给用户看的一句话。 */
        internal val skipped = MutableSharedFlow<String>(extraBufferCapacity = 4)

        /** 暂停音乐，和点界面上的暂停一样。 */
        internal fun pause() { running?.requestPause() }

        /** 接着放，和点界面上的播放一样。 */
        internal fun play() { running?.requestPlay() }

        /** 播放器停在或者正在放 [song]。 */
        internal fun isOn(song: Song): Boolean = running?.exoPlayer?.currentMediaItem?.mediaId == song.id.toString()

        /** 播放器里现在的歌，停着的也算；列表是空的、播放器没开着是 null。 */
        internal fun current(): NowPlaying? {
            val player = running?.exoPlayer?.takeIf { it.mediaItemCount > 0 } ?: return null
            val song = PlayQueue.songs.getOrNull(player.currentMediaItemIndex) ?: return null
            val busy = player.playbackState == Player.STATE_READY || player.playbackState == Player.STATE_BUFFERING
            return NowPlaying(song, player.playWhenReady && busy, player.currentPosition, player.duration.coerceAtLeast(0))
        }

        /** 在软件外面接着放：[step] 是往后几首，-1 是上一首。要用能挂通知的方式启动。 */
        internal fun playIntent(context: Context, step: Int): Intent =
            Intent(context, PlaybackService::class.java).setAction(ACTION_PLAY).putExtra(EXTRA_STEP, step)

        private const val ACTION_PLAY = "top.nekoh2o.player.ACTION_PLAY"
        private const val EXTRA_STEP = "step"
        private const val RESUME_MS = 3000L
        private const val ACTION_NOTIFICATION_GONE = "top.nekoh2o.player.ACTION_NOTIFICATION_GONE"
        private val CLOSE = SessionCommand("top.nekoh2o.player.CLOSE", Bundle.EMPTY)
        private const val POSITION_SAVE_MS = 10_000L
        private const val TAG = "PlaybackService"
        private const val FADE_STEP_MS = 16
    }
}
