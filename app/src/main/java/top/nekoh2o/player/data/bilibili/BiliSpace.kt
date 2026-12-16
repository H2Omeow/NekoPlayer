package top.nekoh2o.player.data.bilibili

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject

// ==================== UP 主主页 ====================

data class UpProfile(
    val mid: Long,
    val name: String,
    val face: String,
    val sign: String = "",
    val level: Int = 0,
    /** 认证说明，没有认证时为空。 */
    val official: String = "",
    val followers: Long = 0,
    val following: Long = 0,
    val likes: Long = 0,
    val videos: Long = 0,
    val banner: String = "",
    val isFollowing: Boolean = false
)

suspend fun BiliClient.upProfile(mid: Long): UpProfile {
    val data = data("https://api.bilibili.com/x/web-interface/card?mid=$mid&photo=true")
        ?: throw BiliHttpException(-404, "没有这个用户")
    return UpProfile(
        mid = mid,
        name = data.text("card", "name"),
        face = BiliClient.normalizeUrl(data.text("card", "face")),
        sign = data.text("card", "sign"),
        level = data.int("card", "level_info", "current_level"),
        official = data.text("card", "Official", "title"),
        followers = data.long("follower"),
        following = data.long("card", "attention"),
        likes = data.long("like_num"),
        videos = data.long("archive_count"),
        banner = BiliClient.normalizeUrl(data.text("space", "l_img")),
        isFollowing = data.flag("following")
    )
}

enum class SpaceOrder(val value: String) { NEW("pubdate"), PLAY("click"), FAVORITE("stow") }

suspend fun BiliClient.upVideos(
    mid: Long,
    page: Int = 1,
    order: SpaceOrder = SpaceOrder.NEW,
    keyword: String = ""
): BiliSearchPage {
    val size = 30
    val params = linkedMapOf(
        "mid" to mid.toString(), "pn" to page.toString(), "ps" to size.toString(),
        "order" to order.value, "index" to "1"
    )
    if (keyword.isNotBlank()) params["keyword"] = keyword
    val data = data("https://api.bilibili.com/x/space/wbi/arc/search?${signed(params)}")
    val items = data.list("list", "vlist").map { v ->
        VideoItem(
            bvid = v.text("bvid"),
            aid = v.long("aid"),
            title = plainText(v.text("title")),
            cover = BiliClient.normalizeUrl(v.text("pic")),
            upName = v.text("author"),
            upMid = mid,
            durationSec = BiliClient.parseDuration(v.text("length")),
            // 播放量被隐藏时是 "--"
            views = v.long("play"),
            danmakuCount = v.long("video_review"),
            pubdate = v.long("created")
        )
    }.filter { it.bvid.isNotEmpty() }
    return BiliSearchPage(items, page, hasMore = items.isNotEmpty() && page * size < data.int("page", "count"))
}

// ==================== 动态 ====================

data class DynamicVideo(
    val bvid: String,
    val title: String,
    val cover: String,
    val duration: String = "",
    val play: String = "",
    val danmaku: String = ""
)

data class UpDynamic(
    val id: String,
    val author: String,
    val face: String = "",
    val mid: Long = 0,
    val time: String = "",
    /** 「投稿了视频」之类的说明。 */
    val actionText: String = "",
    val title: String = "",
    val text: String = "",
    val pictures: List<BiliPicture> = emptyList(),
    val video: DynamicVideo? = null,
    /** 本软件不认识的内容（直播、番剧、活动等），只能去 B 站看。 */
    val unsupported: Boolean = false,
    val forwards: Long = 0,
    val comments: Long = 0,
    val likes: Long = 0,
    /** 转发的原动态。 */
    val origin: UpDynamic? = null,
    /** 转发的原动态已被删除。 */
    val originDeleted: Boolean = false
) {
    val url: String get() = "https://t.bilibili.com/$id"
}

data class DynamicPage(val items: List<UpDynamic>, val offset: String, val hasMore: Boolean)

suspend fun BiliClient.upDynamics(mid: Long, offset: String = ""): DynamicPage {
    val data = data(
        "https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/space" +
            "?host_mid=$mid&offset=$offset&timezone_offset=-480&features=itemOpusStyle"
    )
    val next = data.text("offset")
    val items = data.list("items").mapNotNull { parseDynamic(it) }
    return DynamicPage(items, next, hasMore = data.flag("has_more") && next.isNotEmpty() && next != offset)
}

private fun picture(node: JsonElement, key: String): BiliPicture? =
    BiliClient.normalizeUrl(node.text(key)).takeIf { it.isNotEmpty() }
        ?.let { BiliPicture(it, node.long("width").toFloat(), node.long("height").toFloat()) }

internal fun parseDynamic(item: JsonElement): UpDynamic? {
    val modules = item.at("modules") ?: return null
    val author = modules.at("module_author")
    val content = modules.at("module_dynamic")
    val major = content.at("major") as? JsonObject
    val archive = major.at("archive") as? JsonObject
    val opus = major.at("opus") as? JsonObject
    val article = major.at("article") as? JsonObject
    val draw = major.at("draw") as? JsonObject
    val origin = item.at("orig") as? JsonObject
    val isForward = item.text("type") == "DYNAMIC_TYPE_FORWARD"
    val desc = content.text("desc", "text")
    return UpDynamic(
        id = item.text("id_str"),
        author = author.text("name"),
        face = BiliClient.normalizeUrl(author.text("face")),
        mid = author.long("mid"),
        time = author.text("pub_time"),
        actionText = author.text("pub_action"),
        title = opus.text("title").ifBlank { article.text("title") },
        text = listOf(
            desc, opus.text("summary", "text"), article.text("desc"),
            // 「源动态已被作者删除」等提示
            major.text("none", "tips")
        ).firstOrNull { it.isNotBlank() }.orEmpty(),
        pictures = opus.list("pics").mapNotNull { picture(it, "url") }
            .ifEmpty { draw.list("items").mapNotNull { picture(it, "src") } }
            .ifEmpty {
                article.list("covers").map { BiliPicture(BiliClient.normalizeUrl(it.text())) }.filter { it.url.isNotEmpty() }
            },
        video = archive?.let {
            DynamicVideo(
                bvid = it.text("bvid"),
                title = it.text("title"),
                cover = BiliClient.normalizeUrl(it.text("cover")),
                duration = it.text("duration_text"),
                play = it.text("stat", "play"),
                danmaku = it.text("stat", "danmaku")
            )
        }?.takeIf { it.bvid.isNotEmpty() },
        unsupported = major != null && listOf(archive, opus, article, draw, major.at("none")).all { it !is JsonObject },
        forwards = modules.long("module_stat", "forward", "count"),
        comments = modules.long("module_stat", "comment", "count"),
        likes = modules.long("module_stat", "like", "count"),
        origin = origin?.let(::parseDynamic),
        originDeleted = isForward && origin == null
    )
}

// ==================== 我的 B 站 ====================

data class MyProfile(
    val mid: Long,
    val name: String,
    val face: String,
    val level: Int = 0,
    val coins: Double = 0.0,
    val following: Long = 0,
    val followers: Long = 0
)

/** 登录失效时返回 null（[BiliClient.nav] 会同时退出登录）。 */
suspend fun BiliClient.myProfile(): MyProfile? {
    val nav = nav()?.takeIf { it.isLogin } ?: return null
    val stat = runCatching { data("https://api.bilibili.com/x/relation/stat?vmid=${nav.mid}") }.getOrNull()
    return MyProfile(
        mid = nav.mid, name = nav.uname, face = BiliClient.normalizeUrl(nav.face),
        level = nav.level.current, coins = nav.money,
        following = stat.long("following"), followers = stat.long("follower")
    )
}

/** 历史、收藏、稍后再看里的一条视频。 */
data class SavedVideo(
    val item: VideoItem,
    val cid: Long = 0,
    /** 上次看到的秒数；-1 表示看完。 */
    val progressSec: Int = 0,
    val viewedAt: Long = 0,
    /** 已失效（被删除或下架），点不开。 */
    val invalid: Boolean = false
) {
    val progress: Float?
        get() = when {
            progressSec < 0 -> 1f
            progressSec == 0 || item.durationSec <= 0 -> null
            else -> (progressSec.toFloat() / item.durationSec).coerceIn(0f, 1f)
        }
}

data class HistoryCursor(val max: Long = 0, val viewAt: Long = 0, val business: String = "")

data class HistoryPage(val items: List<SavedVideo>, val cursor: HistoryCursor, val hasMore: Boolean)

suspend fun BiliClient.watchHistory(cursor: HistoryCursor = HistoryCursor()): HistoryPage {
    val data = data(
        "https://api.bilibili.com/x/web-interface/history/cursor" +
            "?max=${cursor.max}&view_at=${cursor.viewAt}&business=${cursor.business}&ps=20&type=archive"
    )
    val items = data.list("list").map { v ->
        SavedVideo(
            item = VideoItem(
                bvid = v.text("history", "bvid"),
                aid = v.long("history", "oid"),
                title = v.text("title"),
                cover = BiliClient.normalizeUrl(v.text("cover")),
                upName = v.text("author_name"),
                upFace = BiliClient.normalizeUrl(v.text("author_face")),
                upMid = v.long("author_mid"),
                durationSec = v.int("duration")
            ),
            cid = v.long("history", "cid"),
            progressSec = v.int("progress"),
            viewedAt = v.long("view_at")
        )
    }.filter { it.item.bvid.isNotEmpty() }
    val next = HistoryCursor(data.long("cursor", "max"), data.long("cursor", "view_at"), data.text("cursor", "business"))
    return HistoryPage(items, next, hasMore = items.isNotEmpty() && next.viewAt > 0 && next != cursor)
}

data class FavoriteFolder(val id: Long, val title: String, val count: Int)

suspend fun BiliClient.favoriteFolderList(mid: Long): List<FavoriteFolder> =
    data("https://api.bilibili.com/x/v3/fav/folder/created/list-all?up_mid=$mid").list("list")
        .map { FavoriteFolder(it.long("id"), it.text("title"), it.int("media_count")) }

data class SavedPage(val items: List<SavedVideo>, val hasMore: Boolean)

suspend fun BiliClient.favoriteVideos(folder: Long, page: Int): SavedPage {
    val data = data(
        "https://api.bilibili.com/x/v3/fav/resource/list?media_id=$folder&pn=$page&ps=20&order=mtime&platform=web"
    )
    val items = data.list("medias").filter { it.int("type") == 2 }.map { v ->
        SavedVideo(
            item = VideoItem(
                bvid = v.text("bvid"),
                aid = v.long("id"),
                title = v.text("title"),
                cover = BiliClient.normalizeUrl(v.text("cover")),
                upName = v.text("upper", "name"),
                upMid = v.long("upper", "mid"),
                durationSec = v.int("duration"),
                views = v.long("cnt_info", "play"),
                danmakuCount = v.long("cnt_info", "danmaku")
            ),
            invalid = v.int("attr") != 0
        )
    }.filter { it.item.bvid.isNotEmpty() }
    return SavedPage(items, data.flag("has_more"))
}

suspend fun BiliClient.watchLater(): List<SavedVideo> =
    data("https://api.bilibili.com/x/v2/history/toview").list("list").map { v ->
        SavedVideo(
            item = VideoItem(
                bvid = v.text("bvid"),
                aid = v.long("aid"),
                title = v.text("title"),
                cover = BiliClient.normalizeUrl(v.text("pic")),
                upName = v.text("owner", "name"),
                upFace = BiliClient.normalizeUrl(v.text("owner", "face")),
                upMid = v.long("owner", "mid"),
                durationSec = v.int("duration"),
                views = v.long("stat", "view"),
                danmakuCount = v.long("stat", "danmaku")
            ),
            cid = v.long("cid"),
            progressSec = v.int("progress")
        )
    }.filter { it.item.bvid.isNotEmpty() }

data class FollowedUp(val mid: Long, val name: String, val face: String, val sign: String)

suspend fun BiliClient.followedUps(mid: Long, page: Int): Pair<List<FollowedUp>, Boolean> {
    val data = data("https://api.bilibili.com/x/relation/followings?vmid=$mid&pn=$page&ps=20&order=desc")
    val items = data.list("list").map {
        FollowedUp(it.long("mid"), it.text("uname"), BiliClient.normalizeUrl(it.text("face")), it.text("sign"))
    }
    return items to (items.isNotEmpty() && page * 20 < data.int("total"))
}
