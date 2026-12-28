package top.nekoh2o.player.data.bilibili

import kotlinx.serialization.json.JsonElement

/** 搜索页的分类；视频走原来的 [BiliClient.search]。 */
enum class SearchKind(val label: String, internal val type: String, val orders: List<Pair<String, String>>) {
    VIDEO("视频", "video", listOf("综合" to "totalrank", "最多播放" to "click", "最新发布" to "pubdate", "最多弹幕" to "dm", "最多收藏" to "stow")),
    LIVE("直播", "live_room", listOf("人气最高" to "online", "最新开播" to "live_time")),
    USER("用户", "bili_user", listOf("综合" to "", "粉丝最多" to "fans")),
    ARTICLE("专栏", "article", listOf("综合" to "totalrank", "最多阅读" to "click", "最新发布" to "pubdate", "最多喜欢" to "attention")),
    BANGUMI("番剧", "media_bangumi", emptyList()),
    FILM("影视", "media_ft", emptyList())
}

/** 视频时长的筛选，值是接口要的编号。 */
val SEARCH_DURATIONS = listOf("全部时长" to 0, "10 分钟以下" to 1, "10–30 分钟" to 2, "30–60 分钟" to 3, "60 分钟以上" to 4)

data class FoundUser(
    val mid: Long,
    val name: String,
    val face: String,
    val sign: String = "",
    val fans: Long = 0,
    val videos: Int = 0,
    val level: Int = 0,
    val official: String = "",
    /** 正在直播时的房间号，没在播是 0。 */
    val liveRoom: Long = 0
)

data class FoundArticle(
    val id: Long,
    val title: String,
    val summary: String,
    val cover: String,
    val author: String,
    val mid: Long = 0,
    val views: Long = 0,
    val likes: Long = 0,
    val category: String = "",
    val publishedAt: Long = 0
)

/** 番剧和影视。 */
data class FoundSeason(
    val id: Long,
    val title: String,
    val cover: String,
    val type: String,
    /** 「2022 · 日本 · 漫画改/音乐」。 */
    val about: String,
    val desc: String = "",
    val score: String = "",
    /** 「全 12 话」。 */
    val progress: String = "",
    val link: String = ""
)

private suspend fun <T : Any> BiliClient.searchType(
    kind: SearchKind, keyword: String, page: Int, order: String, item: (JsonElement) -> T?
): Pair<List<T>, Boolean> {
    val params = linkedMapOf("search_type" to kind.type, "keyword" to keyword, "page" to page.toString())
    if (order.isNotEmpty()) params["order"] = order
    val data = data("https://api.bilibili.com/x/web-interface/wbi/search/type?${signed(params)}")
    // 一个都没有时接口干脆不给 result
    val items = data.list("result").mapNotNull(item)
    return items to (items.isNotEmpty() && page < data.int("numPages"))
}

suspend fun BiliClient.searchLive(keyword: String, page: Int, order: String): Pair<List<LiveCard>, Boolean> =
    searchType(SearchKind.LIVE, keyword, page, order) { room ->
        LiveCard(
            roomId = room.long("roomid"), uid = room.long("uid"), title = plainText(room.text("title")),
            uname = plainText(room.text("uname")),
            cover = BiliClient.normalizeUrl(room.text("user_cover").ifEmpty { room.text("cover") }),
            face = BiliClient.normalizeUrl(room.text("uface")), area = plainText(room.text("cate_name")),
            online = room.long("online"), live = room.int("live_status") == 1
        ).takeIf { it.roomId != 0L }
    }

suspend fun BiliClient.searchUsers(keyword: String, page: Int, order: String): Pair<List<FoundUser>, Boolean> =
    searchType(SearchKind.USER, keyword, page, order) { user ->
        FoundUser(
            mid = user.long("mid"), name = plainText(user.text("uname")), face = BiliClient.normalizeUrl(user.text("upic")),
            sign = user.text("usign").trim(), fans = user.long("fans"), videos = user.int("videos"), level = user.int("level"),
            official = user.text("official_verify", "desc"),
            liveRoom = if (user.int("is_live") == 1) user.long("room_id") else 0
        ).takeIf { it.mid != 0L }
    }

suspend fun BiliClient.searchArticles(keyword: String, page: Int, order: String): Pair<List<FoundArticle>, Boolean> =
    searchType(SearchKind.ARTICLE, keyword, page, order) { article ->
        FoundArticle(
            id = article.long("id"), title = plainText(article.text("title")), summary = plainText(article.text("desc")).trim(),
            cover = BiliClient.normalizeUrl(article.list("image_urls").firstOrNull().text()),
            author = article.text("author"), mid = article.long("mid"), views = article.long("view"), likes = article.long("like"),
            category = article.text("category_name"), publishedAt = article.long("pub_time")
        ).takeIf { it.id != 0L }
    }

suspend fun BiliClient.searchSeasons(kind: SearchKind, keyword: String, page: Int): Pair<List<FoundSeason>, Boolean> =
    searchType(kind, keyword, page, "") { season ->
        val year = beijingYear(season.long("pubtime"))
        FoundSeason(
            id = season.long("season_id"), title = plainText(season.text("title")),
            cover = BiliClient.normalizeUrl(season.text("cover")), type = season.text("season_type_name"),
            about = listOf(year, season.text("areas"), season.text("styles")).filter { it.isNotEmpty() }.joinToString(" · "),
            desc = season.text("desc").trim(),
            score = season.text("media_score", "score").takeIf { it.isNotEmpty() && it != "0" }.orEmpty(),
            progress = season.text("index_show"),
            link = "https://www.bilibili.com/bangumi/play/ss${season.long("season_id")}"
        ).takeIf { it.id != 0L }
    }

private fun beijingYear(seconds: Long): String = if (seconds <= 0) "" else
    java.util.Calendar.getInstance(java.util.TimeZone.getTimeZone("GMT+8")).apply { timeInMillis = seconds * 1000 }
        .get(java.util.Calendar.YEAR).toString()
