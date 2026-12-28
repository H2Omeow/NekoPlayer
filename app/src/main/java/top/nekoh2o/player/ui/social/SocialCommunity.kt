package top.nekoh2o.player.ui.social

import android.content.SharedPreferences
import android.net.Uri
import kotlinx.coroutines.CancellationException
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.local.isLocal
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.social.PostRequest
import top.nekoh2o.player.data.social.ReplyRequest
import top.nekoh2o.player.data.social.SocialException
import top.nekoh2o.player.data.social.SocialFeedItem
import top.nekoh2o.player.data.social.SocialImage
import top.nekoh2o.player.data.social.SocialNotice
import top.nekoh2o.player.data.social.SocialNoticeEvent
import top.nekoh2o.player.data.social.SocialReaction
import top.nekoh2o.player.data.social.SocialReply
import top.nekoh2o.player.data.social.SocialRepository
import top.nekoh2o.player.data.social.SocialSong
import top.nekoh2o.player.data.social.SocialVisibility
import top.nekoh2o.player.data.social.platformLabel
import top.nekoh2o.player.i18n.NekoI18n.tr
import java.util.UUID

/** 正在写的动态。没发成、关掉窗口都留着，下次打开接着写。 */
data class PostDraft(
    val text: String = "",
    val song: Song? = null,
    /** 给谁看，见 [SocialVisibility]。 */
    val audience: String = SocialVisibility.EVERYONE,
    val sending: Boolean = false,
    val error: String? = null
)

/** 正在举报的内容；[target] 的写法见 [SocialRepository.report]。 */
data class ReportState(val target: String, val busy: Boolean = false, val error: String? = null)

/**
 * 没发出去的内容 → 编号。原样再发时用同一个编号，上次其实送到了也不会变成两条；
 * 改过再发就是新的一条。
 */
internal class ClientIds {
    private val waiting = HashMap<String, String>()

    fun of(content: String): String = waiting.getOrPut(content) { UUID.randomUUID().toString() }

    fun sent(content: String) {
        waiting.remove(content)
    }

    fun clear() = waiting.clear()
}

/** 社区的互动：点赞、回复、发文字动态、通知、发现和举报。登录和界面状态都用 [vm] 的。 */
class SocialCommunity internal constructor(
    private val vm: SocialViewModel,
    private val repo: SocialRepository,
    private val prefs: SharedPreferences,
    upload: suspend (Uri) -> SocialImage
) {
    private val now get() = vm.state.value
    private val unsent = ClientIds()

    /** 点赞正在发的动态。 */
    private val liking = HashSet<String>()

    /** 已经知道的最新一条通知。 */
    internal var newestNotice = 0L
        private set

    val postPictures = PictureTray(vm::background, upload, { text -> editPost { it.copy(error = text) } }) { list ->
        vm.edit { it.copy(postPictures = list) }
    }

    internal fun stop() {
        unsent.clear()
        liking.clear()
        postPictures.clear()
        newestNotice = 0
    }

    // ==================== 点赞 ====================
    /** 刚从服务器拿到的数目最准，各处都照它显示；正在点的那条等它自己的回答。 */
    internal fun learn(items: List<SocialFeedItem>) {
        val fresh = items.filter { it.id !in liking }.mapNotNull { item -> item.reaction?.let { item.id to it } }
        if (fresh.isNotEmpty()) vm.edit { it.copy(reactions = it.reactions + fresh) }
    }

    private fun react(id: String, reaction: SocialReaction) = vm.edit { it.copy(reactions = it.reactions + (id to reaction)) }

    /** 马上变，不等服务器；没成再变回去。连着点几下时，发完一次再看要不要补一次。 */
    fun toggleLike(item: SocialFeedItem) {
        val id = item.id
        val before = now.reaction(item) ?: return
        react(id, before.toggled())
        if (!liking.add(id)) return
        vm.background {
            var settled = before
            try {
                while (true) {
                    val wanted = now.reactions[id]?.liked ?: break
                    if (wanted == settled.liked) break
                    settled = repo.like(id, wanted)
                    if (now.reactions[id]?.liked == settled.liked) react(id, settled)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                react(id, settled)
                vm.toast(e.message ?: tr("操作失败"))
            } finally {
                liking.remove(id)
            }
        }
    }

    fun openLikers(itemId: String) = vm.open { SocialPanel.Likers(it, itemId) }

    internal fun load(panel: SocialPanel.Likers) = vm.background {
        attempt { repo.likers(panel.itemId) }
            .onSuccess { users ->
                vm.change(panel) { it.copy(users = users, error = null) }
            }
            .onFailure { error -> vm.change(panel) { it.copy(error = error.message ?: tr("操作失败")) } }
    }

    // ==================== 动态列表 ====================
    /** 翻到底了，接着读更早的。 */
    fun loadMoreFeed() {
        val last = now.feed.lastOrNull() ?: return
        if (now.feedLoading || now.feedLoadingMore || !now.feedMore) return
        vm.edit { it.copy(feedLoadingMore = true, feedMoreError = null) }
        vm.background {
            attempt { repo.feed(before = last.createdAt) }
                .onSuccess { rows ->
                    learn(rows)
                    vm.edit { old ->
                        // 等的时候列表已经刷新成别的了，这一页接不上
                        if (old.feed.lastOrNull()?.id != last.id) return@edit old.copy(feedLoadingMore = false)
                        val seen = old.feed.mapTo(HashSet()) { it.id }
                        val fresh = rows.filter { it.id !in seen }
                        // 旧服务器不认识 before，每次都给同一页
                        old.copy(feed = old.feed + fresh, feedMore = fresh.isNotEmpty(), feedLoadingMore = false)
                    }
                }
                .onFailure { error ->
                    vm.edit { it.copy(feedLoadingMore = false, feedMoreError = error.message ?: tr("动态加载失败")) }
                }
        }
    }

    fun deletePost(item: SocialFeedItem) {
        vm.act(tr("删除失败")) {
            repo.deletePost(item.id)
            forget(item.id)
            vm.toast(tr("动态已删除"))
        }
    }

    /** 这条动态没了：从开着的各处拿掉，正看着它的那一层也关掉。 */
    private fun forget(id: String) = vm.edit { old ->
        old.copy(
            feed = old.feed.filter { it.id != id },
            panels = old.panels.filterNot { it is SocialPanel.Item && it.itemId == id }.map { panel ->
                if (panel !is SocialPanel.Profile) panel
                else panel.copy(profile = panel.profile?.let { person -> person.copy(posts = person.posts.filter { it.id != id }) })
            }
        )
    }

    // ==================== 动态详情和回复 ====================
    /** 列表里点开的先显示已有的 [item]，再去服务器看现在的样子。 */
    fun openItem(id: String, item: SocialFeedItem? = null) {
        if (id.isNotBlank()) vm.open { SocialPanel.Item(it, id, item) }
    }

    internal fun load(panel: SocialPanel.Item) {
        vm.background {
            attempt { repo.item(panel.itemId) }
                .onSuccess { item ->
                    learn(listOf(item))
                    vm.change(panel) { it.copy(item = item, error = null) }
                }
                .onFailure { error ->
                    val text = error.message ?: tr("动态加载失败")
                    val gone = (error as? SocialException)?.status == 404
                    if (gone) vm.edit { old -> old.copy(feed = old.feed.filter { it.id != panel.itemId }) }
                    // 只是网不好的话，留着列表里带过来的内容
                    vm.change(panel) { if (gone || it.item == null) it.copy(item = null, error = text) else it }
                }
        }
        loadReplies(panel.key)
    }

    /** 接着读后面的回复；上次没读出来时也从这里重试。 */
    fun loadReplies(key: Int) {
        val panel = now.panels.firstOrNull { it.key == key } as? SocialPanel.Item ?: return
        if (panel.loading || !panel.more) return
        vm.change(panel) { it.copy(loading = true, repliesError = null) }
        vm.background {
            attempt { repo.replies(panel.itemId, panel.cursor) }
                .onSuccess { page ->
                    vm.change(panel) {
                        it.copy(
                            replies = (it.replies + page.replies).inOrder(),
                            cursor = page.cursor,
                            more = page.more,
                            loading = false
                        )
                    }
                }
                .onFailure { error ->
                    vm.change(panel) { it.copy(loading = false, repliesError = error.message ?: tr("回复加载失败")) }
                }
        }
    }

    /** 自己刚发的先接在后面，翻到那一页时会再读到一次。 */
    private fun List<SocialReply>.inOrder() = distinctBy { it.id }.sortedBy { it.createdAt }

    /** 点一条回复就是回复它；null 是改回直接回复动态。 */
    fun replyTo(key: Int, reply: SocialReply?) {
        val panel = now.panels.firstOrNull { it.key == key } as? SocialPanel.Item ?: return
        vm.change(panel) { it.copy(replyTo = reply) }
    }

    fun sendReply(key: Int, text: String, onDone: (sent: Boolean) -> Unit = {}) {
        val panel = now.panels.firstOrNull { it.key == key } as? SocialPanel.Item ?: return onDone(false)
        val body = text.trim()
        if (body.isEmpty()) return onDone(false)
        val parent = panel.replyTo?.id
        val content = "${panel.itemId}\n${parent.orEmpty()}\n$body"
        vm.background {
            attempt { repo.reply(panel.itemId, ReplyRequest(body, parent, unsent.of(content))) }
                .onSuccess { reply ->
                    unsent.sent(content)
                    vm.change(panel) {
                        it.copy(
                            replies = (it.replies + reply).inOrder(),
                            replyTo = it.replyTo.takeIf { now -> now?.id != parent }
                        )
                    }
                    countReplies(panel.itemId, 1)
                    onDone(true)
                }
                .onFailure {
                    vm.toast(it.message ?: tr("发送失败"))
                    onDone(false)
                }
        }
    }

    fun deleteReply(key: Int, reply: SocialReply) {
        vm.act(tr("删除失败")) {
            repo.deleteReply(reply.id)
            val panel = now.panels.firstOrNull { it.key == key } as? SocialPanel.Item ?: return@act
            vm.change(panel) { open ->
                open.copy(
                    replies = open.replies.filter { it.id != reply.id }.map {
                        if (it.replyTo?.id == reply.id) it.copy(replyTo = it.replyTo.copy(text = "")) else it
                    },
                    replyTo = open.replyTo.takeIf { it?.id != reply.id }
                )
            }
            countReplies(panel.itemId, -1)
            vm.toast(tr("回复已删除"))
        }
    }

    private fun countReplies(id: String, more: Int) {
        val current = now.reactions[id] ?: return
        react(id, current.copy(replies = (current.replies + more).coerceAtLeast(0)))
    }

    // ==================== 发动态 ====================
    fun openPost() = vm.edit {
        it.copy(composing = true, post = it.post ?: PostDraft(audience = savedAudience()))
    }

    fun closePost() = vm.edit { it.copy(composing = false) }

    private fun savedAudience() =
        prefs.getString(AUDIENCE, null)?.takeIf { it in AUDIENCES } ?: SocialVisibility.EVERYONE

    private fun editPost(change: (PostDraft) -> PostDraft) = vm.edit { old -> old.copy(post = old.post?.let(change)) }

    fun writePost(text: String) = editPost { it.copy(text = text, error = null) }

    /** 带上一首歌，null 是去掉。 */
    fun attachSong(song: Song?) = editPost {
        if (song?.isLocal == true) it.copy(error = tr("本机的歌别人放不了，换一首吧")) else it.copy(song = song, error = null)
    }

    fun setAudience(audience: String) {
        prefs.edit().putString(AUDIENCE, audience).apply()
        editPost { it.copy(audience = audience) }
    }

    fun submitPost() {
        val draft = now.post ?: return
        val pictures = now.postPictures
        val text = draft.text.trim()
        if (draft.sending || (text.isEmpty() && draft.song == null && pictures.isEmpty())) return
        pictures.notReady()?.let { reason -> return editPost { it.copy(error = reason) } }
        val keys = pictures.mapNotNull { it.image?.key }
        val song = draft.song?.let(SocialSong::from)
        val content = "$text\n$keys\n$song\n${draft.audience}"
        editPost { it.copy(sending = true, error = null) }
        vm.background {
            attempt {
                repo.createPost(
                    PostRequest(text, keys, song, draft.song?.let(::platformLabel).orEmpty(), draft.audience, unsent.of(content))
                )
            }.onSuccess { item ->
                unsent.sent(content)
                learn(listOf(item))
                postPictures.clear()
                vm.edit { old ->
                    old.copy(composing = false, post = null, feed = listOf(item) + old.feed.filter { it.id != item.id })
                }
                vm.toast(tr("动态已发布"))
            }.onFailure { error ->
                editPost { it.copy(sending = false, error = error.message ?: tr("发送失败")) }
            }
        }
    }

    // ==================== 通知 ====================
    /** 只看有几条没看过；读不到（旧服务器、断网）就保持原样。 */
    internal suspend fun refreshUnread() {
        attempt { repo.notices(limit = 1) }.onSuccess { page ->
            newestNotice = maxOf(newestNotice, page.notices.firstOrNull()?.id ?: 0)
            vm.edit { it.copy(noticeUnread = page.unread) }
        }
    }

    fun openNotices() {
        // 从系统通知点进来时可能已经开着
        if (now.panels.lastOrNull() !is SocialPanel.Notices) vm.open { SocialPanel.Notices(it) }
    }

    /** 接着读更早的通知；第一页读到就算都看过了。 */
    fun loadNotices(key: Int) {
        val panel = now.panels.firstOrNull { it.key == key } as? SocialPanel.Notices ?: return
        if (panel.loading || !panel.more || panel.error != null) return
        val before = panel.notices.lastOrNull()?.id
        vm.change(panel) { it.copy(loading = true) }
        vm.background {
            attempt { repo.notices(before) }
                .onSuccess { page ->
                    vm.change(panel) {
                        it.copy(notices = it.notices.with(page.notices), more = page.more, loading = false)
                    }
                    if (before == null) {
                        newestNotice = maxOf(newestNotice, page.notices.firstOrNull()?.id ?: 0)
                        vm.edit { it.copy(noticeUnread = page.unread) }
                        markNoticesRead()
                    }
                }
                .onFailure { error ->
                    vm.change(panel) { it.copy(loading = false, error = error.message ?: tr("通知加载失败")) }
                }
        }
    }

    private fun List<SocialNotice>.with(more: List<SocialNotice>) = (this + more).distinctBy { it.id }.sortedByDescending { it.id }

    /** 通知列表露在最上面时，里面的都算看过。 */
    internal suspend fun markNoticesRead() {
        val open = now.panels.lastOrNull() as? SocialPanel.Notices ?: return
        val newest = open.notices.firstOrNull()?.id ?: return
        if (now.noticeUnread == 0 || !vm.isForeground) return
        attempt { repo.readNotices(newest) }.onSuccess { left -> vm.edit { it.copy(noticeUnread = left) } }
    }

    internal suspend fun onNotice(event: SocialNoticeEvent) {
        val notice = event.notice ?: return
        newestNotice = maxOf(newestNotice, notice.id)
        vm.edit { old ->
            old.copy(
                noticeUnread = event.unread,
                // 还没读到第一页的不用管，读的时候就有它了
                panels = old.panels.map {
                    if (it is SocialPanel.Notices && it.notices.isNotEmpty()) it.copy(notices = it.notices.with(listOf(notice))) else it
                }
            )
        }
        markNoticesRead()
    }

    /** 点开一条通知该去哪；没有地方可去的不能点。 */
    fun noticeAction(notice: SocialNotice): (() -> Unit)? = when (notice.kind) {
        SocialNotice.LIKE, SocialNotice.REPLY -> notice.target.takeIf { it.isNotBlank() }?.let { { openItem(it) } }
        SocialNotice.FOLLOW -> notice.actor?.let { { vm.openProfile(it.id) } }
        SocialNotice.COMMENT_LIKE, SocialNotice.COMMENT_REPLY -> notice.about?.song?.let { { openComments(it.toSong()) } }
        else -> null
    }

    fun openComments(song: Song) = vm.open { SocialPanel.Comments(it, song) }

    // ==================== 发现 ====================
    fun loadDiscover() {
        if (now.discoverLoading) return
        vm.edit { it.copy(discoverLoading = true, discoverError = null) }
        vm.background {
            attempt { repo.discover() }
                .onSuccess { found ->
                    vm.learn(found.people)
                    vm.edit { it.copy(discover = found, discoverLoading = false) }
                }
                .onFailure { error ->
                    val text = error.message ?: tr("加载失败")
                    vm.edit { it.copy(discoverLoading = false, discoverError = text) }
                    // 有旧内容占着位置，原因没处放，弹一下
                    if (now.discover != null) vm.toast(text)
                }
        }
    }

    // ==================== 举报 ====================
    fun openReport(target: String) {
        if (!now.started) return vm.toast(tr("登录后才能举报"))
        vm.edit { it.copy(reporting = ReportState(target)) }
    }

    fun closeReport() = vm.edit { it.copy(reporting = null) }

    fun submitReport(reason: String, note: String) {
        val report = now.reporting?.takeIf { !it.busy } ?: return
        vm.edit { it.copy(reporting = report.copy(busy = true, error = null)) }
        vm.background {
            attempt { repo.report(report.target, reason, note.trim()) }
                .onSuccess {
                    vm.edit { old -> old.copy(reporting = old.reporting.takeIf { it?.target != report.target }) }
                    vm.toast(tr("举报已提交，处理好了会通知你"))
                }
                .onFailure { error ->
                    vm.edit { old ->
                        if (old.reporting?.target != report.target) old
                        else old.copy(reporting = report.copy(error = error.message ?: tr("操作失败")))
                    }
                }
        }
    }

    companion object {
        private const val AUDIENCE = "post_audience"

        /** 文字动态能选的范围，从宽到严。 */
        val AUDIENCES = listOf(SocialVisibility.EVERYONE, SocialVisibility.FOLLOWERS, SocialVisibility.MUTUAL)

        const val POST_LENGTH = 1000
        const val REPLY_LENGTH = 500
    }
}
