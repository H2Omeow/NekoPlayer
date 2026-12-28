package top.nekoh2o.player.ui.screens.video

import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.CommentItem
import top.nekoh2o.player.data.bilibili.CommentPage
import top.nekoh2o.player.data.bilibili.CommentSort
import top.nekoh2o.player.data.bilibili.ReportReason
import top.nekoh2o.player.data.bilibili.UploadedPicture
import top.nekoh2o.player.data.bilibili.locateReply
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 可以翻页的评论列表，主评论和楼中楼共用：去重、翻页、点赞改数。 */
@Stable
class CommentList(private val scope: CoroutineScope, private val fetch: suspend (next: Int) -> CommentPage) {
    var items by mutableStateOf<List<CommentItem>>(emptyList())
    var total by mutableIntStateOf(0)
    var loading by mutableStateOf(false)
        private set
    var loaded by mutableStateOf(false)
        private set
    var hasMore by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    private var next = 0
    private var job: Job? = null

    /** 从中间某条开始看时，前面还有没显示的。 */
    var hasEarlier by mutableStateOf(false)
        private set
    var loadingEarlier by mutableStateOf(false)
        private set
    var earlierFailed by mutableStateOf(false)
        private set
    /** 已经取回来、但在起点前面的几条。 */
    private var held: List<CommentItem> = emptyList()
    private var firstPage = 1

    /** 从 [target] 那条开始显示，[count] 是大概有多少条回复；找不到就从头开始，并告诉 [onMissing]。 */
    fun refreshFrom(target: CommentItem, count: Int, onMissing: () -> Unit) {
        job?.cancel()
        reset()
        loading = true
        job = scope.launch {
            attempt { locateReply(target, count, fetch) }
                .onSuccess { found ->
                    loading = false
                    if (found == null) {
                        onMissing()
                        refresh(first = 1)
                        return@onSuccess
                    }
                    held = found.content.items.take(found.index)
                    firstPage = found.page
                    hasEarlier = held.isNotEmpty() || firstPage > 1
                    items = found.content.items.drop(found.index)
                    total = found.content.total
                    hasMore = found.content.hasMore
                    next = found.content.next
                    loaded = true
                }
                .onFailure {
                    // 网络不通：点重试时从头开始
                    loading = false
                    hasMore = true
                    next = 1
                    error = it.message?.ifBlank { null } ?: tr("加载失败")
                }
        }
    }

    /** 查看前面的回复：先放出手上有的，再往前取一页。 */
    fun loadEarlier() {
        if (loadingEarlier || !hasEarlier) return
        if (held.isNotEmpty()) {
            items = (held + items).distinctBy { it.rpid }
            held = emptyList()
            hasEarlier = firstPage > 1
            return
        }
        loadingEarlier = true
        earlierFailed = false
        scope.launch {
            attempt { fetch(firstPage - 1) }
                .onSuccess { page ->
                    items = (page.items + items).distinctBy { it.rpid }
                    firstPage--
                    hasEarlier = firstPage > 1
                }
                .onFailure { earlierFailed = true }
            loadingEarlier = false
        }
    }

    private fun reset() {
        loading = false
        loaded = false
        error = null
        items = emptyList()
        held = emptyList()
        hasEarlier = false
        earlierFailed = false
        firstPage = 1
    }

    fun refresh(first: Int) {
        job?.cancel()
        reset()
        hasMore = true
        next = first
        loadMore()
    }

    fun loadMore() {
        if (loading || !hasMore) return
        loading = true
        error = null
        job = scope.launch {
            attempt { fetch(next) }
                .onSuccess { page ->
                    val merged = (items + page.items).distinctBy { it.rpid }
                    // 翻页没带回新评论就当到底了，免得空转
                    hasMore = page.hasMore && merged.size > items.size
                    items = merged
                    total = page.total
                    next = page.next
                    loaded = true
                }
                .onFailure {
                    error = it.message?.ifBlank { null } ?: tr("加载失败")
                }
            loading = false
        }
    }

    fun update(rpid: Long, change: (CommentItem) -> CommentItem) {
        items = items.map { item ->
            when {
                item.rpid == rpid -> change(item)
                item.replies.any { it.rpid == rpid } ->
                    item.copy(replies = item.replies.map { if (it.rpid == rpid) change(it) else it })
                else -> item
            }
        }
    }
}

/** 一个视频的评论区。 */
@Stable
class CommentsState(private val repo: VideoRepository, private val scope: CoroutineScope) {
    private var aid = 0L
    var sort by mutableStateOf(CommentSort.HOT)
        private set
    val main = CommentList(scope) { next -> repo.comments(aid, sort, next) }

    /** 正在看哪条评论的全部回复。 */
    var thread by mutableStateOf<CommentItem?>(null)
        private set
    var replies by mutableStateOf<CommentList?>(null)
        private set

    private val liking = mutableSetOf<Long>()

    /** 已经开着的不重新加载。 */
    fun open(aid: Long) {
        if (aid == this.aid) return
        this.aid = aid
        main.refresh(first = 0)
    }

    fun changeSort(value: CommentSort) {
        if (value == sort) return
        sort = value
        main.refresh(first = 0)
    }

    /** 点进来的那条回复，先高亮一下。 */
    var focused by mutableStateOf<Long?>(null)
    /** 没找到点的那条时的说明。 */
    var threadNote by mutableStateOf<String?>(null)
        private set

    /** 打开一楼的全部回复；给了 [from] 就从那一条开始显示。 */
    fun openThread(comment: CommentItem, from: CommentItem? = null) {
        thread = comment
        focused = from?.rpid
        threadNote = null
        replies = CommentList(scope) { page -> repo.commentReplies(aid, comment.rpid, page) }.also { list ->
            if (from == null) list.refresh(first = 1)
            else list.refreshFrom(from, comment.replyCount) {
                focused = null
                threadNote = tr("没找到这条回复，可能已经被删了，从头开始显示")
            }
        }
    }

    fun closeThread() {
        thread = null
        replies = null
    }

    suspend fun report(comment: CommentItem, reason: ReportReason, detail: String) = repo.reportComment(aid, comment.rpid, reason, detail)

    private fun update(rpid: Long, change: (CommentItem) -> CommentItem) {
        main.update(rpid, change)
        replies?.update(rpid, change)
        thread?.let { if (it.rpid == rpid) thread = change(it) }
    }

    /** 先改界面再请求，失败时改回去并把原因交给 [onError]。 */
    fun toggleLike(comment: CommentItem, onError: (Throwable) -> Unit) {
        if (!liking.add(comment.rpid)) return
        val liked = !comment.liked
        fun set(value: Boolean) = update(comment.rpid) {
            if (it.liked == value) it
            else it.copy(liked = value, like = (it.like + if (value) 1 else -1).coerceAtLeast(0))
        }
        set(liked)
        scope.launch {
            attempt { repo.likeComment(aid, comment.rpid, liked) }.onFailure { set(!liked); onError(it) }
            liking.remove(comment.rpid)
        }
    }

    /**
     * 发评论。[target] 是被回复的那条，[root] 是它所在楼的楼主；都为空时是新的主评论。
     * 回复楼中楼里的人时带上「回复 @名字 :」，和官方一致。
     */
    suspend fun send(
        text: String, root: CommentItem?, target: CommentItem?, pictures: List<UploadedPicture> = emptyList()
    ): CommentItem? {
        val nested = root != null && target != null && target.rpid != root.rpid
        val message = if (nested) "回复 @${target!!.uname} :$text" else text
        val sent = repo.postComment(aid, message, root = root?.rpid ?: 0, parent = target?.rpid ?: 0, pictures = pictures) ?: return null
        if (root == null) {
            // 置顶仍然排在最前
            val pinned = main.items.takeWhile { it.pinned }
            main.items = pinned + sent + main.items.drop(pinned.size)
            main.total += 1
        } else {
            replies?.let { it.items = it.items + sent; it.total += 1 }
            update(root.rpid) { it.copy(replyCount = it.replyCount + 1, replies = it.replies + sent) }
        }
        return sent
    }
}
