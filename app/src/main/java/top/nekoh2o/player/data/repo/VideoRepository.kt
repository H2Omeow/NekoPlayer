package top.nekoh2o.player.data.repo

import top.nekoh2o.player.data.bilibili.*
import top.nekoh2o.player.data.bilibili.CommentItem
import top.nekoh2o.player.data.bilibili.CommentPage
import top.nekoh2o.player.lyric.SubtitleCue

/**
 * 视频模块的对外门面：页面只依赖这里，换实现（插件/代理）不影响 UI。
 * 所有网络异常原样抛给上层，由页面决定是提示还是降级。
 */
class VideoRepository(
    /** 直播、专栏、分类搜索的接口都是它的扩展函数，直接用。 */
    internal val api: BiliClient = BiliClient()
) {

    /** 首页分区。关键词类分区走搜索，推荐走热门。 */
    suspend fun feed(category: VideoCategory, page: Int = 1): BiliSearchPage = when (category) {
        VideoCategory.RECOMMEND, VideoCategory.HOT -> {
            val items = api.popular(page)
            BiliSearchPage(items = items, page = page, hasMore = items.isNotEmpty())
        }
        VideoCategory.FOLLOW -> {
            if (!BiliSession.isLogin()) throw BiliException(-101, "登录后可查看关注动态")
            val items = api.followingFeed()
            BiliSearchPage(items = items, page = 1, hasMore = false)
        }
        else -> api.search(category.keyword, page = page)
    }

    suspend fun search(keyword: String, page: Int = 1, order: String = "totalrank", duration: Int = 0): BiliSearchPage =
        api.search(keyword = keyword, page = page, order = order, duration = duration)

    suspend fun detail(bvid: String): VideoDetail = api.view(bvid)

    suspend fun play(bvid: String, cid: Long, qn: Int): PlaySource = api.playUrl(bvid, cid, qn)

    suspend fun danmaku(cid: Long, aid: Long, durationSec: Int): List<DanmakuItem> =
        api.allDanmaku(cid, aid, durationSec)

    suspend fun related(bvid: String): List<VideoItem> = api.related(bvid)

    suspend fun comments(aid: Long, sort: CommentSort, next: Int = 0): CommentPage = api.comments(aid, sort, next)
    suspend fun commentReplies(aid: Long, root: Long, page: Int): CommentPage = api.commentReplies(aid, root, page)
    suspend fun likeComment(aid: Long, rpid: Long, liked: Boolean): Boolean = api.likeComment(aid, rpid, liked)
    suspend fun postComment(
        aid: Long, message: String, root: Long = 0, parent: Long = 0, pictures: List<UploadedPicture> = emptyList()
    ): CommentItem? = api.postComment(aid, message, root, parent, pictures)
    suspend fun reportComment(aid: Long, rpid: Long, reason: ReportReason, detail: String) = api.reportComment(aid, rpid, reason, detail)
    suspend fun uploadPicture(bytes: ByteArray, purpose: String = "new_dyn"): UploadedPicture = api.uploadPicture(bytes, purpose)

    suspend fun suggest(term: String): List<SearchSuggestion> = api.suggest(term)

    suspend fun playerInfo(bvid: String, aid: Long, cid: Long): PlayerInfo = api.playerInfo(bvid, aid, cid)
    suspend fun subtitles(bvid: String, aid: Long, cid: Long): List<BiliSubtitle> = api.subtitles(bvid, aid, cid)
    suspend fun subtitleCues(subtitle: BiliSubtitle): List<SubtitleCue> = api.subtitleCues(subtitle)
    suspend fun reportProgress(aid: Long, cid: Long, progressSec: Long): Boolean = api.reportProgress(aid, cid, progressSec)
    suspend fun steinNode(bvid: String, graphVersion: Long, edgeId: Long): SteinNode = api.steinNode(bvid, graphVersion, edgeId)

    suspend fun upProfile(mid: Long): UpProfile = api.upProfile(mid)
    suspend fun upVideos(mid: Long, page: Int, order: SpaceOrder, keyword: String): BiliSearchPage =
        api.upVideos(mid, page, order, keyword)
    suspend fun upDynamics(mid: Long, offset: String): DynamicPage = api.upDynamics(mid, offset)

    suspend fun myProfile(): MyProfile? = api.myProfile()
    suspend fun watchHistory(cursor: HistoryCursor): HistoryPage = api.watchHistory(cursor)
    suspend fun favoriteFolders(mid: Long): List<FavoriteFolder> = api.favoriteFolderList(mid)
    suspend fun favoriteVideos(folder: Long, page: Int): SavedPage = api.favoriteVideos(folder, page)
    suspend fun watchLater(): List<SavedVideo> = api.watchLater()
    suspend fun followedUps(mid: Long, page: Int): Pair<List<FollowedUp>, Boolean> = api.followedUps(mid, page)

    suspend fun searchSquare(): List<String> = api.searchSquare()

    suspend fun sendDanmaku(cid: Long, aid: Long, content: String, progressMs: Long, style: DanmakuStyle, mode: Int = style.mode): Long =
        api.sendDanmaku(cid, aid, content, progressMs, style, mode)
    suspend fun advancedPermission(cid: Long): AdvancedPermission = api.advancedPermission(cid)
    suspend fun requestAdvancedPermission(cid: Long) = api.requestAdvancedPermission(cid)

    suspend fun dislike(item: VideoItem, wholeUp: Boolean): Boolean = api.dislike(item, wholeUp)

    suspend fun messageSessions(before: Long = 0): MessageSessionPage = api.messageSessions(before)
    suspend fun messageUnread(): Int = api.messageUnread()
    suspend fun messages(session: MessageSession, before: Long = 0, after: Long = 0): MessagePage = api.messages(session, before, after)
    suspend fun messageSession(peer: Long): MessageSession = api.messageSession(peer)
    suspend fun sendMessage(peer: Long, content: OutgoingMessage): SentMessage = api.sendMessage(peer, content)
    suspend fun markMessagesRead(session: MessageSession, seq: Long): Boolean = api.markMessagesRead(session, seq)
    suspend fun pinMessageSession(session: MessageSession, pinned: Boolean): Boolean = api.pinMessageSession(session, pinned)
    suspend fun muteMessageSession(session: MessageSession, muted: Boolean): Boolean = api.muteMessageSession(session, muted)

    suspend fun relation(aid: Long): VideoRelation = api.relation(aid)
    suspend fun like(aid: Long, liked: Boolean = true): Boolean = api.like(aid, liked)
    suspend fun triple(aid: Long): TripleResult = api.triple(aid)
    suspend fun coin(aid: Long): Boolean = api.coin(aid)
    suspend fun favorite(aid: Long, add: Boolean = true): Boolean = api.favorite(aid, add)
    suspend fun upCard(mid: Long): UpCard = api.upCard(mid)
    suspend fun isFollowing(mid: Long): Boolean = api.isFollowing(mid)
    suspend fun follow(mid: Long, follow: Boolean): Boolean = api.follow(mid, follow)

    suspend fun qrGenerate(): QrTicket = api.qrGenerate()

    suspend fun qrPoll(key: String): QrState = api.qrPoll(key)

    /**
     * 手动导入 Cookie：写入后立即用 nav 校验。服务端不认（过期、抄错、被踢下线）就撤销，
     * 否则界面显示「已登录」，点赞、投币、发弹幕却全部失败。
     */
    suspend fun importCookie(raw: String): Boolean {
        val before = BiliSession.save()
        if (!BiliSession.importCookie(raw)) return false
        var valid = false
        try {
            valid = api.nav()?.isLogin == true
        } finally {
            // 新的用不了，或者没能校验：放回原来的登录，不能让本来好好的登录也没了
            if (!valid) BiliSession.restore(before)
        }
        return valid
    }

    /** 进入视频页时校验一次登录态；Cookie 失效时 [BiliClient.nav] 会如实退出登录。 */
    suspend fun refreshAccount() {
        if (BiliSession.isLogin()) runCatching { api.nav() }
    }
}

enum class VideoCategory(val label: String, val keyword: String) {
    RECOMMEND("推荐", ""),
    FOLLOW("关注", ""),
    HOT("热门", ""),
    /** 直播间，不是视频；内容由 LiveHome 自己加载。 */
    STREAM("直播", ""),
    LIVE("音乐现场", "音乐现场"),
    MV("MV", "MV 音乐"),
    KNOWLEDGE("知识", "知识科普")
}

class BiliException(val code: Int, override val message: String) : Exception(message)
