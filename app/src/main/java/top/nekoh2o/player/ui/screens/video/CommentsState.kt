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

    fun refresh(first: Int) {
        job?.cancel()
        loading = false
        loaded = false
        items = emptyList()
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

    fun open(aid: Long) {
        this.aid = aid
        main.refresh(first = 0)
    }

    fun changeSort(value: CommentSort) {
        if (value == sort) return
        sort = value
        main.refresh(first = 0)
    }

    fun openThread(comment: CommentItem) {
        thread = comment
        replies = CommentList(scope) { page -> repo.commentReplies(aid, comment.rpid, page) }.also { it.refresh(first = 1) }
    }

    fun closeThread() {
        thread = null
        replies = null
    }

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
    suspend fun send(text: String, root: CommentItem?, target: CommentItem?): CommentItem? {
        val nested = root != null && target != null && target.rpid != root.rpid
        val message = if (nested) "回复 @${target!!.uname} :$text" else text
        val sent = repo.postComment(aid, message, root = root?.rpid ?: 0, parent = target?.rpid ?: 0) ?: return null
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
