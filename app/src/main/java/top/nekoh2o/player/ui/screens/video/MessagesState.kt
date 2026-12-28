package top.nekoh2o.player.ui.screens.video

import android.net.Uri
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.ChatMessage
import top.nekoh2o.player.data.bilibili.MESSAGE_MAX_BYTES
import top.nekoh2o.player.data.bilibili.MESSAGE_RECALL_SECONDS
import top.nekoh2o.player.data.bilibili.MessageSession
import top.nekoh2o.player.data.bilibili.OutgoingMessage
import top.nekoh2o.player.data.bilibili.mergeMessages
import top.nekoh2o.player.data.bilibili.pictureKind
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 开着页面时多久看一次新消息。私信没有推送接口，太勤会被限制。 */
internal const val SESSIONS_POLL_MS = 30_000L
internal const val CHAT_POLL_MS = 8_000L

/** 私信会话列表。 */
@Stable
class MessageListState(private val repo: VideoRepository, private val scope: CoroutineScope) {
    var sessions by mutableStateOf<List<MessageSession>>(emptyList())
        private set
    var loading by mutableStateOf(false)
        private set
    var loaded by mutableStateOf(false)
        private set
    var hasMore by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    private var job: Job? = null

    fun refresh() {
        if (loading) return
        load(before = 0)
    }

    fun loadMore() {
        if (loading || !hasMore || error != null) return
        load(before = sessions.filter { !it.pinned }.minOfOrNull { it.time } ?: return)
    }

    fun retry() { error = null; if (sessions.isEmpty()) refresh() else loadMore() }

    private fun load(before: Long) {
        loading = true
        job = scope.launch {
            attempt { repo.messageSessions(before) }
                .onSuccess { page ->
                    val merged = arrange(page.items, sessions)
                    // 刷新第一页时，后面已经翻出来的不动
                    if (before > 0 || !loaded) hasMore = page.hasMore && (before == 0L || merged.size > sessions.size)
                    sessions = merged
                    loaded = true
                    error = null
                }
                // 列表已经有了，后台刷新失败就不打扰
                .onFailure { if (sessions.isEmpty() || before > 0) error = biliError(it) }
            loading = false
        }
    }

    /** 点开以后本机先当成看过了。 */
    fun opened(session: MessageSession) = replace(session.copy(unread = 0))

    fun pin(session: MessageSession, onError: (Throwable) -> Unit) = toggle(session, session.copy(pinned = !session.pinned), onError) {
        repo.pinMessageSession(session, !session.pinned)
    }

    fun mute(session: MessageSession, onError: (Throwable) -> Unit) = toggle(session, session.copy(muted = !session.muted), onError) {
        repo.muteMessageSession(session, !session.muted)
    }

    private fun toggle(old: MessageSession, new: MessageSession, onError: (Throwable) -> Unit, action: suspend () -> Unit) {
        replace(new)
        scope.launch { attempt { action() }.onFailure { replace(old); onError(it) } }
    }

    private fun replace(session: MessageSession) {
        if (sessions.any { it.id == session.id }) sessions = arrange(listOf(session), sessions)
    }

    companion object {
        private val MessageSession.id get() = type to peer

        /** 新的盖过旧的；置顶在前，其余按时间。 */
        internal fun arrange(fresh: List<MessageSession>, old: List<MessageSession>): List<MessageSession> =
            (fresh + old).distinctBy { it.id }.sortedWith(compareByDescending<MessageSession> { it.pinned }.thenByDescending { it.time })
    }
}

/** 和一个人的聊天。离开页面就没了，不留在本机。 */
@Stable
class ChatState(
    initial: MessageSession,
    private val repo: VideoRepository,
    private val scope: CoroutineScope,
    private val readPicture: suspend (Uri) -> ByteArray,
    private val now: () -> Long = { System.currentTimeMillis() / 1000 }
) {
    var session by mutableStateOf(initial)
        private set
    var messages by mutableStateOf<List<ChatMessage>>(emptyList())
        private set
    var emotes by mutableStateOf<Map<String, String>>(emptyMap())
        private set
    var loading by mutableStateOf(false)
        private set
    var loaded by mutableStateOf(false)
        private set
    var hasMore by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    var draft by mutableStateOf("")
    var sending by mutableStateOf(false)
        private set
    private var minSeq = 0L
    private var readSeq = 0L

    fun open() {
        if (loading) return
        loading = true
        error = null
        scope.launch {
            attempt {
                if (session.name.isEmpty()) session = repo.messageSession(session.peer)
                val page = repo.messages(session)
                messages = mergeMessages(messages, page.items)
                emotes = emotes + page.emotes
                minSeq = page.minSeq
                hasMore = page.hasMore
                loaded = true
            }.onFailure { error = biliError(it) }
            loading = false
            if (loaded) markRead()
        }
    }

    fun loadOlder() {
        if (loading || !hasMore || minSeq <= 0) return
        loading = true
        scope.launch {
            attempt { repo.messages(session, before = minSeq) }
                .onSuccess { page ->
                    messages = mergeMessages(messages, page.items)
                    emotes = emotes + page.emotes
                    // 序号没往前走就当到头了，免得空转
                    hasMore = page.hasMore && page.minSeq in 1 until minSeq
                    if (page.minSeq > 0) minSeq = page.minSeq
                    error = null
                }
                .onFailure { error = biliError(it) }
            loading = false
        }
    }

    /** 看有没有新消息；失败不打扰，下次再看。 */
    suspend fun poll() {
        if (!loaded || loading) return
        attempt { repo.messages(session, after = messages.maxOfOrNull { it.seq } ?: 0) }.onSuccess { page ->
            if (page.items.isEmpty()) return@onSuccess
            messages = mergeMessages(messages, page.items)
            emotes = emotes + page.emotes
            markRead()
        }
    }

    private fun markRead() {
        val newest = messages.maxOfOrNull { it.seq } ?: return
        if (newest <= readSeq) return
        readSeq = newest
        scope.launch { attempt { repo.markMessagesRead(session, newest) } }
    }

    fun sendText(onError: (Throwable) -> Unit) {
        val text = draft.trim()
        if (text.isEmpty()) return
        if (text.toByteArray().size > MESSAGE_MAX_BYTES) {
            onError(PictureProblem(tr("消息太长了，删掉一些再发")))
            return
        }
        send({ OutgoingMessage.Text(text) }, onError) { if (draft.trim() == text) draft = "" }
    }

    fun sendPicture(uri: Uri, onError: (Throwable) -> Unit) = send({
        val bytes = readPicture(uri)
        OutgoingMessage.Picture(repo.uploadPicture(bytes, "im"), pictureKind(bytes)?.extension?.replace("jpg", "jpeg") ?: "jpeg")
    }, onError) {}

    private fun send(build: suspend () -> OutgoingMessage, onError: (Throwable) -> Unit, onSent: () -> Unit) {
        if (sending) return
        sending = true
        scope.launch {
            attempt { repo.sendMessage(session.peer, build()) }
                .onSuccess {
                    onSent()
                    // 发出去的消息由服务器排序号，取一次就有了；没取到时下一轮也会来
                    poll()
                }
                .onFailure(onError)
            sending = false
        }
    }

    fun canRecall(message: ChatMessage, me: Long): Boolean =
        message.sender == me && !message.recalled && message.key.isNotEmpty() && now() - message.time < MESSAGE_RECALL_SECONDS

    fun recall(message: ChatMessage, onError: (Throwable) -> Unit) {
        scope.launch {
            attempt { repo.sendMessage(session.peer, OutgoingMessage.Recall(message.key)) }
                .onSuccess { messages = messages.map { if (it.key == message.key) it.copy(recalled = true) else it } }
                .onFailure(onError)
        }
    }
}

/** 每隔 [every] 毫秒做一次；在 LaunchedEffect 里用，页面收起就停。 */
internal suspend fun pollEvery(every: Long, action: suspend () -> Unit) {
    while (true) {
        delay(every)
        action()
    }
}
