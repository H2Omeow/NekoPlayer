package top.nekoh2o.player.ui.screens.video.live

import android.content.Context
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.BiliSession
import top.nekoh2o.player.data.bilibili.LIVE_DANMAKU_LENGTH
import top.nekoh2o.player.data.bilibili.LIVE_QUALITY_BEST
import top.nekoh2o.player.data.bilibili.LiveChat
import top.nekoh2o.player.data.bilibili.LiveEvent
import top.nekoh2o.player.data.bilibili.LivePlay
import top.nekoh2o.player.data.bilibili.LiveRankUser
import top.nekoh2o.player.data.bilibili.LiveRoom
import top.nekoh2o.player.data.bilibili.LiveRound
import top.nekoh2o.player.data.bilibili.LiveStatus
import top.nekoh2o.player.data.bilibili.PlaySource
import top.nekoh2o.player.data.bilibili.VideoItem
import top.nekoh2o.player.data.bilibili.likeLiveRoom
import top.nekoh2o.player.data.bilibili.liveChatServer
import top.nekoh2o.player.data.bilibili.liveDanmakuLength
import top.nekoh2o.player.data.bilibili.liveGuards
import top.nekoh2o.player.data.bilibili.liveOnlineRank
import top.nekoh2o.player.data.bilibili.livePlay
import top.nekoh2o.player.data.bilibili.liveReportReasons
import top.nekoh2o.player.data.bilibili.liveRoom
import top.nekoh2o.player.data.bilibili.liveRound
import top.nekoh2o.player.data.bilibili.reportLiveRoom
import top.nekoh2o.player.data.bilibili.sendLiveDanmaku
import top.nekoh2o.player.data.bilibili.upVideos
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.store.VideoSettings
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.screens.video.Paged
import top.nekoh2o.player.ui.screens.video.VideoCore
import top.nekoh2o.player.ui.screens.video.biliError

/** 比现场慢了 [aheadMs] 时该怎么追：[speed] 是接下来的播放速度，null 是慢得太多，重新取流更快。 */
internal fun catchUpSpeed(aheadMs: Long, speed: Float): Float? = when {
    aheadMs > 30_000 -> null
    aheadMs > 8_000 -> 1.1f
    // 追到只差一点再慢下来，免得在界线上来回变速
    aheadMs > 3_000 && speed > 1f -> speed
    else -> 1f
}

/** 断线后第 [attempt] 次（从 0 起）重连前等多久。 */
internal fun reconnectDelay(attempt: Int): Long = longArrayOf(0, 1_000, 2_000, 4_000, 8_000, 15_000).let { it[attempt.coerceIn(0, it.lastIndex)] }

/** 自己重连这么多次还不行就停下，请用户决定。 */
private const val MAX_RECONNECTS = 8

/** 一直等不到数据，当成断了。 */
private const val STALL_MS = 12_000L

/**
 * 一个正在看的直播间：播放器、房间信息和弹幕。和点播的会话一样不跟页面走，
 * 由 VideoNow 创建和关闭。
 */
@Stable
class LiveSession internal constructor(
    private val context: Context,
    /** 打开时给的房间号，可能是短号；真正的在 [room] 里。 */
    val roomId: Long,
    private val repo: VideoRepository,
    private val settings: () -> VideoSettings,
    onPlaying: () -> Unit
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val api = repo.api
    val core = VideoCore(context, scope, 1f)

    var room by mutableStateOf<LiveRoom?>(null)
        private set
    var loading by mutableStateOf(true)
        private set
    /** 房间信息没取到的原因。 */
    var error by mutableStateOf<String?>(null)
        private set
    var status by mutableStateOf(LiveStatus.LIVE)
        private set
    var play by mutableStateOf<LivePlay?>(null)
        private set
    /** 正在用第几条线路。 */
    var line by mutableStateOf(0)
        private set
    /** 自己重连不上时的原因，点一下再试。 */
    var playError by mutableStateOf<String?>(null)
        private set
    var reconnecting by mutableStateOf(false)
        private set
    /** 正在放的轮播。 */
    var round by mutableStateOf<LiveRound?>(null)
        private set
    var roundSource by mutableStateOf<PlaySource?>(null)
        private set

    var watched by mutableStateOf("")
        private set
    var online by mutableLongStateOf(0)
        private set
    var likes by mutableLongStateOf(0)
        private set
    /** 超管给主播的提醒。 */
    var notice by mutableStateOf("")
        private set
    val chat = LiveChatLog()
    val danmaku = LiveDanmakuQueue()
    var chatConnected by mutableStateOf(false)
        private set

    var danmakuLength by mutableStateOf(LIVE_DANMAKU_LENGTH)
        private set
    var following by mutableStateOf<Boolean?>(null)
        private set
    private var pendingLikes = 0
    private var likeJob: Job? = null

    val videos = Paged<VideoItem>(scope, { it.bvid }) { page ->
        repo.upVideos(room?.uid ?: 0, page, top.nekoh2o.player.data.bilibili.SpaceOrder.NEW, "").let { it.items to it.hasMore }
    }
    val rank = Paged<LiveRankUser>(scope, { it.uid.takeIf { uid -> uid != 0L } ?: "r${it.rank}" }) { api.liveOnlineRank(room!!) to false }
    val guards = Paged<LiveRankUser>(scope, { it.uid.takeIf { uid -> uid != 0L } ?: "r${it.rank}" }) { page -> api.liveGuards(room!!, page) }

    private var quality = LIVE_QUALITY_BEST
    private var attempts = 0
    private var streamJob: Job? = null
    private var stopJob: Job? = null
    private var roundQuality = settings().player.defaultQuality
    private var feed: LiveChat? = null

    /** 离开页面后还有没有东西可以接着放。 */
    val watchable: Boolean get() = room != null && playError == null && status != LiveStatus.OFFLINE

    val portrait: Boolean get() = core.aspect?.let { it < 1f } ?: play?.portrait ?: false

    init {
        core.onPlaying = onPlaying
        core.onError = { reconnect() }
        core.onEnded = { if (status == LiveStatus.ROUND) startRound() else reconnect() }
        core.onPaused = {
            // 停着还一直下载没有意义，反正再播时要从最新的画面开始
            stopJob?.cancel()
            if (status == LiveStatus.LIVE) stopJob = scope.launch { delay(3_000); if (core.paused) core.halt() }
        }
        load()
        scope.launch { watchLatency() }
    }

    fun load() {
        loading = true
        error = null
        // 画面不用等房间信息，两边各自加载
        openStream(fresh = true)
        scope.launch {
            attempt { api.liveRoom(roomId) }
                .onSuccess { info ->
                    room = info
                    loading = false
                    watched = info.watched
                    online = info.online
                    likes = info.likes
                    chat.pin(info.superChats)
                    if (info.status != LiveStatus.LIVE) videos.start()
                    startChat(info.roomId)
                    refreshAccount()
                }
                .onFailure {
                    error = biliError(it)
                    loading = false
                }
        }
    }

    /** 登录状态变了：关注没关注、能发多长都要重新问，弹幕也用新的身份连。 */
    fun refreshAccount(reconnect: Boolean = false) {
        val info = room ?: return
        if (reconnect) { feed?.stop(); feed = null; startChat(info.roomId) }
        if (!BiliSession.isLogin()) { following = false; danmakuLength = LIVE_DANMAKU_LENGTH; return }
        scope.launch { attempt { repo.isFollowing(info.uid) }.onSuccess { following = it } }
        scope.launch { attempt { api.liveDanmakuLength(info.roomId) }.onSuccess { danmakuLength = it } }
    }

    // ==================== 画面 ====================

    /** 取地址并开始放。[fresh] 是用户要的，重新计重连次数。 */
    private fun openStream(fresh: Boolean, onResult: (Throwable?) -> Unit = {}) {
        if (fresh) attempts = 0
        playError = null
        stopJob?.cancel()
        streamJob?.cancel()
        streamJob = scope.launch {
            attempt { api.livePlay(room?.roomId ?: roomId, quality) }
                .onSuccess { state ->
                    when {
                        state.locked -> { offline(); playError = tr("这个直播间被封禁了") }
                        state.encrypted -> { offline(); playError = tr("这个直播间要输密码，请到 B 站看") }
                        state.play != null -> {
                            status = LiveStatus.LIVE
                            round = null
                            roundSource = null
                            play = state.play
                            if (line >= state.play.lines.size) line = 0
                            core.loadLive(context, state.play.lines[line].url)
                        }
                        state.status == LiveStatus.ROUND -> { status = LiveStatus.ROUND; startRound() }
                        else -> offline()
                    }
                    reconnecting = false
                    onResult(null)
                }
                .onFailure {
                    if (fresh) { playError = biliError(it); reconnecting = false; onResult(it) } else reconnect()
                }
        }
    }

    private fun offline() {
        status = LiveStatus.OFFLINE
        play = null
        round = null
        roundSource = null
        core.clear()
        if (room != null) videos.start()
    }

    /** 断了：等一会儿换条线路再连，几次都不行就停下来告诉用户。 */
    private fun reconnect() {
        if (status == LiveStatus.OFFLINE || !core.exo.playWhenReady) return
        if (attempts >= MAX_RECONNECTS) {
            reconnecting = false
            playError = tr("直播断开了，没能重新连上")
            return
        }
        val wait = reconnectDelay(attempts++)
        reconnecting = true
        streamJob?.cancel()
        streamJob = scope.launch {
            delay(wait)
            play?.let { if (it.lines.size > 1) line = (line + 1) % it.lines.size }
            if (status == LiveStatus.ROUND) startRound() else openStream(fresh = false)
        }
    }

    /** 隔一会儿看看：落后太多就追，等不到数据就重连，放稳了就把重连次数清零。 */
    private suspend fun watchLatency() {
        var stalled = 0L
        var steady = 0L
        while (true) {
            delay(1_000)
            if (status != LiveStatus.LIVE || core.paused || playError != null) { stalled = 0; steady = 0; continue }
            if (core.buffering) { stalled += 1_000; steady = 0 } else { stalled = 0; steady += 1_000 }
            if (steady >= 10_000) attempts = 0
            if (stalled >= STALL_MS && !reconnecting) { stalled = 0; reconnect(); continue }
            if (!core.isPlaying) continue
            when (val speed = catchUpSpeed(core.aheadMs, core.speed)) {
                null -> openStream(fresh = false)
                core.speed -> Unit
                else -> core.changeSpeed(speed)
            }
        }
    }

    fun refresh() {
        if (room == null || error != null) load() else openStream(fresh = true)
    }

    fun togglePlay() {
        if (!core.paused) { core.pause(); return }
        if (status == LiveStatus.ROUND) core.resume() else openStream(fresh = true)
    }

    /** 换清晰度；没登录时 B 站只给到较低的一档，这时 [onLimited] 会被调用。 */
    fun selectQuality(wanted: Int, onLimited: () -> Unit, onFailure: (Throwable) -> Unit) {
        if (status == LiveStatus.ROUND) {
            roundQuality = wanted
            startRound()
            return
        }
        quality = wanted
        openStream(fresh = true) { failure ->
            if (failure != null) onFailure(failure)
            else if ((play?.quality ?: wanted) < wanted) onLimited()
        }
    }

    fun selectLine(index: Int) {
        if (index == line) return
        line = index
        openStream(fresh = true)
    }

    private fun startRound() {
        streamJob?.cancel()
        streamJob = scope.launch {
            attempt {
                val next = api.liveRound(room?.roomId ?: roomId) ?: return@attempt null
                next to repo.play(next.bvid, next.cid, roundQuality)
            }.onSuccess { found ->
                reconnecting = false
                if (found == null) { offline(); return@onSuccess }
                play = null
                round = found.first
                roundSource = found.second
                core.load(found.second, found.first.positionMs)
            }.onFailure { playError = biliError(it); reconnecting = false }
        }
    }

    // ==================== 弹幕 ====================

    private fun startChat(id: Long) {
        if (feed != null) return
        feed = LiveChat(
            scope, id,
            server = { api.liveChatServer(id) },
            connect = api::openSocket,
            onConnected = { chatConnected = it },
            onEvents = ::receive
        ).also { it.start() }
    }

    internal fun receive(events: List<LiveEvent>) {
        val danmakuSettings = settings().danmaku
        for (event in events) when (event) {
            is LiveEvent.Danmaku -> danmaku.offer(event, danmakuSettings)
            is LiveEvent.Watched -> watched = event.text
            is LiveEvent.Online -> online = event.count
            is LiveEvent.Likes -> likes = maxOf(likes, event.count)
            is LiveEvent.RoomChanged -> room = room?.copy(
                title = event.title.ifEmpty { room!!.title },
                parentArea = event.parentArea.ifEmpty { room!!.parentArea }, area = event.area.ifEmpty { room!!.area }
            )
            is LiveEvent.Started -> if (status != LiveStatus.LIVE) {
                room = room?.copy(startedAt = System.currentTimeMillis() / 1000)
                openStream(fresh = true)
            }
            is LiveEvent.Stopped -> { offline(); if (event.round) { status = LiveStatus.ROUND; startRound() } }
            is LiveEvent.Notice -> { notice = event.text; if (event.cut) offline() }
            else -> Unit
        }
        chat.add(events, danmakuSettings.blockWords)
    }

    suspend fun reportReasons(): List<String> = api.liveReportReasons(room?.roomId ?: roomId)
    suspend fun report(reason: String, detail: String): String = api.reportLiveRoom(room?.roomId ?: roomId, reason, detail)

    suspend fun send(text: String) = api.sendLiveDanmaku(room?.roomId ?: roomId, text)

    // ==================== 互动 ====================

    /** 连着点会攒成一次再发。 */
    fun like(onFailure: (Throwable) -> Unit) {
        val info = room ?: return
        pendingLikes++
        likes++
        likeJob?.cancel()
        likeJob = scope.launch {
            delay(1_500)
            val times = pendingLikes
            pendingLikes = 0
            attempt { api.likeLiveRoom(info, times) }.onFailure { likes = (likes - times).coerceAtLeast(0); onFailure(it) }
        }
    }

    fun toggleFollow(onResult: (Boolean, Throwable?) -> Unit) {
        val info = room ?: return
        val next = following != true
        scope.launch {
            attempt { repo.follow(info.uid, next) }
                .onSuccess {
                    following = next
                    room = room?.copy(followers = (info.followers + if (next) 1 else -1).coerceAtLeast(0))
                    onResult(next, null)
                }
                .onFailure { onResult(!next, it) }
        }
    }

    internal fun close() {
        feed?.stop()
        scope.cancel()
        core.release()
    }
}
