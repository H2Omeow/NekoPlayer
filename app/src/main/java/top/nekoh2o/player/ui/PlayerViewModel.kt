package top.nekoh2o.player.ui

import top.nekoh2o.player.i18n.NekoI18n.tr

import android.app.Application
import android.content.ComponentName
import android.util.Log
import androidx.lifecycle.AndroidViewModel
import androidx.lifecycle.viewModelScope
import androidx.media3.common.MediaItem
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.session.MediaController
import androidx.media3.session.SessionToken
import com.google.common.util.concurrent.ListenableFuture
import com.google.common.util.concurrent.MoreExecutors
import kotlinx.coroutines.Job
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.collectLatest
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import top.nekoh2o.player.PlayerApp
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.bilibili.BiliSession
import top.nekoh2o.player.data.festival.FestivalClock
import top.nekoh2o.player.data.festival.FestivalStore
import top.nekoh2o.player.data.festival.FestivalTime
import top.nekoh2o.player.data.festival.MidnightPlan
import top.nekoh2o.player.data.festival.MidnightTiming
import top.nekoh2o.player.data.festival.MidnightVideo
import top.nekoh2o.player.data.model.AlbumItem
import top.nekoh2o.player.data.cloud.CloudTransfers
import top.nekoh2o.player.data.local.DeviceMedia
import top.nekoh2o.player.data.local.isLocal
import top.nekoh2o.player.data.model.AppSettings
import top.nekoh2o.player.data.model.ArtistItem
import top.nekoh2o.player.data.model.AudioEffectEngine
import top.nekoh2o.player.data.model.AudioEffectSettings
import top.nekoh2o.player.data.model.BgSource
import top.nekoh2o.player.data.wallpaper.WallpaperLibrary
import top.nekoh2o.player.data.model.DownloadTask
import top.nekoh2o.player.data.model.DownloadedSong
import top.nekoh2o.player.data.model.EQPresets
import top.nekoh2o.player.data.model.FestivalTheme
import top.nekoh2o.player.asr.GeneratedLyrics
import top.nekoh2o.player.asr.LyricGenerator
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.LyricStyle
import top.nekoh2o.player.data.model.PersonalizedItem
import top.nekoh2o.player.data.model.Playlist
import top.nekoh2o.player.data.model.SearchType
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.model.SpectrumSettings
import top.nekoh2o.player.data.stats.StatItem
import top.nekoh2o.player.data.stats.StatKind
import top.nekoh2o.player.playback.TransferMeter
import top.nekoh2o.player.ui.components.songKey
import top.nekoh2o.player.ui.festival.MidnightSongPlayer
import top.nekoh2o.player.ui.festival.MidnightVideoPlayer
import top.nekoh2o.player.ui.local.LocalMediaModel
import top.nekoh2o.player.ui.screens.video.VideoNow
import top.nekoh2o.player.ui.screens.video.VideoRequest
import top.nekoh2o.player.ui.screens.video.VideoSession
import top.nekoh2o.player.ui.screens.video.VideoStart
import top.nekoh2o.player.ui.viewmodel.SearchViewModel
import top.nekoh2o.player.data.model.User
import top.nekoh2o.player.data.net.ApiFactory
import top.nekoh2o.player.data.net.CookieStore
import android.content.Context
import android.content.Intent
import android.provider.Settings
import top.nekoh2o.player.data.repo.CitSource
import top.nekoh2o.player.data.repo.DownloadIndex
import top.nekoh2o.player.data.repo.Downloader
import top.nekoh2o.player.data.repo.LyricOrigin
import top.nekoh2o.player.data.repo.LyricSaveTo
import top.nekoh2o.player.data.repo.LyricSource
import top.nekoh2o.player.data.repo.MusicRepository
import top.nekoh2o.player.data.repo.SongLyric
import top.nekoh2o.player.data.repo.SongLyricLoader
import top.nekoh2o.player.data.repo.delayedBy
import top.nekoh2o.player.data.storage.StorageAccounts
import top.nekoh2o.player.data.storage.StorageCenter
import top.nekoh2o.player.data.plugins.PluginStore
import top.nekoh2o.player.data.repo.LoginCheck
import top.nekoh2o.player.data.repo.SavedLogin
import top.nekoh2o.player.data.repo.StorageAccess
import top.nekoh2o.player.data.repo.UserRepository
import top.nekoh2o.player.data.repo.checkLoginPatiently
import top.nekoh2o.player.data.sync.LocalSyncData
import top.nekoh2o.player.data.sync.SyncEngine
import top.nekoh2o.player.data.sync.SyncSection
import top.nekoh2o.player.data.store.SettingsStore
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.i18n.NekoI18n
import top.nekoh2o.player.playback.FloatingLyricService
import top.nekoh2o.player.playback.FloatingLyricState
import top.nekoh2o.player.playback.MidnightPlayer
import top.nekoh2o.player.playback.MidnightShow
import top.nekoh2o.player.playback.PlayQueue
import top.nekoh2o.player.playback.setMode
import top.nekoh2o.player.playback.toMediaItem
import top.nekoh2o.player.playback.PlaybackService
import top.nekoh2o.player.playback.SleepTimer
import top.nekoh2o.player.playback.lyricIndexAt
import top.nekoh2o.player.recognize.RecognizedSong
import top.nekoh2o.player.recognize.closestSong
import java.io.File

enum class PlayMode {
    LOOP, SINGLE, RANDOM;

    companion object {
        /** 存着的名字对不上时按列表循环。 */
        fun of(name: String) = entries.firstOrNull { it.name == name } ?: LOOP
    }
}

/** 高频播放进度独立出 UiState，避免每 100ms 触发全应用 UI 树重组。 */
data class PlaybackProgress(
    val positionMs: Long = 0L,
    val durationMs: Long = 0L,
    val lyricIndex: Int = -1,
    val bufferedMs: Long = 0L,
    /** 卡在缓冲时的下载速度（字节/秒）；没卡住是 null。 */
    val bufferSpeed: Long? = null
)

/** 当前歌词的来历和时间调整。 */
data class LyricInfo(
    val origin: LyricOrigin = LyricOrigin.NORMAL,
    /** 共享歌词是谁修正的。 */
    val author: String = "",
    /** 是自己的修正，可以撤回。 */
    val owned: Boolean = false,
    /** 用户调的时间，正数是延后；[UiState.lyrics] 里已经算进去了。 */
    val offsetMs: Long = 0,
    val loading: Boolean = false,
    val saving: Boolean = false
)

data class UiState(
    val query: String = "",
    val searchType: SearchType = SearchType.SONG,
    val suggestions: List<String> = emptyList(),
    val results: List<Song> = emptyList(),
    val artistResults: List<ArtistItem> = emptyList(),
    val albumResults: List<AlbumItem> = emptyList(),
    val searching: Boolean = false,
    val hasMore: Boolean = true,
    /** 搜索没有内容可显示：空字符串是没有搜到，其他是没有成功的原因；null 是有结果或还没搜。 */
    val searchNotice: String? = null,
    /** 往后翻页没有取到，等用户点重试。 */
    val moreFailed: Boolean = false,
    val recPlaylists: List<PersonalizedItem> = emptyList(),
    val recSongs: List<Song> = emptyList(),
    val recLoading: Boolean = false,
    val queue: List<Song> = emptyList(),
    val currentIndex: Int = -1,
    val isPlaying: Boolean = false,
    val playMode: PlayMode = PlayMode.LOOP,
    val positionMs: Long = 0,
    val durationMs: Long = 0,
    val lyrics: List<LyricLine> = emptyList(),
    val lyricIndex: Int = -1,
    val lyricInfo: LyricInfo = LyricInfo(),
    val history: List<Song> = emptyList(),
    val favorites: List<Song> = emptyList(),
    val playlists: List<Playlist> = emptyList(),
    val user: User? = null,
    val loggedIn: Boolean = false,
    // 个性化
    val settings: AppSettings = AppSettings(),
    /** 壁纸静止时的图，本机文件的路径；null 是纯色。 */
    val wallpaperUrl: String? = null,
    /** 要放的视频壁纸，没有或关掉了是 null。 */
    val wallpaperVideo: String? = null,
    val quality: String = "exhigh",
    val sleepMinutes: Int = 0,
    val toast: String? = null,
    // 下载管理
    val downloadTasks: List<DownloadTask> = emptyList(),
    val downloadedSongs: List<DownloadedSong> = emptyList(),
    // 网易云 Cookie（用于设置页展示/编辑）
    val ncCookie: String = "",
    // 网易云账号信息
    val ncAccount: NcAccountState = NcAccountState(),
    // 音乐源切换：netease | kugou | animemusic-*
    val musicSource: String = "netease",
    // 酷狗账号信息
    val kgAccount: KgAccountState = KgAccountState()
) {
    val current: Song? get() = queue.getOrNull(currentIndex)
}

// 网易云账号信息 UI 状态
data class NcAccountState(
    val userId: Long = 0,
    val nickname: String = "",
    val avatarUrl: String? = null,
    val vipType: Int = 0,  // 0=非会员 11=VIP
    val vipExpireTime: Long = 0,  // 会员到期时间戳（毫秒）
    val isValid: Boolean = false  // Cookie 是否有效
)

// 酷狗账号信息 UI 状态
data class KgAccountState(
    val userId: Long = 0,
    val nickname: String = "",
    val avatar: String? = null,
    val vipType: Int = 0,  // 0=普通 1=VIP 2=豪华VIP
    val vipEndTime: Long = 0,
    val isValid: Boolean = false,  // Token 是否有效
    val platform: Int = 0  // 0=原版 1=概念版
)

class PlayerViewModel(app: Application) : AndroidViewModel(app) {

    private val repo = MusicRepository()
    private val userRepo = UserRepository()
    val wallpapers = WallpaperLibrary.get(app)
    private val ncRepo = top.nekoh2o.player.data.repo.NeteaseRepository()
    private val kgRepo = top.nekoh2o.player.data.repo.KugouRepository()
    private val local = (app as PlayerApp).localStore
    private val settingsStore = SettingsStore(app)
    private val appContext: Application = app

    /** 云同步：所有上传/拉取都经由此处，没有隐式整包上传。 */
    val cloudSync = SyncEngine(
        remote = userRepo,
        local = LocalSyncData(local),
        store = local.syncState,
        scope = viewModelScope,
        deviceName = "Android · " + android.os.Build.MODEL,
        isLoggedIn = { _ui.value.loggedIn },
        onLocalApplied = ::onCloudApplied
    )

    // Delegated ViewModels
    val downloadVm = top.nekoh2o.player.ui.viewmodel.DownloadViewModel(app)
    val settingsVm = top.nekoh2o.player.ui.viewmodel.SettingsViewModel(app)
    val searchVm = top.nekoh2o.player.ui.viewmodel.SearchViewModel(app)
    val libraryVm = top.nekoh2o.player.ui.viewmodel.LibraryViewModel(app)
    val neteaseVm = top.nekoh2o.player.ui.viewmodel.NeteaseAccountViewModel(app)
    val kugouVm = top.nekoh2o.player.ui.viewmodel.KugouAccountViewModel(app)
    val socialVm = top.nekoh2o.player.ui.social.SocialViewModel(app, local, object : top.nekoh2o.player.ui.social.SocialHost {
        override fun play(songs: List<Song>, index: Int, positionMs: Long) {
            if (controller == null) toast(tr("播放器尚未就绪，请稍后再试")) else playAll(songs, index, positionMs)
        }
        override fun keepPlaylist(name: String, songs: List<Song>) = createPlaylist(name, songs)
    })
    private val socialRepo by lazy { top.nekoh2o.player.data.social.SocialRepository() }
    private val listeningReporter = top.nekoh2o.player.data.social.ListeningReporter()
    val festivalClock = FestivalClock()
    val festivalStore = FestivalStore(app)

    /** 踩点跨年：到零点放什么。 */
    val midnight = MidnightShow(viewModelScope, festivalStore, ::midnightPlayer, trouble = {
        toast(it.song?.let { song -> tr("「{title}」放不了，零点就不换歌了", "title" to song.nm) } ?: tr("零点的视频没能放出来"))
    })

    /** 每次回到前台变一下。手机睡着时等待的计时是停着的，醒来要重新算还有多久到零点。 */
    private val returns = MutableStateFlow(0)

    private val accounts = Accounts()

    private val _ui = MutableStateFlow(UiState())
    val ui: StateFlow<UiState> = _ui

    private val _progress = MutableStateFlow(PlaybackProgress())
    val playbackProgress: StateFlow<PlaybackProgress> = _progress

    /** 本机的音乐和视频。 */
    val localMedia = LocalMediaModel(
        library = (app as PlayerApp).localLibrary,
        store = local,
        scope = viewModelScope,
        host = object : LocalMediaModel.Host {
            override val loggedIn get() = _ui.value.loggedIn
            override fun toast(message: String) = this@PlayerViewModel.toast(message)
            override fun songsChanged() = pushMineToState()
            override val busy get() = Immersive.active || Immersive.pip
            override fun original(uri: String) = DeviceMedia.original(appContext, uri).toString()
            override suspend fun beforeDownload() = StorageAccess.ensure(appContext, _ui.value.settings.downloadDirUri)
        },
        transfers = { CloudTransfers.get(app) }
    )

    private var controller: MediaController? = null
    private val queue get() = PlayQueue.songs

    private var searchKeyword = ""

    private var progressJob: Job? = null
    private var suggestJob: Job? = null
    private var sourceSearchJob: Job? = null
    private val lyricFeed = { _ui.value.lyrics }
    private var recommendationJob: Job? = null
    private var controllerFuture: ListenableFuture<MediaController>? = null
    private var controllerRetryJob: Job? = null
    private var controllerAttempts = 0

    init {
        pushMineToState()
        cloudSync.watch(local.changes)
        // 读取个性化设置与音质
        _ui.value = _ui.value.copy(
            settings = settingsStore.load(),
            quality = CookieStore.level
        )

        connectController()
        FloatingLyricState.feeder = lyricFeed
        viewModelScope.launch {
            FloatingLyricState.switched.collect { on -> _ui.update { it.copy(settings = it.settings.copy(floatingLyricEnabled = on)) } }
        }
        viewModelScope.launch { LyricGenerator.results.collect { if (it.success) onLyricGenerated(it.song) } }
        // 在小组件上点了收藏
        viewModelScope.launch {
            local.changes.collect { if (it == SyncSection.FAVORITES && _ui.value.favorites != local.favorites) pushMineToState() }
        }
        viewModelScope.launch { PlaybackService.skipped.collect(::toast) }
        viewModelScope.launch { SleepTimer.minutes.collect { _ui.value = _ui.value.copy(sleepMinutes = it) } }
        viewModelScope.launch { SleepTimer.fired.collect { toast(tr("定时关闭已触发")) } }

        viewModelScope.launch {
            // 等待 CookieStore 和 ApiFactory 初始化完成
            runCatching {
                CookieStore.awaitReady()
                ApiFactory.awaitReady()
            }.onFailure { Log.e(TAG, "等待网络层初始化失败", it) }
            _ui.value = _ui.value.copy(quality = CookieStore.level)
            runCatching { showSavedLogin() }.onFailure { Log.e(TAG, "读取保存的登录失败", it) }
            // 核对登录不用等酷狗初始化
            launch {
                runCatching { refreshLoginInternal() }
                    .onFailure { Log.e(TAG, "刷新登录状态失败", it) }
            }
            // 初始化酷狗（确保 dfid 存在）；网络失败不能影响应用启动
            runCatching { kgRepo.ensureInitialized() }
                .onFailure { Log.w(TAG, "酷狗设备初始化失败，稍后自动重试", it) }
            // 检测网易云 Cookie 有效性
            runCatching { checkNcCookieValidity() }
                .onFailure { Log.e(TAG, "检测网易云登录状态失败", it) }
        }
        viewModelScope.launch {
            combine(
                festivalClock.network,
                _ui.map { it.settings.run { Triple(festivalTheme, festivalNetworkTime, festivalZone) } }.distinctUntilChanged(),
                returns
            ) { network, (theme, useNetwork, zone), _ ->
                FestivalTime(network, useNetwork, zone).takeIf { theme != FestivalTheme.OFF }
            }.collectLatest { time -> if (time != null) midnight.follow(time, festivalClock.video) }
        }
        wallpapers.onTurn = { if (it != _ui.value.settings.globalBgEnabled) setGlobalBgEnabled(it) }
        viewModelScope.launch {
            combine(wallpapers.shown, wallpapers.state.map { it.playVideo }) { shown, play -> shown to play }.distinctUntilChanged()
                .collect { (shown, play) -> _ui.update { it.copy(wallpaperUrl = shown?.still, wallpaperVideo = shown?.video?.takeIf { play }) } }
        }
        viewModelScope.launch {
            // 主界面和全屏播放器都不用壁纸时，就不下载
            _ui.map { it.settings.globalBgEnabled || it.settings.fpBgSource == BgSource.WALLPAPER }.distinctUntilChanged()
                .collect(wallpapers::setEnabled)
        }
        viewModelScope.launch { _ui.map { it.loggedIn }.distinctUntilChanged().collect(wallpapers::accountChanged) }
        // 一直在放时定期告诉社区，停下一会儿后说停了
        viewModelScope.launch {
            while (true) {
                kotlinx.coroutines.delay(30_000)
                tickListening()
            }
        }

        // 订阅下载任务实时进度 + 载入已下载列表
        viewModelScope.launch {
            Downloader.tasks.collect { tasks ->
                _ui.value = _ui.value.copy(downloadTasks = tasks)
            }
        }
        viewModelScope.launch { DownloadIndex.changes.collect { refreshDownloaded() } }
        StorageCenter.accounts = accounts
        viewModelScope.launch {
            try {
                PluginStore.awaitReady()
                PluginStore.state.collect { plugins ->
                    if (plugins.selectedSource != _ui.value.musicSource) applyMusicSource(plugins.selectedSource)
                }
            } catch (failure: CancellationException) { throw failure }
            catch (_: Exception) { toast(tr("音源数据读取失败，已保留原文件")) }
        }
    }

    // ==================== 播放服务连接 ====================

    /**
     * 连接 PlaybackService。连接失败（服务正在重启、系统限制等）时不能直接让
     * future.get() 抛到主线程导致整个应用闪退，改为延迟重试。
     */
    private fun connectController() {
        if (controller != null || controllerFuture != null) return
        val token = SessionToken(appContext, ComponentName(appContext, PlaybackService::class.java))
        val future = MediaController.Builder(appContext, token).buildAsync()
        controllerFuture = future
        future.addListener({
            controllerFuture = null
            val connected = try {
                future.get()
            } catch (error: Exception) {
                Log.e(TAG, "连接播放服务失败（第 ${controllerAttempts + 1} 次）", error)
                AppLog.error(TAG, "连接播放服务失败（第 ${controllerAttempts + 1} 次）", error)
                runCatching { MediaController.releaseFuture(future) }
                if (controllerAttempts < MAX_CONTROLLER_ATTEMPTS) {
                    controllerAttempts++
                    controllerRetryJob?.cancel()
                    controllerRetryJob = viewModelScope.launch {
                        delay(1000L * controllerAttempts)
                        connectController()
                    }
                } else {
                    toast(tr("播放服务启动失败，请稍后重试"))
                }
                null
            } ?: return@addListener

            controllerAttempts = 0
            controller = connected
            // 换声音时两边会同时响一会儿
            VideoNow.onVideoPlaying = { if (incoming == null) controller?.pause() }
            connected.addListener(object : Player.Listener {
                override fun onIsPlayingChanged(isPlaying: Boolean) {
                    _ui.value = _ui.value.copy(isPlaying = connected.isPlayingNow)
                    updateProgressLoop()
                    // 通知会晚到一点，以播放器现在的状态为准
                    if (isPlaying && incoming == null && PlaybackService.sound?.playing != false) VideoNow.onMusicPlaying()
                    recordPlayed()
                    tickListening()
                }
                override fun onPlayerError(error: PlaybackException) {
                    incoming?.let {
                        // 音乐放不了：视频一直没停，退回去接着看
                        incoming = null
                        it.abandon()
                        syncFromController()
                        closePlayer.tryEmit(Unit)
                        toast(tr("音频无法播放，请检查网络、文件与播放设备。"))
                        return
                    }
                    // 启动时恢复上次的歌、还没点播放，这时失败不打扰
                    if (connected.playWhenReady) {
                        val song = queue.getOrNull(connected.currentMediaItemIndex)
                        val busy = if (song != null && CitSource.handles(song)) CitSource.shared.busyText() else null
                        toast(
                            busy ?: _ui.value.current?.let(localMedia::whyNotPlayable)
                                ?: tr("音频无法播放，请检查网络、文件与播放设备。")
                        )
                    }
                }
                override fun onMediaItemTransition(item: MediaItem?, reason: Int) {
                    onSongChanged()
                    recordPlayed()
                    tickListening()
                }
                override fun onPlaybackStateChanged(state: Int) {
                    syncFromController()
                    updateProgressLoop()
                }
                override fun onPlayWhenReadyChanged(playWhenReady: Boolean, reason: Int) {
                    syncFromController()
                    updateProgressLoop()
                }
            })
            syncFromController()
            // 恢复已保存的播放倍速
            runCatching {
                val savedSpeed = _ui.value.settings.playbackSpeed
                if (savedSpeed != 1.0f) connected.setPlaybackSpeed(savedSpeed)
            }.onFailure { Log.w(TAG, "恢复播放倍速失败", it) }
            restorePlayback(connected)
        }, MoreExecutors.directExecutor())
    }

    // ==================== 状态同步 ====================
    private fun syncFromController() {
        val c = controller ?: return
        _ui.value = _ui.value.copy(
            queue = queue.toList(),
            currentIndex = if (queue.isNotEmpty()) c.currentMediaItemIndex else -1,
            isPlaying = c.isPlayingNow
        )
        _progress.value = progressOf(c)
    }

    /** 视频转成音乐的途中以视频为准。 */
    private val MediaController.isPlayingNow get() = incoming?.playing ?: isPlaying

    private fun progressOf(c: MediaController): PlaybackProgress {
        incoming?.video?.core?.let { video ->
            val pos = video.currentPosition()
            return PlaybackProgress(pos, video.durationMs, currentLyricIndex(pos), video.bufferedMs.coerceAtLeast(pos))
        }
        val pos = c.currentPosition.coerceAtLeast(0)
        return PlaybackProgress(
            pos, c.duration.coerceAtLeast(0), currentLyricIndex(pos),
            bufferedMs = c.bufferedPosition.coerceAtLeast(pos),
            bufferSpeed = if (c.isStalled) TransferMeter.music.bytesPerSecond() else null
        )
    }

    /** 想播但还在等数据。 */
    private val MediaController.isStalled get() = playWhenReady && playbackState == Player.STATE_BUFFERING

    /** 播放和缓冲时都要更新进度。 */
    private fun updateProgressLoop() {
        val c = controller ?: return
        if (incoming == null && !c.isPlaying && !c.isStalled) stopProgressLoop()
        else if (progressJob?.isActive != true) startProgressLoop()
    }

    /** 告诉社区正在听什么；什么时候该说由 [listeningReporter] 决定。 */
    private fun tickListening() {
        if (!_ui.value.loggedIn) {
            listeningReporter.reset()
            return
        }
        val c = controller ?: return
        // 本地文件的名字不告诉别人
        val song = queue.getOrNull(c.currentMediaItemIndex)?.takeUnless { it.isLocal }
        val position = c.currentPosition
        val duration = c.duration.takeIf { it > 0 } ?: 0L
        when (val action = listeningReporter.update(System.currentTimeMillis(), song, c.isPlayingNow)) {
            is top.nekoh2o.player.data.social.ListeningReporter.Action.Report -> viewModelScope.launch {
                runCatching { socialRepo.reportListening(action.song, position, duration) }
                    .onFailure { listeningReporter.reset() }
            }
            top.nekoh2o.player.data.social.ListeningReporter.Action.Stop -> viewModelScope.launch {
                runCatching { socialRepo.stopListening() }
            }
            null -> Unit
        }
    }

    private fun onSongChanged() {
        val c = controller ?: return
        val idx = c.currentMediaItemIndex
        val song = queue.getOrNull(idx)
        _ui.value = _ui.value.copy(
            currentIndex = if (queue.isNotEmpty()) idx else -1,
            lyrics = emptyList(),
            lyricInfo = LyricInfo()
        )
        _progress.value = if (incoming != null) progressOf(c) else PlaybackProgress(0L, c.duration.coerceAtLeast(0), -1)
        if (song != null) loadLyric(song)
    }

    private var recorded: Song? = null

    /** 真的放出来了才记进「最近播放」，换列表、连着跳过时路过的不算。 */
    private fun recordPlayed() {
        val c = controller?.takeIf { it.isPlaying } ?: return
        val song = queue.getOrNull(c.currentMediaItemIndex) ?: return
        if (recorded?.let { sameSong(it, song) } == true) return
        recorded = song
        local.addHistory(song)
        pushMineToState()
    }

    private fun startProgressLoop() {
        stopProgressLoop()
        progressJob = viewModelScope.launch {
            while (true) {
                val c = controller ?: break
                val progress = progressOf(c)
                _progress.value = progress
                if (FloatingLyricState.enabled.value) FloatingLyricState.show(_ui.value.lyrics, progress.positionMs)
                delay(100)
            }
        }
    }
    private fun stopProgressLoop() { progressJob?.cancel(); progressJob = null }

    private fun currentLyricIndex(posMs: Long): Int = lyricIndexAt(_ui.value.lyrics, posMs)

    // ==================== 音乐源切换 ====================

    /**
     * 切换音乐源（网易云/酷狗）
     */
    fun switchMusicSource(source: String) {
        if (!PluginStore.usable(source)) return
        applyMusicSource(source)
        viewModelScope.launch { PluginStore.selectSource(source) }
    }

    private fun applyMusicSource(source: String) {
        sourceSearchJob?.cancel()
        recommendationJob?.cancel()
        searchKeyword = ""
        _ui.value = _ui.value.copy(
            musicSource = source,
            // 歌手和专辑只有网易云能搜
            searchType = if (source == "netease") _ui.value.searchType else SearchType.SONG,
            results = emptyList(),
            artistResults = emptyList(),
            albumResults = emptyList(),
            searching = false,
            searchNotice = null,
            recLoading = false,
            hasMore = false,
            suggestions = emptyList(),
            query = "",
            recSongs = emptyList(),
            recPlaylists = emptyList()
        )
        toast(tr("已切换到{source}", "source" to when {
            source == "netease" -> tr("网易云音乐")
            source == "kugou" -> tr("酷狗音乐")
            source in CitSource.sources -> top.nekoh2o.player.ui.screens.citName(source)
            else -> PluginStore.sourceName(source)
        }))
        loadRecommend()
    }

    // ==================== 酷狗音乐相关 ====================

    suspend fun kgSendCode(phone: String, platform: Int) = kgRepo.sendCode(phone, platform)

    suspend fun loadKgCookie(platform: Int): String {
        CookieStore.awaitReady()
        return CookieStore.kgCookieValue(platform)
    }

    suspend fun saveKgCookie(cookie: String, platform: Int): String {
        CookieStore.awaitReady()
        CookieStore.kgSessions.importCookie(platform, cookie)
        if (platform == CookieStore.kgPlatformValue()) {
            _ui.value = _ui.value.copy(kgAccount = KgAccountState(platform = platform))
            refreshKgAccount()
        }
        markCredentialsChanged()
        return CookieStore.kgCookieValue(platform)
    }

    suspend fun clearKgCookie(platform: Int) {
        CookieStore.awaitReady()
        CookieStore.kgSessions.clearCookie(platform)
        if (platform == CookieStore.kgPlatformValue()) {
            _ui.value = _ui.value.copy(kgAccount = KgAccountState(platform = platform))
        }
        markCredentialsChanged()
    }

    suspend fun logoutKgCookie(platform: Int): String {
        CookieStore.awaitReady()
        CookieStore.kgSessions.clearLogin(platform)
        if (platform == CookieStore.kgPlatformValue()) {
            _ui.value = _ui.value.copy(kgAccount = KgAccountState(platform = platform))
        }
        markCredentialsChanged()
        return CookieStore.kgCookieValue(platform)
    }

    suspend fun kgLogin(phone: String, code: String, platform: Int, userid: String? = null) {
        completeKgLogin(kgRepo.login(phone, code, platform, userid), platform)
    }

    suspend fun kgCreateLoginQR(platform: Int) = kgRepo.createLoginQR(platform)

    suspend fun kgCheckLoginQR(session: top.nekoh2o.player.data.model.KgQrSession): top.nekoh2o.player.data.model.KgQrCheckResult {
        val result = kgRepo.checkLoginQR(session)
        result.account?.let { completeKgLogin(it, session.platform) }
        return result
    }

    private suspend fun completeKgLogin(account: top.nekoh2o.player.data.model.KgLoginData, platform: Int) {
        CookieStore.setKgPlatform(platform)
        _ui.value = _ui.value.copy(kgAccount = KgAccountState(userId = account.userid,
            nickname = account.username.ifBlank { tr("酷狗用户") }, isValid = true, platform = platform))
        toast(tr("酷狗登录成功"))
        refreshKgAccount()
        markCredentialsChanged()
    }

    fun clearKgAccount() {
        viewModelScope.launch {
            logoutKgCookie(CookieStore.kgPlatformValue())
            toast(tr("已退出当前酷狗账号"))
        }
    }

    /**
     * 刷新酷狗账号信息
     */
    fun refreshKgAccount() {
        viewModelScope.launch {
            val platform = CookieStore.kgPlatformValue()
            val token = CookieStore.kgTokenValue(platform)
            val userInfo = kgRepo.getUserInfo(platform)
            val vipInfo = kgRepo.getVipInfo(platform)
            if (platform != CookieStore.kgPlatformValue() || token != CookieStore.kgTokenValue(platform)) return@launch
            if (userInfo != null) {
                _ui.value = _ui.value.copy(
                    kgAccount = KgAccountState(
                        userId = userInfo.userid,
                        nickname = userInfo.nickname,
                        avatar = userInfo.avatar,
                        vipType = vipInfo?.vipType ?: 0,
                        vipEndTime = vipInfo?.endTime ?: 0,
                        isValid = true,
                        platform = CookieStore.kgPlatformValue()
                    )
                )
            }
        }
    }

    /**
     * 领取酷狗VIP（概念版）
     */
    fun kgReceiveVip(vipType: Int, days: Int) {
        viewModelScope.launch {
            val result = kgRepo.receiveVip(vipType, days)
            toast(result ?: tr("领取失败"))
            if (result != null && !result.contains("失败")) {
                refreshKgAccount()
            }
        }
    }

    /**
     * 切换酷狗平台版本
     */
    fun kgSwitchPlatform(platform: Int) {
        viewModelScope.launch {
            CookieStore.setKgPlatform(platform)
            _ui.value = _ui.value.copy(
                kgAccount = KgAccountState(platform = platform)
            )
            refreshKgAccount()
            markCredentialsChanged()
            toast(tr("已切换到{platform}", "platform" to tr(if (platform == 0) "原版" else "概念版")))
        }
    }

    // ==================== 搜索 ====================
    fun onQueryChange(q: String) {
        _ui.value = _ui.value.copy(query = q, searchNotice = _ui.value.searchNotice.takeIf { q.isNotBlank() })
        searchVm.getSuggestions(q, _ui.value.musicSource) { suggestions ->
            _ui.value = _ui.value.copy(suggestions = suggestions)
        }
    }

    fun setSearchType(type: SearchType) {
        val old = _ui.value.searchType
        _ui.value = _ui.value.copy(searchType = type)
        // 若已有关键词，切换类型时自动刷新
        if (old != type && searchKeyword.isNotEmpty()) {
            doSearch(searchKeyword)
        }
    }

    fun doSearch(keyword: String = _ui.value.query) {
        val kw = keyword.trim()
        if (kw.isEmpty()) return
        searchKeyword = kw
        _ui.value = _ui.value.copy(
            query = kw, searching = true,
            results = emptyList(), artistResults = emptyList(), albumResults = emptyList(),
            suggestions = emptyList(), hasMore = true, searchNotice = null, moreFailed = false
        )
        sourceSearchJob?.cancel()
        val source = _ui.value.musicSource
        val type = _ui.value.searchType
        sourceSearchJob = viewModelScope.launch {
            val result = searchVm.search(kw, type, source)
            if (_ui.value.musicSource != source) return@launch
            _ui.value = _ui.value.copy(
                results = result.songs.distinctBy(::songKey),
                artistResults = result.artists.distinctBy { it.id },
                albumResults = result.albums.distinctBy { it.id },
                searching = false,
                hasMore = result.hasMore,
                searchNotice = result.error ?: "".takeIf { result.isEmpty }
            )
            result.error?.let { AppLog.warn("search", "搜索失败 source=$source: $it") }
        }
    }

    fun loadMoreSearch() {
        if (_ui.value.searching || sourceSearchJob?.isActive == true || !_ui.value.hasMore || searchKeyword.isEmpty()) return
        val source = _ui.value.musicSource
        _ui.value = _ui.value.copy(moreFailed = false)
        sourceSearchJob = viewModelScope.launch {
            val result = searchVm.loadMore(_ui.value.searchType, source)
            if (_ui.value.musicSource != source) return@launch
            // 翻页时偶尔会重复给出前面的内容
            _ui.value = _ui.value.copy(
                results = (_ui.value.results + result.songs).distinctBy(::songKey),
                artistResults = (_ui.value.artistResults + result.artists).distinctBy { it.id },
                albumResults = (_ui.value.albumResults + result.albums).distinctBy { it.id },
                hasMore = result.hasMore,
                moreFailed = result.error != null
            )
            result.error?.let {
                AppLog.warn("search", "加载更多失败 source=$source: $it")
                toast(it)
            }
        }
    }

    /** 歌手热门歌曲，给详情页用。 */
    suspend fun artistSongs(artistId: Long): Result<List<Song>> = searchVm.getArtistTopSongs(artistId)

    /** 专辑里的歌曲。 */
    suspend fun albumSongs(albumId: Long): Result<List<Song>> = searchVm.getAlbumDetail(albumId)

    // ==================== 推荐 ====================
    fun loadRecommend() {
        if (_ui.value.recLoading) return
        _ui.value = _ui.value.copy(recLoading = true)
        val source = _ui.value.musicSource
        recommendationJob = viewModelScope.launch {
            val result = searchVm.loadRecommendations(source)
            if (_ui.value.musicSource != source) return@launch
            _ui.value = _ui.value.copy(
                recPlaylists = result.playlists,
                recSongs = result.songs,
                recLoading = false
            )
        }
    }

    /** 收起搜索结果，回到推荐。 */
    fun showRecommendations() {
        sourceSearchJob?.cancel()
        searchKeyword = ""
        onQueryChange("")
        _ui.value = _ui.value.copy(
            results = emptyList(), artistResults = emptyList(), albumResults = emptyList(), searching = false, searchNotice = null, hasMore = false
        )
        if (_ui.value.recSongs.isEmpty()) loadRecommend()
    }

    fun openPlaylist(id: Long) {
        sourceSearchJob?.cancel()
        val source = _ui.value.musicSource
        _ui.value = _ui.value.copy(searching = true, searchNotice = null)
        sourceSearchJob = viewModelScope.launch {
            val found = searchVm.getPlaylistDetail(id)
            if (_ui.value.musicSource != source) return@launch
            _ui.value = _ui.value.copy(searching = false)
            found.onSuccess { songs ->
                if (songs.isEmpty()) return@launch toast(tr("歌单是空的"))
                _ui.value = _ui.value.copy(results = CitSource.tag(source, songs).distinctBy(::songKey), hasMore = false)
                searchKeyword = ""
            }.onFailure { toast(it.message?.ifBlank { null } ?: tr("歌单没有取到，请稍后再试")) }
        }
    }

    // ==================== 播放入口 ====================

    fun playNow(song: Song) {
        val c = controller ?: return
        incoming?.finishNow()
        if (queue.getOrNull(c.currentMediaItemIndex)?.let { sameSong(it, song) } != true) switchTo(c, song, 0)
        c.play()
    }

    /** 插到正在放的那首后面，换过去停在 [positionMs]；正在放的就是它的话只跳位置。 */
    private fun switchTo(c: MediaController, song: Song, positionMs: Long) {
        val existing = queue.indexOfFirst { sameSong(it, song) }
        if (existing != -1 && existing == c.currentMediaItemIndex) c.seekTo(positionMs) else {
            if (existing != -1) { queue.removeAt(existing); c.removeMediaItem(existing) }
            val insertAt = if (queue.isEmpty()) 0 else c.currentMediaItemIndex + 1
            queue.add(insertAt, song)
            c.addMediaItem(insertAt, song.toMediaItem())
            c.seekTo(insertAt, positionMs)
        }
        c.prepare()
        syncFromController()
        saveQueue()
    }

    private fun midnightPlayer(plan: MidnightPlan, video: MidnightVideo?): MidnightPlayer? {
        fun music(song: Song) = MidnightSongPlayer(song, _ui.value.settings.playbackSpeed) { wanted, positionMs ->
            controller?.let {
                incoming?.finishNow()
                switchTo(it, wanted, positionMs)
                it.pause()
            } != null
        }
        plan.song?.let { return music(it) }
        return video?.let { MidnightVideoPlayer(appContext, it, ::music, ::uncover) }
    }

    /** 全屏播放器和用户主页会挡住下面的页面，先收起来。 */
    fun uncover() {
        closePlayer.tryEmit(Unit)
        socialVm.closePanels()
        localMedia.closeVideo()
    }

    /** 给踩点跨年找歌用，不动音乐页的搜索结果。 */
    suspend fun findSongs(keyword: String) =
        SearchViewModel(appContext).search(keyword, SearchType.SONG, _ui.value.musicSource)

    /** 把听歌识曲认出来的找来放，两家都没有像的返回 false。 */
    internal suspend fun playRecognized(song: RecognizedSong): Boolean {
        for (source in listOf("netease", "kugou")) {
            val songs = SearchViewModel(appContext).search(song.query, SearchType.SONG, source).songs
            playNow(closestSong(songs, song) ?: continue)
            return true
        }
        return false
    }

    /** 到音乐页搜认出来的歌。 */
    internal fun searchRecognized(song: RecognizedSong) {
        _ui.value = _ui.value.copy(searchType = SearchType.SONG)
        doSearch(song.query)
    }

    /** 一首歌的歌词，和播放时看到的一样：用户挪过的也算上。 */
    suspend fun lyricOf(song: Song): List<LyricLine> {
        if (isCurrent(song) && _ui.value.lyrics.isNotEmpty()) return _ui.value.lyrics
        var found = SongLyric()
        lyricLoader.load(song) { found = it }
        return found.lines.delayedBy(lyricFixes.offset(song, found.lines))
    }

    /** 选的那个当地几点几分几秒开始放；没得放是 null。 */
    fun midnightStart(plan: MidnightPlan): String? {
        val video = festivalClock.video
        val at = if (plan.song != null) plan.at else video?.at ?: return null
        return midnightPlayer(plan, video)?.let { MidnightTiming.startsAt(at, it.speed) }
    }

    fun addToQueue(song: Song) {
        val c = controller ?: return
        if (queue.isEmpty()) { playNow(song); return }
        if (queue.any { sameSong(it, song) }) { toast(tr("已在播放列表")); return }
        queue.add(song)
        c.addMediaItem(song.toMediaItem())
        syncFromController()
        toast(tr("已添加到播放列表"))
        saveQueue()
    }

    fun removeFromQueue(index: Int) {
        val c = controller ?: return
        if (index !in queue.indices) return
        incoming?.finishNow()
        queue.removeAt(index)
        c.removeMediaItem(index)
        syncFromController()
        saveQueue()
    }

    fun moveInQueue(from: Int, to: Int) {
        val c = controller ?: return
        if (from !in queue.indices || to !in queue.indices) return
        val s = queue.removeAt(from)
        queue.add(to, s)
        c.moveMediaItem(from, to)
        syncFromController()
        saveQueue()
    }

    fun playAt(index: Int) {
        val c = controller ?: return
        if (index !in queue.indices) return
        incoming?.finishNow()
        c.seekTo(index, 0); c.prepare(); c.play()
        syncFromController()
    }

    // ==================== 播放控制 ====================
    // 播放位置由播放服务记着；出错停住之后的重新加载也在那边，见 SkipUnplayable
    fun togglePlay() {
        incoming?.let { it.video.core.togglePlay(); syncFromController(); return }
        controller?.let { if (it.isPlaying) it.pause() else it.play() }
    }
    fun next() {
        incoming?.finishNow()
        controller?.seekToNext()
    }
    fun prev() {
        incoming?.finishNow()
        controller?.seekToPrevious()
    }
    fun seekTo(ms: Long) {
        val safe = ms.coerceAtLeast(0L)
        val video = incoming?.video?.core
        if (video != null) video.seekTo(safe) else controller?.seekTo(safe)
        _progress.value = _progress.value.copy(positionMs = safe, lyricIndex = currentLyricIndex(safe))
    }

    fun cyclePlayMode() {
        val c = controller ?: return
        val next = when (_ui.value.playMode) {
            PlayMode.LOOP -> PlayMode.SINGLE
            PlayMode.SINGLE -> PlayMode.RANDOM
            PlayMode.RANDOM -> PlayMode.LOOP
        }
        settingsStore.playMode = next.name
        applyPlayMode(c, next)
    }

    private fun applyPlayMode(c: MediaController, mode: PlayMode) {
        c.setMode(mode)
        _ui.value = _ui.value.copy(playMode = mode)
    }

    // ==================== 歌词 ====================
    private val lyricLoader by lazy { SongLyricLoader(getApplication()) }
    private val lyricFixes get() = lyricLoader.fixes
    private val biliLyrics get() = lyricLoader.bili
    private var lyricJob: Job? = null
    /** 没算用户调整的歌词。 */
    private var lyricBase = SongLyric()

    private fun loadLyric(song: Song) {
        lyricJob?.cancel()
        lyricBase = SongLyric()
        _ui.value = _ui.value.copy(lyricInfo = LyricInfo(loading = true))
        lyricJob = viewModelScope.launch {
            lyricLoader.load(song) { showLyric(song, it) }
            _ui.value = _ui.value.copy(lyricInfo = _ui.value.lyricInfo.copy(loading = false))
        }
    }

    /** 换一个歌词来源。那边没有歌词就说一声，还用现在这份。 */
    fun chooseLyricSource(source: LyricSource) {
        val song = _ui.value.current ?: return
        if (_ui.value.lyricInfo.saving) return
        lyricJob?.cancel()
        _ui.value = _ui.value.copy(lyricInfo = _ui.value.lyricInfo.copy(loading = true))
        lyricJob = viewModelScope.launch {
            try {
                val found = withTimeout(30_000) { biliLyrics.choose(song, source) }
                if (found != null) showLyric(song, found)
                else if (source == LyricSource.GENERATED) LyricGenerator.request(getApplication(), song)
                else toast(
                    when (source) {
                        LyricSource.GENERATED -> ""
                        LyricSource.SUBTITLE -> tr("这个视频没有 B 站字幕")
                        LyricSource.MATCHED -> tr("没有在网易云找到这首歌的歌词")
                        LyricSource.CORRECTED -> tr("还没有人修正过这个视频的歌词")
                    }
                )
            } catch (_: TimeoutCancellationException) {
                toast(tr("没能取到歌词：{reason}", "reason" to tr("网络异常")))
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                toast(tr("没能取到歌词：{reason}", "reason" to (e.message ?: tr("网络异常"))))
            }
            _ui.value = _ui.value.copy(lyricInfo = _ui.value.lyricInfo.copy(loading = false))
        }
    }

    /** 歌词生成好了：正在放这首就换上。 */
    private fun onLyricGenerated(song: Song) {
        // 选过来源，或者有别的歌词还要生成的，就是想用生成的这份
        val wanted = lyricFixes.source(song) != null || isCurrent(song) && _ui.value.lyrics.isNotEmpty()
        if (BiliMusic.isBili(song) && wanted) lyricFixes.setSource(song, LyricSource.GENERATED)
        if (isCurrent(song)) loadLyric(song)
    }

    fun deleteGeneratedLyric() {
        val song = _ui.value.current ?: return
        GeneratedLyrics.delete(getApplication(), song)
        _ui.value = _ui.value.copy(lyrics = emptyList())
        loadLyric(song)
    }

    private fun isCurrent(song: Song): Boolean = _ui.value.current?.let { sameSong(it, song) } == true

    private fun showLyric(song: Song, lyric: SongLyric) {
        if (!isCurrent(song)) return
        lyricBase = lyric
        applyLyricOffset(lyricFixes.offset(song, lyric.lines))
    }

    private fun applyLyricOffset(offsetMs: Long) {
        val base = lyricBase
        val shifted = base.lines.delayedBy(offsetMs)
        val info = _ui.value.lyricInfo
        _ui.value = _ui.value.copy(
            lyrics = shifted,
            lyricInfo = info.copy(origin = base.origin, author = base.author, owned = base.owned, offsetMs = offsetMs)
        )
        _progress.value = _progress.value.copy(lyricIndex = currentLyricIndex(_progress.value.positionMs))
    }

    private fun setLyricOffset(offsetMs: Long) {
        val song = _ui.value.current ?: return
        if (lyricBase.lines.isEmpty()) return
        val limited = offsetMs.coerceIn(-MAX_LYRIC_OFFSET_MS, MAX_LYRIC_OFFSET_MS)
        lyricFixes.setOffset(song, lyricBase.lines, limited)
        applyLyricOffset(limited)
    }

    /** 歌词整体挪一点，正数是延后。 */
    fun nudgeLyric(deltaMs: Long) = setLyricOffset(_ui.value.lyricInfo.offsetMs + deltaMs)

    fun resetLyricOffset() = setLyricOffset(0)

    /** 这一句正在唱：整首歌词挪到让它从现在开始。 */
    fun alignLyricToNow(index: Int) {
        val line = _ui.value.lyrics.getOrNull(index) ?: return
        val now = controller?.currentPosition ?: _progress.value.positionMs
        nudgeLyric(now - (line.time * 1000).toLong())
    }

    /** 保存修正过的歌词；没登录或传不上去就先留在本机。 */
    fun saveLyric(song: Song, lines: List<LyricLine>, to: LyricSaveTo, onDone: () -> Unit = {}) {
        if (lines.isEmpty() || _ui.value.lyricInfo.saving) return
        _ui.value = _ui.value.copy(lyricInfo = _ui.value.lyricInfo.copy(saving = true))
        viewModelScope.launch {
            val clean = lines.sortedBy { it.time }.map { it.copy(time = it.time.coerceAtLeast(0.0)) }
            val result = try {
                val saved = biliLyrics.save(song, clean, to)
                toast(
                    when (to) {
                        LyricSaveTo.DEVICE -> tr("已保存，只在本机使用")
                        LyricSaveTo.ACCOUNT -> tr("已同步到本站账号，换设备也能用")
                        LyricSaveTo.EVERYONE -> tr("已保存，别人播放这个视频时可以用这份歌词")
                    }
                )
                saved
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                val reason = e.message ?: tr("网络异常")
                toast(
                    when {
                        CookieStore.appTokenValue().isBlank() -> tr("已存在本机。登录本站账号后再保存一次，就能同步或共享")
                        to == LyricSaveTo.ACCOUNT -> tr("已存在本机，没能同步：{reason}", "reason" to reason)
                        else -> tr("已存在本机，没能共享：{reason}", "reason" to reason)
                    }
                )
                SongLyric(clean, LyricOrigin.MINE, owned = true)
            }
            _ui.value = _ui.value.copy(lyricInfo = _ui.value.lyricInfo.copy(saving = false))
            showLyric(song, result)
            onDone()
        }
    }

    /** 不要自己的修正了：退回别人的修正或自动找的歌词。 */
    fun withdrawLyric() {
        val song = _ui.value.current ?: return
        if (_ui.value.lyricInfo.saving) return
        _ui.value = _ui.value.copy(lyricInfo = _ui.value.lyricInfo.copy(saving = true))
        viewModelScope.launch {
            val result = runCatching {
                if (BiliMusic.isBili(song)) biliLyrics.withdraw(song, lyricBase.origin) else {
                    lyricFixes.setCorrection(song, null)
                    var found = SongLyric()
                    lyricLoader.load(song) { found = it }
                    found
                }
            }
            _ui.value = _ui.value.copy(lyricInfo = _ui.value.lyricInfo.copy(saving = false))
            result.onSuccess { showLyric(song, it) }
                .onFailure { toast(tr("没能撤回：{reason}", "reason" to (it.message ?: tr("网络异常")))) }
        }
    }

    // ==================== 收藏 / 歌单 ====================
    fun toggleFav(song: Song) {
        val nowFav = libraryVm.toggleFavorite(song)
        pushMineToState()
        toast(if (nowFav) tr("已收藏") else tr("已取消收藏"))
        // 关注你的人能在动态里看到（按你的公开设置）
        if (_ui.value.loggedIn && !song.isLocal) viewModelScope.launch {
            runCatching { socialRepo.recordActivity("favorite", song, removed = !nowFav) }
                .onFailure { Log.w(TAG, "记录收藏动态失败", it) }
        }
    }
    fun isFav(song: Song) = libraryVm.isFavorite(song)

    fun createPlaylist(name: String, songs: List<Song> = emptyList()) {
        libraryVm.createPlaylist(name, songs)
        pushMineToState()
    }
    fun deletePlaylist(id: String) {
        libraryVm.deletePlaylist(id)
        pushMineToState()
    }
    fun addToPlaylist(playlistId: String, song: Song) {
        val ok = libraryVm.addToPlaylist(playlistId, song)
        pushMineToState()
        toast(if (ok) tr("已添加到歌单") else tr("歌曲已在歌单中"))
    }
    fun removeFromPlaylist(playlistId: String, songIndex: Int, song: Song) {
        libraryVm.removeFromPlaylist(playlistId, songIndex, song)
        pushMineToState()
    }

    /** 一次把多首加进播放列表，已经在里面的跳过。 */
    fun addAllToQueue(songs: List<Song>) {
        val c = controller ?: return
        val fresh = songs.filter { song -> queue.none { sameSong(it, song) } }
        if (fresh.isEmpty()) { toast(tr("已在播放列表")); return }
        if (queue.isEmpty()) { playAll(fresh); return }
        queue.addAll(fresh)
        c.addMediaItems(fresh.map { it.toMediaItem() })
        syncFromController()
        toast(tr("已添加到播放列表"))
        saveQueue()
    }

    /** 播放全部：将一批歌曲替换当前队列并从第 0 首开始播放 */
    fun playAll(songs: List<Song>, index: Int = 0, positionMs: Long = 0, play: Boolean = true) {
        if (songs.isEmpty()) { toast(tr("列表为空")); return }
        incoming?.finishNow()
        load(songs, index, positionMs, play)
    }

    private fun load(songs: List<Song>, index: Int, positionMs: Long, play: Boolean) {
        val c = controller ?: return
        val list = songs.toList()
        queue.clear()
        queue.addAll(list)
        c.setMediaItems(list.map { it.toMediaItem() }, index.coerceIn(list.indices), positionMs.coerceAtLeast(0))
        c.prepare()
        if (play) c.play() else c.pause()
        syncFromController()
        saveQueue()
    }

    /**
     * 点了底部播放条里的视频：从当前位置转成音乐接着放，暂停着的就保持暂停。
     * 只是想打开播放器，所以不清空原来的播放列表，插在正在放的歌后面。播放器没就绪时返回 false。
     */
    fun continueAsMusic(video: VideoSession): Boolean {
        val detail = video.detail ?: return false
        val c = controller
        if (c == null) { toast(tr("播放器尚未就绪，请稍后再试")); return false }
        val (songs, index) = insertIntoQueue(
            queue.toList(), c.currentMediaItemIndex, BiliMusic.allPages(detail), video.pageIndex
        )
        switchToMusic(video, songs, index)
        return true
    }

    /** 视频页的「听视频」：从当前位置接着放音频。播放器没就绪时返回 false。 */
    fun listenToVideo(songs: List<Song>, index: Int, positionMs: Long): Boolean {
        if (songs.isEmpty()) return false
        if (controller == null) { toast(tr("播放器尚未就绪，请稍后再试")); return false }
        val video = VideoNow.session
        if (video != null && !video.core.paused) switchToMusic(video, songs, index)
        else playAll(songs, index, positionMs)
        return true
    }

    /** 正在转成音乐的视频：歌已经换好、静音准备着，响的还是视频。 */
    private var incoming: VideoHandoff? = null

    /** 视频转成音乐没成，播放器界面要收起来。 */
    val closePlayer = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    private fun switchToMusic(video: VideoSession, songs: List<Song>, index: Int) {
        if (incoming?.video === video) return
        incoming?.finishNow()
        val music = PlaybackService.sound
        if (music == null || !video.core.isPlaying) {
            // 停着或正在缓冲，本来就没有声音，直接换
            val position = video.handoffMs
            val playing = !video.core.paused
            VideoNow.onMusicPlaying()
            load(songs, index, position, playing)
            return
        }
        val handoff = VideoHandoff(video, music) { from, playing ->
            incoming = null
            controller?.let { c ->
                if (from != null) {
                    c.seekTo(from)
                    if (playing) c.play()
                }
            }
            syncFromController()
            updateProgressLoop()
        }
        incoming = handoff
        load(songs, index, handoff.startMs, play = false)
        handoff.start(viewModelScope)
        updateProgressLoop()
    }

    /** 点统计里的歌或视频；歌从这一首起按排行往下放。 */
    fun openStat(items: List<StatItem>, index: Int) {
        val item = items[index]
        val song = item.song
        when {
            item.kind == StatKind.MUSIC -> song?.let { items.mapNotNull(StatItem::song).let { songs -> playAll(songs, songs.indexOf(it)) } }
            song != null -> watchLocal(song)
            else -> VideoNow.openRequest = VideoRequest(item.key.removePrefix(StatKind.VIDEO.prefix))
        }
    }

    /** 播放器里的「看视频」：回到这首歌对应的视频，从听到的位置接着看。 */
    fun watchCurrentVideo() {
        incoming?.let {
            // 还没换完，视频一直没停，直接回去
            incoming = null
            it.abandon()
            syncFromController()
            VideoNow.openRequest = VideoRequest(it.video.bvid)
            return
        }
        val (bvid, page) = _ui.value.current?.let(BiliMusic::parse) ?: return
        val position = controller?.currentPosition?.coerceAtLeast(0) ?: 0
        controller?.pause()
        VideoNow.openRequest = VideoRequest(bvid, VideoStart(position, page = page))
    }

    /** 看本地视频，音乐和在线视频先停下。 */
    fun watchLocal(song: Song, startMs: Long = 0) {
        if (!localMedia.watch(song, startMs)) return
        controller?.pause()
        VideoNow.core?.pause()
    }

    /** 播放器里的「看视频」：从听到的位置接着看。 */
    fun watchCurrentLocal() {
        val song = _ui.value.current ?: return
        watchLocal(song, controller?.currentPosition?.coerceAtLeast(0) ?: 0)
    }

    /** 本地视频只听声音：插到播放列表里，从看到的位置接着放。 */
    fun listenToLocal(song: Song, positionMs: Long) {
        val c = controller
        if (c == null) { toast(tr("播放器尚未就绪，请稍后再试")); return }
        localMedia.closeVideo()
        incoming?.finishNow()
        switchTo(c, song, positionMs)
        c.play()
    }

    private fun pushMineToState() {
        localMedia.onSongsChanged()
        _ui.value = _ui.value.copy(
            history = local.history.toList(),
            favorites = local.favorites.toList(),
            // 歌单里的歌是原地增删的，不复制一份界面看不出变化
            playlists = local.playlists.map { it.copy(songs = it.songs.toMutableList()) }
        )
    }

    // ==================== 个性化设置 ====================
    // 全局背景
    fun setGlobalBgEnabled(v: Boolean) {
        val updated = settingsVm.setGlobalBgEnabled(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setGlobalMaskAlpha(v: Float) {
        val updated = settingsVm.setGlobalMaskAlpha(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setGlobalBlurRadius(v: Int) {
        val updated = settingsVm.setGlobalBlurRadius(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    // 全屏播放器背景
    fun setFpBgSource(src: BgSource) {
        val updated = settingsVm.setFpBgSource(src, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setFpMaskAlpha(v: Float) {
        val updated = settingsVm.setFpMaskAlpha(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setFpBlurRadius(v: Int) {
        val updated = settingsVm.setFpBlurRadius(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setCacheEnabled(v: Boolean) {
        val updated = settingsVm.setCacheEnabled(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setSocialPushEnabled(v: Boolean) {
        val updated = settingsVm.setSocialPushEnabled(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setLanguage(tag: String) {
        val updated = settingsVm.setLanguage(tag, _ui.value.settings)
        NekoI18n.setLanguage(getApplication(), tag)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setFestivalTheme(v: FestivalTheme) {
        val updated = settingsVm.setFestivalTheme(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setFestivalNetworkTime(v: Boolean) {
        val updated = settingsVm.setFestivalNetworkTime(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setFestivalZone(v: String) {
        val updated = settingsVm.setFestivalZone(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    /** 每年的跨年烟花只放一次；返回这次该不该放。 */
    fun celebrate(year: Int): Boolean = (festivalStore.celebratedYear != year).also { if (it) festivalStore.celebratedYear = year }

    fun setControlAlpha(v: Float) {
        val updated = settingsVm.setControlAlpha(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setLandscapeMode(v: Boolean) {
        val updated = settingsVm.setLandscapeMode(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setUiScale(scale: Float) {
        val updated = settingsVm.setUiScale(scale, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setCustomFont(path: String, name: String) {
        val updated = settingsVm.setCustomFontPath(path, name, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun clearCustomFont() {
        val path = _ui.value.settings.customFontPath
        if (path.isNotBlank()) {
            runCatching { top.nekoh2o.player.ui.theme.CustomFont.clear(getApplication(), path) }
        }
        setCustomFont("", "")
    }
    fun setQuality(level: String) {
        viewModelScope.launch { CookieStore.setLevel(level) }
        _ui.value = _ui.value.copy(quality = level)
        toast(tr("音质已切换"))
    }

    /** 缓冲太慢时换一档音质：正在放的这首马上从当前位置重新取。 */
    fun switchQualityNow(level: String) {
        if (level == _ui.value.quality) return
        _ui.value = _ui.value.copy(quality = level)
        viewModelScope.launch {
            CookieStore.setLevel(level)
            val c = controller ?: return@launch
            val position = c.currentPosition
            c.stop()
            c.seekTo(position)
            c.prepare()
        }
    }

    /** 在存储管理里挑一张存过的当背景。 */
    fun useWallpaper(id: String) {
        val wallpaper = wallpapers.cache[id]?.wallpaper ?: return
        viewModelScope.launch { wallpapers.use(wallpaper) }
    }

    /** 存储管理里显示的账号名字，和退出时要做的事。 */
    private inner class Accounts : StorageAccounts {
        override fun name(id: String): String = when (id) {
            "site" -> SavedLogin.decode(CookieStore.appUserValue())?.run { nickname ?: username }.orEmpty()
            "netease" -> _ui.value.ncAccount.nickname
            "kugou0", "kugou1" -> _ui.value.kgAccount.run { if ("kugou$platform" == id) nickname else "" }
            "bili" -> BiliSession.account.value.name
            else -> ""
        }

        override suspend fun signOut(id: String) = withContext(Dispatchers.Main.immediate) {
            when (id) {
                "site" -> endLogin()
                "netease" -> {
                    CookieStore.setUserCookie("")
                    _ui.value = _ui.value.copy(ncCookie = "", ncAccount = NcAccountState())
                    markCredentialsChanged()
                }
                "kugou0" -> { logoutKgCookie(0) }
                "kugou1" -> { logoutKgCookie(1) }
                "bili" -> BiliSession.logout()
            }
        }
    }

    // ==================== 网易云 Cookie 管理 ====================
    fun loadNcCookie() {
        _ui.value = _ui.value.copy(ncCookie = neteaseVm.getNcCookie())
    }

    fun saveNcCookie(cookie: String) {
        neteaseVm.saveNcCookie(cookie) {
            _ui.value = _ui.value.copy(ncCookie = cookie.trim())
            markCredentialsChanged()
            toast(tr("Cookie 已保存"))
        }
    }

    fun clearNcCookie() {
        neteaseVm.clearNcCookie {
            _ui.value = _ui.value.copy(ncCookie = "")
            markCredentialsChanged()
            toast(tr("Cookie 已清除"))
        }
    }
    fun setSleepTimer(minutes: Int) {
        SleepTimer.set(minutes)
        toast(if (minutes <= 0) tr("已取消定时关闭") else tr("将在 {minutes} 分钟后暂停", "minutes" to minutes))
    }

    // ==================== 倍速 ====================
    fun setPlaybackSpeed(speed: Float) {
        controller?.setPlaybackSpeed(speed)
        val updated = settingsVm.setPlaybackSpeed(speed, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }

    fun setFadePlayback(enabled: Boolean) {
        val updated = settingsVm.setFadePlayback(enabled, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }

    fun setFadeMilliseconds(milliseconds: Int) {
        val updated = settingsVm.setFadeMilliseconds(milliseconds, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }

    // ==================== 下载 ====================
    /**
     * 下载歌曲到本地（音频 + .lrc 歌词）。
     * @param quality 音质标识：standard / higher / exhigh / lossless
     */
    fun downloadSong(song: Song, quality: String = _ui.value.quality) {
        Downloader.scope.launch {
            downloadVm.downloadSong(
                song = song,
                quality = quality,
                downloadDirUri = _ui.value.settings.downloadDirUri,
                onSuccess = {
                    _ui.value = _ui.value.copy(downloadedSongs = DownloadIndex.all())
                    toast(tr("已下载：{title}", "title" to song.nm))
                },
                onError = { error ->
                    toast(error)
                }
            )
        }
    }

    /** 删除一首已下载歌曲（同时删除索引和文件）。 */
    fun removeDownloaded(song: Song) {
        val deleted = downloadVm.removeDownloaded(song)
        _ui.value = _ui.value.copy(downloadedSongs = DownloadIndex.all())
        toast(if (deleted) tr("已删除") else tr("记录已移除，但文件没能删掉，请到下载文件夹里手动删除"))
    }

    /** 刷新已下载列表 */
    fun refreshDownloaded() {
        _ui.value = _ui.value.copy(downloadedSongs = downloadVm.getDownloadedSongs())
    }

    fun setDownloadDir(uri: String) {
        val updated = settingsVm.setDownloadDir(uri, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }

    /** 重试失败的下载任务 */
    fun retryDownload(song: Song, quality: String) {
        downloadSong(song, quality)
    }

    // ==================== 悬浮窗歌词设置 ====================
    fun setFloatingLyricDoubleRow(v: Boolean) {
        val updated = settingsVm.setFloatingLyricDoubleRow(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }
    fun setFloatingLyricShowTranslation(v: Boolean) {
        val updated = settingsVm.setFloatingLyricShowTranslation(v, _ui.value.settings)
        _ui.value = _ui.value.copy(settings = updated)
    }

    fun setFloatingLyricStyle(style: LyricStyle) {
        _ui.value = _ui.value.copy(settings = settingsVm.setFloatingLyricStyle(style, _ui.value.settings))
    }
    fun setSpectrum(spectrum: SpectrumSettings) {
        _ui.value = _ui.value.copy(settings = settingsVm.setSpectrum(spectrum, _ui.value.settings))
    }
    fun resetFloatingLyricPosition() = settingsVm.resetFloatingLyricPosition()

    // ==================== 悬浮窗歌词 ====================
    /**
     * 切换悬浮窗歌词开关。
     * 若未授权悬浮窗权限，跳转系统授权页（调用方在此之前应已向用户说明原因）。
     */
    fun toggleFloatingLyric(context: Context) {
        val wantEnable = !_ui.value.settings.floatingLyricEnabled
        if (wantEnable && !SystemPermissions.canDrawOverlays(context)) {
            val intent = Intent(
                Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                android.net.Uri.parse("package:${context.packageName}")
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
            return
        }
        FloatingLyricService.switch(context, wantEnable)
    }

    private fun setFloatingLyricEnabled(enabled: Boolean) {
        _ui.value = _ui.value.copy(settings = settingsVm.setFloatingLyricEnabled(enabled, _ui.value.settings))
    }

    /** 开着悬浮歌词，但窗口已经随进程或长时间暂停没了：重新打开；权限被收回了就把开关关上。 */
    private fun resumeFloatingLyric() {
        if (!_ui.value.settings.floatingLyricEnabled || FloatingLyricState.enabled.value) return
        if (!SystemPermissions.canDrawOverlays(appContext)) return setFloatingLyricEnabled(false)
        runCatching { appContext.startService(Intent(appContext, FloatingLyricService::class.java)) }
            .onFailure { Log.w(TAG, "悬浮歌词没有打开", it) }
    }

    // ==================== 电池优化豁免 ====================
    /**
     * 请求忽略电池优化，已豁免时提示用户。
     * 调用方在此之前应已向用户说明为何需要该权限。
     */
    fun requestIgnoreBatteryOptimizations(context: Context) {
        if (!SystemPermissions.ignoresBatteryOptimizations(context)) {
            val intent = Intent(
                Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                android.net.Uri.parse("package:${context.packageName}")
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            context.startActivity(intent)
        } else {
            toast(tr("已豁免电池优化"))
        }
    }

    // ==================== 登录与同步 ====================
    fun refreshLogin() {
        viewModelScope.launch {
            runCatching {
                CookieStore.awaitReady()
                refreshLoginInternal()
            }.onFailure { Log.e(TAG, "刷新登录状态失败", it) }
        }
    }

    /** 启动时先显示保存的账号，不等网络；登录是否有效由 [refreshLoginInternal] 在后台核对。 */
    private fun showSavedLogin() {
        if (CookieStore.appTokenValue().isEmpty()) return
        val saved = SavedLogin.decode(CookieStore.appUserValue()) ?: return
        _ui.value = _ui.value.copy(user = saved, loggedIn = true)
        cloudSync.bindAccount(saved.id)
    }

    /** 上次核对没有结论（连不上），回到前台时再试。 */
    @Volatile private var loginUnchecked = false

    /**
     * 向服务器核对保存的登录。只有服务器明确说失效才退出；
     * 连不上时保留现有的登录状态，稍后再试，不会显示成「未登录」。
     */
    private suspend fun refreshLoginInternal() {
        if (CookieStore.appTokenValue().isEmpty()) {
            loginUnchecked = false
            return
        }
        when (val result = checkLoginPatiently(wait = { kotlinx.coroutines.delay(1000L * it) }) { userRepo.checkMe() }) {
            is LoginCheck.Valid -> {
                loginUnchecked = false
                val u = result.user
                _ui.value = _ui.value.copy(user = u, loggedIn = true)
                CookieStore.setAppUser(SavedLogin.encode(u))
                // 先绑定账号，再自动同步；同步层先 GET，失败则不会上传任何内容
                cloudSync.bindAccount(u.id)
                cloudSync.onLoggedIn()
                // 登录成功后检测网易云 Cookie 有效性
                checkNcCookieValidity()
            }
            LoginCheck.Expired -> {
                loginUnchecked = false
                Log.w(TAG, "登录已失效")
                CookieStore.clearAppToken()
                _ui.value = _ui.value.copy(user = null, loggedIn = false)
                cloudSync.onLoggedOut()
                toast(tr("登录已失效，请重新登录"))
            }
            LoginCheck.Unknown -> {
                loginUnchecked = true
                Log.w(TAG, "暂时无法核对登录状态，保留现有状态")
                // 还没显示过账号（刚从旧版本升级、没有保存的账号信息）才提示
                if (!_ui.value.loggedIn) toast(tr("网络异常，暂时无法获取账号信息"))
            }
        }
    }

    fun onSsoLoggedIn() = refreshLogin()

    // 浏览器登录完成后，账户中心通过深链回跳并携带 JWT：存下 token 再拉取用户信息
    fun onSsoTokenReceived(token: String) {
        viewModelScope.launch {
            runCatching {
                CookieStore.awaitReady()
                CookieStore.setAppToken(token)
                refreshLoginInternal()
            }.onFailure {
                Log.e(TAG, "处理登录回跳失败", it)
                toast(tr("登录状态保存失败，请重试"))
            }
        }
    }

    /** 云端覆盖/合并到本地后，刷新界面状态；凭据变化时刷新账号信息。 */
    private fun onCloudApplied(sections: Set<SyncSection>) {
        if (SyncSection.FAVORITES in sections || SyncSection.HISTORY in sections || SyncSection.PLAYLISTS in sections) {
            pushMineToState()
            localMedia.onSongsChanged(fromCloud = true)
        }
        if (SyncSection.CREDENTIALS in sections) {
            viewModelScope.launch {
                loadNcCookie()
                _ui.value = _ui.value.copy(kgAccount = KgAccountState(platform = CookieStore.kgPlatformValue()))
                refreshKgAccount()
                checkNcCookieValidity()
            }
        }
    }

    /** 网易云 / 酷狗登录发生本地变更（登录、清除、切换平台）。 */
    private fun markCredentialsChanged() = local.touch(SyncSection.CREDENTIALS)

    /** Activity 回到前台时调用，同步层自行节流。 */
    fun onAppForeground() {
        returns.value++
        socialVm.setForeground(true)
        cloudSync.onForeground()
        resumeFloatingLyric()
        if (loginUnchecked) refreshLogin()
        // 启动时播放服务连接失败的话，回到前台再试一次
        if (controller == null) {
            controllerRetryJob?.cancel()
            controllerRetryJob = null
            controllerAttempts = 0
            connectController()
        }
    }

    fun onAppBackground() = socialVm.setForeground(false)

    fun logout() {
        viewModelScope.launch {
            endLogin()
            toast(tr("已退出登录"))
        }
    }

    private suspend fun endLogin() {
        runCatching { socialRepo.stopListening() }
        listeningReporter.reset()
        userRepo.logout()
        ApiFactory.cookieJar.clear()
        CookieStore.clearAppToken()
        _ui.value = _ui.value.copy(user = null, loggedIn = false)
        cloudSync.onLoggedOut()
    }

    // ==================== 网易云相关 ====================

    /**
     * 冷启动检测网易云 Cookie 有效性
     */
    fun checkNcCookieValidity() {
        if (!CookieStore.hasNcUserCookie()) return
        viewModelScope.launch {
            runCatching {
                val valid = userRepo.checkNcLoginStatus()
                if (!valid) {
                    toast(tr("网易云 Cookie 已失效，请重新登录"))
                    // 清除失效的网易云账号信息
                    _ui.value = _ui.value.copy(
                        ncAccount = NcAccountState(isValid = false)
                    )
                } else {
                    // Cookie 有效时加载账号信息
                    refreshNcAccount()
                }
            }.onFailure { Log.w(TAG, "检测网易云登录状态失败", it) }
        }
    }

    /**
     * 刷新网易云账号信息（含会员状态）
     */
    fun refreshNcAccount() {
        viewModelScope.launch {
            val resp = userRepo.fetchNcAccount()
            if (resp != null && resp.code == 200 && resp.account != null && resp.profile != null) {
                _ui.value = _ui.value.copy(
                    ncAccount = NcAccountState(
                        userId = resp.account.id,
                        nickname = resp.profile.nickname,
                        avatarUrl = resp.profile.avatarUrl,
                        vipType = resp.account.vipType,
                        vipExpireTime = resp.account.viptypeVersion,
                        isValid = true
                    )
                )
            }
        }
    }
    // ==================== QR 扫码登录（网易云） ====================
    suspend fun qrKeyOnce(): String? = neteaseVm.getQrKey()
    suspend fun qrCreateOnce(key: String): String? = neteaseVm.createQr(key)
    suspend fun qrCheckOnce(key: String): Int {
        val code = neteaseVm.checkQrStatus(key)
        if (code == 803) {
            _ui.value = _ui.value.copy(toast = tr("网易云登录成功"))
            markCredentialsChanged()
        }
        return code
    }

    // ==================== 网易云相关功能 ====================

    /**
     * 获取网易云账号信息（含会员状态）
     */
    suspend fun fetchNcAccount() = userRepo.fetchNcAccount()

    /**
     * 获取网易云用户歌单
     */
    suspend fun fetchNcPlaylists(uid: Long): List<top.nekoh2o.player.data.model.NcPlaylistItem> {
        return userRepo.fetchNcPlaylists(uid)
    }

    /**
     * 获取红心歌曲列表
     */
    suspend fun fetchNcLikeSongs(uid: Long): List<Song> {
        val ids = userRepo.fetchNcLikeList(uid)
        return repo.songsByIds(ids)
    }

    /**
     * 获取播放记录
     */
    suspend fun fetchNcPlayRecord(uid: Long, type: Int = 1): List<top.nekoh2o.player.data.model.NcRecordItem> {
        return userRepo.fetchNcRecord(uid, type)
    }

    /**
     * 导入网易云歌单到本地
     */
    fun importNcPlaylistToLocal(playlist: top.nekoh2o.player.data.model.NcPlaylistItem) {
        viewModelScope.launch {
            val songs = neteaseVm.getPlaylistDetail(playlist.id)
            if (songs.isEmpty()) {
                toast(tr("歌单为空或获取失败"))
                return@launch
            }
            // 创建新播放列表并添加歌曲
            createPlaylist(playlist.name, songs)
            toast(tr("已导入歌单：{name}（{count} 首）", "name" to playlist.name, "count" to songs.size))
        }
    }

    /**
     * 导入红心歌曲到本地收藏
     */
    fun importNcLikeSongsToLocal(songs: List<Song>) {
        libraryVm.importNeteaseHeartToLocal(songs)
        pushMineToState()
        toast(tr("已导入 {count} 首红心歌曲到收藏", "count" to songs.size))
    }

    /**
     * 导入播放记录到本地历史
     */
    fun importNcRecordToLocal(songs: List<Song>) {
        libraryVm.importNeteaseRecordToLocal(songs)
        pushMineToState()
        toast(tr("已导入 {count} 首播放记录到历史", "count" to songs.size))
    }

    // ==================== 提示 ====================
    fun toast(msg: String) { _ui.value = _ui.value.copy(toast = msg) }
    fun clearToast() { _ui.value = _ui.value.copy(toast = null) }

    // ==================== 播放状态保存/恢复 ====================

    /** 界面关掉过而音乐还在的，接着显示正在放的；否则把上次的播放列表放回去，停在上次的位置等用户点播放。 */
    private fun restorePlayback(c: MediaController) {
        applyPlayMode(c, PlayMode.of(settingsStore.playMode))
        if (c.mediaItemCount > 0 && c.mediaItemCount == queue.size) {
            onSongChanged()
            syncFromController()
            updateProgressLoop()
            return
        }
        queue.clear()
        val saved = settingsStore.loadPlaybackState() ?: return
        try {
            load(saved.queue, saved.currentIndex, saved.position, play = false)
        } catch (error: Exception) {
            // 旧版本保存的队列可能缺字段或已损坏；清掉状态继续启动
            AppLog.error(TAG, "恢复播放状态失败，已清除保存的队列", error)
            queue.clear()
            runCatching { c.clearMediaItems() }
            settingsStore.clearPlaybackState()
            syncFromController()
        }
    }

    /** 播放列表变了之后调用。 */
    private fun saveQueue() {
        val c = controller ?: return
        settingsStore.savePlaybackState(queue.toList(), c.currentMediaItemIndex.coerceAtLeast(0), c.currentPosition.coerceAtLeast(0))
    }

    fun setAudioEffectEngine(engine: AudioEffectEngine) {
        viewModelScope.launch {
            val updated = _ui.value.settings.copy(
                audioEffects = _ui.value.settings.audioEffects.copy(engine = engine)
            )
            settingsStore.save(updated)
            _ui.value = _ui.value.copy(settings = updated)
            notifyAudioEffectsChanged(updated.audioEffects)
        }
    }

    fun setEqBands(bands: List<Float>) {
        viewModelScope.launch {
            val updated = _ui.value.settings.copy(
                audioEffects = _ui.value.settings.audioEffects.copy(
                    eqBands = bands,
                    eqPresetName = ""
                )
            )
            settingsStore.save(updated)
            _ui.value = _ui.value.copy(settings = updated)
            notifyAudioEffectsChanged(updated.audioEffects)
        }
    }

    fun setEqPreset(presetName: String) {
        viewModelScope.launch {
            val bands = EQPresets.presets[presetName] ?: return@launch
            val updated = _ui.value.settings.copy(
                audioEffects = _ui.value.settings.audioEffects.copy(
                    eqBands = bands,
                    eqPresetName = presetName
                )
            )
            settingsStore.save(updated)
            _ui.value = _ui.value.copy(settings = updated)
            notifyAudioEffectsChanged(updated.audioEffects)
        }
    }

    fun setBassBoost(strength: Int) {
        updateAudioEffect { it.copy(bassBoost = strength.coerceIn(0, 100)) }
    }

    fun setVirtualizer(strength: Int) {
        updateAudioEffect { it.copy(virtualizer = strength.coerceIn(0, 100)) }
    }

    fun setReverbWet(wet: Int) {
        updateAudioEffect { it.copy(reverbWet = wet.coerceIn(0, 100)) }
    }

    fun setReverbRoomSize(size: Int) {
        updateAudioEffect { it.copy(reverbRoomSize = size.coerceIn(0, 100)) }
    }

    fun setReverbDamping(damping: Int) {
        updateAudioEffect { it.copy(reverbDamping = damping.coerceIn(0, 100)) }
    }

    fun setLoudnessGain(gain: Int) {
        updateAudioEffect { it.copy(loudnessGain = gain.coerceIn(0, 100)) }
    }

    fun setMasteringPreset(id: Int) {
        updateAudioEffect { it.copy(masteringPresetId = id).normalized() }
    }

    fun setMasteringMix(mix: Int) {
        updateAudioEffect { it.copy(masteringMix = mix.coerceIn(0, 100)) }
    }

    fun resetAudioEffects() {
        updateAudioEffect { AudioEffectSettings(engine = it.engine) }
    }

    private fun updateAudioEffect(transform: (AudioEffectSettings) -> AudioEffectSettings) {
        viewModelScope.launch {
            val newEffects = transform(_ui.value.settings.audioEffects).normalized()
            val updated = _ui.value.settings.copy(audioEffects = newEffects)
            settingsStore.save(updated)
            _ui.value = _ui.value.copy(settings = updated)
            notifyAudioEffectsChanged(newEffects)
        }
    }

    private fun notifyAudioEffectsChanged(effects: AudioEffectSettings) {
        val intent = Intent(getApplication<Application>(), PlaybackService::class.java).apply {
            action = "top.nekoh2o.player.ACTION_UPDATE_AUDIO_EFFECTS"
            putExtra("engine", effects.engine.value)
            putExtra("eq_bands", effects.eqBands.toFloatArray())
            putExtra("bass_boost", effects.bassBoost)
            putExtra("virtualizer", effects.virtualizer)
            putExtra("reverb_wet", effects.reverbWet)
            putExtra("reverb_room_size", effects.reverbRoomSize)
            putExtra("reverb_damping", effects.reverbDamping)
            putExtra("loudness_gain", effects.loudnessGain)
            putExtra("mastering_preset", effects.masteringPresetId)
            putExtra("mastering_mix", effects.masteringMix)
        }
        getApplication<Application>().startService(intent)
    }

    override fun onCleared() {
        if (FloatingLyricState.feeder === lyricFeed) FloatingLyricState.feeder = null
        stopProgressLoop()
        controllerRetryJob?.cancel()
        VideoNow.onVideoPlaying = {}
        socialVm.stop()
        if (StorageCenter.accounts === accounts) StorageCenter.accounts = null
        controller?.release()
        super.onCleared()
    }

    companion object {
        /** 歌词最多提前或延后十分钟。 */
        private const val MAX_LYRIC_OFFSET_MS = 600_000L
        private const val TAG = "PlayerViewModel"
        private const val MAX_CONTROLLER_ATTEMPTS = 5
    }
}

private fun sameSong(a: Song, b: Song) = a.source == b.source && a.id == b.id && a.hash == b.hash

/**
 * 把 [songs] 插到正在放的那首后面，返回新列表和 [songs] 第 [index] 首的位置。
 * 那一首已经在列表里时直接用原来的，不会越点越多。
 */
internal fun insertIntoQueue(queue: List<Song>, current: Int, songs: List<Song>, index: Int): Pair<List<Song>, Int> {
    val target = songs[index]
    val known = queue.indexOfFirst { sameSong(it, target) }
    if (known >= 0) return queue to known
    val fresh = songs.filter { song -> queue.none { sameSong(it, song) } }
    val at = (current + 1).coerceIn(0, queue.size)
    return queue.take(at) + fresh + queue.drop(at) to at + fresh.indexOf(target)
}
