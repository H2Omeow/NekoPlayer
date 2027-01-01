package top.nekoh2o.player.ui.screens.video

import android.content.Context
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import top.nekoh2o.player.asr.ExtraSubtitles
import top.nekoh2o.player.asr.LyricGenerator
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.BiliChapter
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.bilibili.BiliSession
import top.nekoh2o.player.data.bilibili.BiliSubtitle
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.bilibili.PlayerInfo
import top.nekoh2o.player.data.bilibili.PlaySource
import top.nekoh2o.player.data.bilibili.UpCard
import top.nekoh2o.player.data.bilibili.VideoDetail
import top.nekoh2o.player.data.bilibili.VideoItem
import top.nekoh2o.player.data.bilibili.pickSubtitle
import top.nekoh2o.player.data.bilibili.subtitleAt
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.stats.StatsCenter
import top.nekoh2o.player.data.store.LyricFixStore
import top.nekoh2o.player.data.store.VideoHistoryStore
import top.nekoh2o.player.data.store.VideoSettings
import top.nekoh2o.player.data.store.VideoSettingsStore
import top.nekoh2o.player.data.store.WatchEntry
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.lyric.SubtitleCue
import top.nekoh2o.player.ui.screens.video.live.LiveSession

/** 默认清晰度逐级降档：播放失败一次降一档（直链失效、本机解不了 4K 等）。 */
internal fun qualityFor(base: Int, step: Int): Int {
    val order = intArrayOf(120, 112, 80, 64, 32, 16)
    val start = order.indexOfFirst { it <= base }.let { if (it < 0) order.size - 1 else it }
    return order[(start + step).coerceAtMost(order.size - 1)]
}

/**
 * 打开视频时从哪里开始；都是 0 表示自动接着上次看。
 * 从音乐播放器切回来时只知道是第几 P，用 [page]（从 1 开始），这时一定从 [positionMs] 接着放。
 */
data class VideoStart(val positionMs: Long = 0, val cid: Long = 0, val page: Int = 0) {
    val auto: Boolean get() = positionMs == 0L && cid == 0L && page == 0
}

/** 视频页之外要求打开的视频。[fresh] 是重新打开，已经在放同一个也不接着用。 */
data class VideoRequest(val bvid: String, val start: VideoStart = VideoStart(), val fresh: Boolean = false)

/** 上次看到的位置值不值得跳过去：刚开头和快看完的都从头放。 */
internal fun worthResuming(positionMs: Long, durationSec: Int): Boolean =
    positionMs >= 5_000 && (durationSec <= 0 || positionMs <= durationSec * 1000L - 10_000)

/**
 * 一个正在看的视频：播放器、详情、弹幕和播放顺序。不跟页面走，
 * 离开视频页后由底部小播放器继续控制；由 [VideoNow] 创建和关闭。
 */
@Stable
class VideoSession internal constructor(
    context: Context,
    val bvid: String,
    private var start: VideoStart,
    private val repo: VideoRepository,
    private val history: VideoHistoryStore,
    private val settings: () -> VideoSettings,
    /** 合集放到下一集：换成另一个视频。 */
    private val advance: (String) -> Unit,
    onPlaying: () -> Unit
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    val core = VideoCore(context, scope, settings().player.defaultSpeed)

    var detail by mutableStateOf<VideoDetail?>(null)
    /** 点进来的那张卡片上有的内容；[detail] 还没到时页面先显示这些。 */
    val preview: VideoDetail = VideoPreviews.detail(bvid)
    var loading by mutableStateOf(true)
        private set
    /** 详情没取到的原因。 */
    var error by mutableStateOf<String?>(null)
        private set
    /** 详情有了，但播放地址没取到。 */
    var playError by mutableStateOf<String?>(null)
        private set
    var source by mutableStateOf<PlaySource?>(null)
        private set
    var danmaku by mutableStateOf<List<DanmakuItem>>(emptyList())
    var related by mutableStateOf<List<VideoItem>>(emptyList())
        private set
    var relatedLoading by mutableStateOf(false)
        private set
    var upCard by mutableStateOf<UpCard?>(null)
        private set
    var cid by mutableLongStateOf(0)
        private set
    /** 刚从上次看到的位置接着播，提示一下；0 表示不用提示。 */
    var resumedFromMs by mutableLongStateOf(0)
    /** 互动视频的剧情进度；普通视频为 null。 */
    var stein by mutableStateOf<SteinPlay?>(null)
        private set
    /** 这一段的字幕；[subtitlesFailed] 是没取到，不是没有。 */
    var subtitles by mutableStateOf<List<BiliSubtitle>>(emptyList())
        private set
    var subtitlesFailed by mutableStateOf(false)
        private set
    /** 正在显示的那一份；不显示时为 null。 */
    var subtitle by mutableStateOf<BiliSubtitle?>(null)
        private set
    /** 视频自己没有字幕，可以生成。 */
    var noSubtitles by mutableStateOf(false)
        private set
    private val app = context.applicationContext
    private var cues by mutableStateOf<List<SubtitleCue>>(emptyList())
    /** UP 主分的章节；没分时是空的。 */
    var chapters by mutableStateOf<List<BiliChapter>>(emptyList())
        private set
    val comments = CommentsState(repo, scope)
    /** 正在转成音乐；放完了不接着放下一集。 */
    internal var leaving = false
    /** 还没转完就被关掉时调用，这时还能取到进度。 */
    internal var onClosing: () -> Unit = {}

    private var upCardFor = 0L
    private var qualityStep by mutableIntStateOf(0)
    private var pickedQuality: Int? = null
    private var resumeAtMs = 0L
    /** 跟着这一段走的请求：弹幕、字幕、章节；换到别的段时一起取消。 */
    private var partJob = SupervisorJob(scope.coroutineContext[Job])
    private var subtitleJob: Job? = null
    private var info: Pair<Long, Deferred<PlayerInfo>>? = null
    private var sourceJob: Job? = null
    private var retries = 0

    init {
        core.onPlaying = onPlaying
        StatsCenter.follow(core.exo) { detail?.item?.let { StatsCenter.video(it.bvid, it.title, it.upName, it.cover) } }
        core.onPaused = { saveProgress(); report() }
        core.onEnded = ::onEnded
        core.onFatalError = {
            if (qualityStep < 3) {
                qualityStep += 1
                retries += 1
                fetchSource(fresh = retries % 2 == 1)
            }
        }
        load()
        scope.launch {
            LyricGenerator.results.collect { result ->
                val song = lyricSong ?: return@collect
                if (!result.success || !noSubtitles || LyricFixStore.key(song) != LyricFixStore.key(result.song)) return@collect
                val part = cid
                val found = ExtraSubtitles.load(app, song)
                if (part != cid) return@collect
                subtitles = found
                // 刚生成的就是现在想看的
                showSubtitle(found.lastOrNull())
            }
        }
        scope.launch {
            var ticks = 0
            while (true) {
                delay(250)
                stein?.onProgress(core.positionMs, core.durationMs)
                if (!core.isPlaying) continue
                ticks++
                if (ticks % 12 == 0) saveProgress()
                if (ticks % 60 == 0) report()
            }
        }
    }

    fun load() {
        loading = true
        error = null
        // 推荐、评论、UP 主的名片不用等详情，各自加载，谁也不等谁
        loadRelated()
        loadAround(preview)
        scope.launch {
            attempt { repo.detail(bvid) }
                .onSuccess { d ->
                    detail = d
                    loading = false
                    loadAround(d)
                    if (d.interactive) startStein(d) else startPlain(d)
                }
                .onFailure {
                    error = it.message?.ifBlank { null } ?: tr("加载失败")
                    loading = false
                }
        }
    }

    private fun loadRelated() {
        if (relatedLoading || related.isNotEmpty()) return
        relatedLoading = true
        scope.launch {
            attempt { repo.related(bvid) }.onSuccess { list -> related = list.distinctBy { it.bvid } }
            relatedLoading = false
        }
    }

    private fun loadAround(d: VideoDetail) {
        if (d.item.aid != 0L) comments.open(d.item.aid)
        if (d.owner.mid != 0L && upCardFor != d.owner.mid) {
            upCardFor = d.owner.mid
            scope.launch {
                attempt { repo.upCard(d.owner.mid) }.onSuccess { upCard = it }.onFailure { upCardFor = 0 }
            }
        }
    }

    // ==================== 播放哪一段 ====================

    val pages get() = detail?.pages.orEmpty()
    val pageIndex: Int get() = pages.indexOfFirst { it.cid == cid }.coerceAtLeast(0)

    /** 这一段是竖着拍的；画面出来之前先看 B 站给的尺寸。 */
    val portrait: Boolean
        get() = core.aspect?.let { it < 1f } ?: pages.firstOrNull { it.cid == cid }?.dimension?.portrait ?: false

    private fun durationSecOf(d: VideoDetail, cid: Long): Int =
        d.pages.firstOrNull { it.cid == cid }?.duration?.takeIf { it > 0 } ?: d.item.durationSec

    /** 这个视频当音乐接着放时该从哪里开始；放完了就从头来。 */
    val handoffMs: Long get() = when {
        core.ended -> 0L
        source == null -> resumeAtMs
        else -> core.currentPosition()
    }

    /** 已经打开着的视频跳到 [from]；详情还没到时先记下，加载完从那里开始。 */
    fun continueFrom(from: VideoStart) {
        if (from.auto) return
        start = from
        val d = detail ?: return
        if (stein != null) return
        val target = d.pages.firstOrNull { it.page == from.page }?.cid ?: from.cid.takeIf { it != 0L } ?: cid
        resumedFromMs = 0
        if (target != cid) playPart(target, from.positionMs) else {
            core.seekTo(from.positionMs)
            core.resume()
        }
    }

    private suspend fun startPlain(d: VideoDetail) {
        if (start.page > 0) {
            val page = d.pages.firstOrNull { it.page == start.page }
            playPart(page?.cid ?: d.cid, if (page != null || start.page == 1) start.positionMs else 0)
            return
        }
        val from = if (start.auto) lastWatched(d) else start
        val target = from.cid.takeIf { wanted -> d.pages.any { it.cid == wanted } } ?: d.cid
        // 记录属于别的分 P（被 UP 主换掉了）时，位置也不能用
        val position = from.positionMs.takeIf {
            (from.cid == 0L || from.cid == target) && worthResuming(it, durationSecOf(d, target))
        } ?: 0L
        resumedFromMs = position
        playPart(target, position)
    }

    /** 登录后以账号的观看进度为准，取不到或没有时用本机的。 */
    private suspend fun lastWatched(d: VideoDetail): VideoStart {
        if (!settings().player.rememberProgress) return VideoStart()
        if (BiliSession.isLogin()) {
            val cloud = withTimeoutOrNull(1500) { attempt { playerInfo(d, d.cid) }.getOrNull() }
            if (cloud != null && cloud.lastCid != 0L && cloud.lastPositionMs > 0) {
                return VideoStart(cloud.lastPositionMs, cloud.lastCid)
            }
        }
        val local = history.entry(bvid) ?: return VideoStart()
        return VideoStart(local.positionMs, local.cid)
    }

    /** 上次进度、剧情图、章节都在同一个接口里，同一段只问一次；失败的不留。 */
    private suspend fun playerInfo(d: VideoDetail, cid: Long): PlayerInfo {
        info?.takeIf { it.first == cid }?.let { return it.second.await() }
        val asked = scope.async { repo.playerInfo(bvid, d.item.aid, cid) }
        info = cid to asked
        asked.invokeOnCompletion { if (it != null && info?.second === asked) info = null }
        return asked.await()
    }

    private suspend fun startStein(d: VideoDetail) {
        val graph = attempt { playerInfo(d, d.cid).graphVersion }.getOrDefault(0)
        if (graph == 0L) {
            // 取不到剧情图就当普通视频放第一段，总比打不开强
            playPart(d.cid, 0)
            return
        }
        stein = SteinPlay(
            scope = scope,
            fetch = { edge -> repo.steinNode(bvid, graph, edge) },
            play = ::playPart,
            pause = core::pause
        ).also { it.start(d.cid) }
    }

    /** 用户点了选集。 */
    fun selectPage(index: Int) {
        val page = pages.getOrNull(index) ?: return
        if (page.cid == cid) return
        saveProgress()
        report()
        resumedFromMs = 0
        playPart(page.cid, 0)
    }

    private fun playPart(cid: Long, startMs: Long) {
        val d = detail ?: return
        partJob.cancel()
        partJob = SupervisorJob(scope.coroutineContext[Job])
        this.cid = cid
        source = null
        danmaku = emptyList()
        subtitles = emptyList()
        subtitlesFailed = false
        noSubtitles = false
        showSubtitle(null)
        chapters = emptyList()
        qualityStep = 0
        retries = 0
        resumeAtMs = startMs
        core.clear()
        fetchSource(fresh = true)
        scope.launch(partJob) {
            attempt { repo.danmaku(cid, d.item.aid, durationSecOf(d, cid)) }.onSuccess { danmaku = it }
        }
        loadSubtitles()
        // 互动视频的一段只是剧情里的一小节，没有章节
        if (stein == null) scope.launch(partJob) { attempt { playerInfo(d, cid) }.onSuccess { chapters = it.chapters } }
    }

    // ==================== 字幕和章节 ====================

    fun loadSubtitles() {
        val d = detail ?: return
        scope.launch(partJob) {
            attempt { repo.subtitles(bvid, d.item.aid, cid) }
                .onSuccess { official ->
                    val song = lyricSong
                    noSubtitles = official.isEmpty() && song != null
                    subtitlesFailed = false
                    val found = if (official.isEmpty() && song != null) ExtraSubtitles.load(app, song) else official
                    subtitles = found
                    val player = settings().player
                    if (player.subtitles) showSubtitle(pickSubtitle(found, player.subtitleLanguage))
                }
                .onFailure { subtitlesFailed = true }
        }
    }

    /** 这一段在歌词那边是哪首「歌」，字幕和歌词共用一份数据；互动视频的一段对不上号，是 null。 */
    val lyricSong: Song? get() = detail?.takeIf { stein == null && cid != 0L && !it.interactive }?.let { BiliMusic.of(it, pageIndex) }

    /** 显示这一份字幕，null 是不显示；选了什么由页面记住。 */
    fun showSubtitle(track: BiliSubtitle?, onFailure: () -> Unit = {}) {
        subtitleJob?.cancel()
        subtitle = track
        cues = emptyList()
        if (track == null) return
        subtitleJob = scope.launch(partJob) {
            attempt { repo.subtitleCues(track) }.onSuccess { cues = it }.onFailure {
                subtitle = null
                onFailure()
            }
        }
    }

    /** 此刻该显示的字幕，没有就是空的。 */
    val subtitleText: String get() = if (cues.isEmpty()) "" else subtitleAt(cues, core.positionMs / 1000.0)

    /** 取播放地址并从 [resumeAtMs]（或当前进度）接着放。[fresh] 时先清掉旧地址。 */
    private fun fetchSource(fresh: Boolean, quality: Int? = null, onFailure: ((Throwable) -> Unit)? = null) {
        val target = cid
        sourceJob?.cancel()
        if (source != null) resumeAtMs = core.currentPosition()
        if (fresh) source = null
        playError = null
        sourceJob = scope.launch {
            val wanted = quality ?: qualityFor(pickedQuality ?: settings().player.defaultQuality, qualityStep)
            attempt { repo.play(bvid, target, wanted) }
                .onSuccess {
                    // 暂停着换画质，换完还是暂停
                    val paused = source != null && core.paused
                    if (source != null) resumeAtMs = core.currentPosition()
                    source = it
                    core.load(it, resumeAtMs, play = !paused)
                }
                .onFailure {
                    if (onFailure != null) onFailure(it)
                    else playError = tr("无法获取播放地址：{reason}", "reason" to (it.message ?: ""))
                }
        }
    }

    fun retrySource() = fetchSource(fresh = true)

    fun selectQuality(quality: Int, onFailure: (Throwable) -> Unit) {
        fetchSource(fresh = false, quality = quality) { onFailure(it) }
        pickedQuality = quality
        qualityStep = 0
    }

    fun restartFromBeginning() {
        resumedFromMs = 0
        core.seekTo(0)
    }

    // ==================== 播完之后 ====================

    /** 当前视频在合集里的位置，不在合集里时为 -1。 */
    val episodeIndex: Int get() = detail?.season?.episodes?.indexOfFirst { it.bvid == bvid } ?: -1

    private fun onEnded() {
        saveProgress()
        report()
        if (leaving) return
        stein?.let { it.onEnded(core.positionMs); return }
        if (!settings().player.autoPlayNext) return
        val nextPage = pages.getOrNull(pageIndex + 1)
        if (nextPage != null) {
            selectPage(pageIndex + 1)
            return
        }
        // 只接着放合集的下一集，不自动跳到相关推荐
        detail?.season?.episodes?.takeIf { episodeIndex >= 0 }?.getOrNull(episodeIndex + 1)?.let { advance(it.bvid) }
    }

    // ==================== 观看进度 ====================

    private fun saveProgress() {
        val d = detail ?: return
        val position = core.positionMs
        if (stein != null || !settings().player.rememberProgress || position <= 3000 || d.item.durationSec <= 0) return
        history.upsert(
            WatchEntry(
                bvid = d.item.bvid,
                aid = d.item.aid,
                cid = cid,
                title = d.item.title,
                cover = d.item.cover,
                upName = d.item.upName,
                durationSec = durationSecOf(d, cid),
                positionMs = position
            )
        )
    }

    private fun report() {
        val d = detail ?: return
        val seconds = core.positionMs / 1000
        val part = cid
        if (stein != null || part == 0L || seconds <= 0 || !settings().player.syncHistory || !BiliSession.isLogin()) return
        // 页面关掉后这最后一次也要发出去，所以不用会话自己的作用域；失败不打扰用户
        VideoNow.background.launch { runCatching { repo.reportProgress(d.item.aid, part, seconds) } }
    }

    internal fun close() {
        onClosing()
        if (core.positionMs > 0 && !core.ended) {
            saveProgress()
            if (!core.paused) report()
        }
        scope.cancel()
        core.release()
    }
}

/** 正在看的视频，全软件只有一个。 */
object VideoNow {
    internal val background = CoroutineScope(SupervisorJob() + Dispatchers.IO)

    var session by mutableStateOf<VideoSession?>(null)
        private set
    /** 正在看的直播；和 [session] 只会有一个。 */
    var live by mutableStateOf<LiveSession?>(null)
        private set
    /** 正在用的播放器，视频或直播。 */
    val core: VideoCore? get() = session?.core ?: live?.core
    /** 视频页正显示着；此时底部不用再放小播放器。 */
    var pageVisible by mutableStateOf(false)
        private set
    /** 视频页之外要求打开的视频（点底部小播放器、播放器里的「看视频」、MV 搜索结果）；视频页打开后清掉。 */
    var openRequest by mutableStateOf<VideoRequest?>(null)
    /** 要求打开的直播间，用法同上。 */
    var liveRequest by mutableStateOf<Long?>(null)

    /** 视频开始出声时调用，用来暂停音乐。 */
    var onVideoPlaying: () -> Unit = {}

    private var context: Context? = null
    private var repo: VideoRepository? = null
    /** 视频页还开着时已经换成放音乐了：离开页面就不再把视频留在底部。 */
    private var musicTookOver = false

    /** 底部要不要显示视频的小播放器。 */
    val mini: VideoSession? get() = session?.takeIf { !pageVisible && it.detail != null }
    val miniLive: LiveSession? get() = live?.takeIf { !pageVisible && it.room != null }

    /** 打开视频；已经在放同一个时接着用，不重新加载。 */
    fun open(context: Context, bvid: String, start: VideoStart, repo: VideoRepository): VideoSession {
        session?.let { if (it.bvid == bvid && it.error == null) return it }
        return reopen(context, bvid, start, repo)
    }

    /** 重新打开，从 [start] 开始；已经在放同一个也不接着用，搁久了的地址可能已经过期。 */
    fun reopen(context: Context, bvid: String, start: VideoStart, repo: VideoRepository): VideoSession {
        this.context = context.applicationContext
        this.repo = repo
        return replace(bvid, start)!!
    }

    private fun replace(bvid: String, start: VideoStart): VideoSession? {
        val app = context ?: return null
        val source = repo ?: return null
        session?.close()
        live?.close()
        live = null
        val store = VideoSettingsStore(app)
        return VideoSession(
            context = app, bvid = bvid, start = start, repo = source,
            history = VideoHistoryStore(app),
            settings = store::load,
            // 在播放器的回调里直接释放它自己会出问题，挪到下一轮
            advance = { next -> CoroutineScope(Dispatchers.Main).launch { replace(next, VideoStart()) } },
            onPlaying = { musicTookOver = false; onVideoPlaying() }
        ).also { session = it }
    }

    /** 打开直播间；已经在看同一个时接着用。 */
    fun openLive(context: Context, roomId: Long, repo: VideoRepository): LiveSession {
        live?.let { if (it.roomId == roomId || it.room?.roomId == roomId) return it }
        close()
        val app = context.applicationContext
        return LiveSession(
            app, roomId, repo, VideoSettingsStore(app)::load,
            onPlaying = { musicTookOver = false; onVideoPlaying() }
        ).also { live = it }
    }

    /** 播放和暂停；直播再播时要回到最新的画面，不能只让播放器接着放。 */
    fun togglePlay() {
        live?.let { it.togglePlay(); return }
        session?.core?.togglePlay()
    }

    fun enterPage() { pageVisible = true }

    /**
     * 离开视频页或直播页：还能播的留给底部小播放器，没打开成功或已经播完的直接关掉。
     * [showing] 是这一页放的那个；从直播点进视频时，这一页还没收尾，下一个就已经打开了，不能把它关掉。
     */
    fun leavePage(showing: Any) {
        pageVisible = false
        if (showing !== (session ?: live)) return
        live?.let { if (musicTookOver || !it.watchable) close() }
        val current = session ?: return
        if (musicTookOver || current.detail == null || current.core.ended || current.source == null && current.playError != null) close()
    }

    /** 音乐开始播放：视频让位。 */
    fun onMusicPlaying() {
        val current = core ?: return
        if (pageVisible) {
            musicTookOver = true
            current.pause()
        } else close()
    }

    fun close() {
        session?.close()
        session = null
        live?.close()
        live = null
        musicTookOver = false
    }
}
