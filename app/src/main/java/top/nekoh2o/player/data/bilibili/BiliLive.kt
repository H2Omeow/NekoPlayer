package top.nekoh2o.player.data.bilibili

import java.util.Calendar
import java.util.TimeZone
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.i18n.NekoI18n.tr

private const val LIVE = "https://api.live.bilibili.com"

// ==================== 直播列表 ====================

/** 列表里的一个直播间。 */
data class LiveCard(
    val roomId: Long,
    val uid: Long,
    val title: String,
    val uname: String,
    val cover: String,
    val face: String = "",
    val area: String = "",
    /** 「2.7万人看过」这样的现成说法；没有时用 [online]。 */
    val watched: String = "",
    val online: Long = 0,
    val live: Boolean = true
)

data class LiveArea(val id: Int, val name: String, val children: List<LiveArea> = emptyList())

private fun JsonElement?.image(vararg names: String): String =
    names.firstNotNullOfOrNull { name -> text(name).ifEmpty { null } }?.let(BiliClient::normalizeUrl).orEmpty()

private fun liveCard(room: JsonElement?): LiveCard = LiveCard(
    roomId = room.long("roomid"),
    uid = room.long("uid"),
    title = plainText(room.text("title")),
    uname = plainText(room.text("uname")),
    cover = room.image("user_cover", "cover", "room_cover", "system_cover", "keyframe"),
    face = room.image("face", "uface"),
    area = room.text("area_v2_name").ifEmpty { room.text("area_name") }.ifEmpty { room.text("area_name_v2") }
        .ifEmpty { plainText(room.text("cate_name")) },
    watched = room.text("watched_show", "text_large"),
    online = room.long("online"),
    live = room.at("live_status") == null || room.int("live_status") == 1
)

/** 大分区和它下面的小分区；接口里每个大分区的「全部」由界面自己加。 */
suspend fun BiliClient.liveAreas(): List<LiveArea> =
    data("$LIVE/room/v1/Area/getList?need_entrance=1&parent_id=0").list().map { parent ->
        LiveArea(parent.int("id"), parent.text("name"), parent.list("list").map { LiveArea(it.int("id"), it.text("name")) }.filter { it.id != 0 })
    }.filter { it.id != 0 && it.name.isNotEmpty() }

/** 正在直播的房间，按人气排；两个分区都是 0 时是全站。 */
suspend fun BiliClient.liveRooms(parentArea: Int = 0, area: Int = 0, page: Int = 1): Pair<List<LiveCard>, Boolean> {
    val data = data(
        "$LIVE/room/v3/area/getRoomList?platform=web&parent_area_id=$parentArea&area_id=$area&sort_type=online&page=$page&page_size=30"
    )
    val rooms = data.list("list").map(::liveCard).filter { it.roomId != 0L }
    return rooms to (rooms.isNotEmpty() && page * 30 < data.int("count"))
}

suspend fun BiliClient.liveRecommend(): List<LiveCard> =
    data("$LIVE/xlive/web-interface/v1/webMain/getMoreRecList?platform=web")
        .list("recommend_room_list").map(::liveCard).filter { it.roomId != 0L }

/** 关注的人里正在直播的。接口把开播的排在最前面，翻到没开播的就不用再翻了。 */
suspend fun BiliClient.liveFollowing(): List<LiveCard> {
    val out = ArrayList<LiveCard>()
    for (page in 1..5) {
        val data = data("$LIVE/xlive/web-ucenter/user/following?page=$page&page_size=10&ignoreRecord=1&hit_ab=true")
        val rooms = data.list("list").map { room ->
            liveCard(room).copy(watched = room.text("text_small").let { if (it.isEmpty()) "" else tr("{count}人看过", "count" to it) })
        }
        out += rooms.filter { it.live && it.roomId != 0L }
        if (rooms.isEmpty() || rooms.any { !it.live } || page >= data.int("totalPage")) break
    }
    return out.distinctBy { it.roomId }
}

/** 这个人正在直播的房间，没在播就是 null。 */
suspend fun BiliClient.liveRoomOf(mid: Long): LiveCard? {
    val room = data("$LIVE/room/v1/Room/get_status_info_by_uids?uids[]=$mid").at(mid.toString()) ?: return null
    if (room.int("live_status") != 1) return null
    return LiveCard(
        roomId = room.long("room_id"), uid = mid, title = room.text("title"), uname = room.text("uname"),
        cover = room.image("cover_from_user", "keyframe"), face = room.image("face"),
        area = room.text("area_v2_name"), online = room.long("online")
    )
}

// ==================== 直播间 ====================

enum class LiveStatus { OFFLINE, LIVE, ROUND }

private fun liveStatus(code: Int) = when (code) { 1 -> LiveStatus.LIVE; 2 -> LiveStatus.ROUND; else -> LiveStatus.OFFLINE }

data class LiveRoom(
    val roomId: Long,
    val uid: Long,
    val title: String,
    val uname: String,
    val face: String = "",
    val cover: String = "",
    val description: String = "",
    val notice: String = "",
    val status: LiveStatus = LiveStatus.OFFLINE,
    /** 开播时间，秒；没开播是 0。 */
    val startedAt: Long = 0,
    val parentArea: String = "",
    val area: String = "",
    val tags: List<String> = emptyList(),
    val followers: Long = 0,
    /** 「2.7万人看过」。 */
    val watched: String = "",
    val online: Long = 0,
    val likes: Long = 0,
    val guards: Int = 0,
    val superChats: List<LiveEvent.SuperChat> = emptyList()
) {
    val areaText: String get() = listOf(parentArea, area).filter { it.isNotEmpty() }.distinct().joinToString(" · ")
    val link: String get() = "https://live.bilibili.com/$roomId"
}

suspend fun BiliClient.liveRoom(id: Long): LiveRoom =
    attempt { fullLiveRoom(id) }.getOrElse { error ->
        // 完整的那个接口有时会拦；基本信息在老接口里也有。房间真的不存在时两边都会说
        attempt { basicLiveRoom(id) }.getOrElse { throw error }
    }

private suspend fun BiliClient.fullLiveRoom(id: Long): LiveRoom {
    val query = signed(mapOf("room_id" to id.toString()))
    val data = data("$LIVE/xlive/web-room/v1/index/getInfoByRoom?$query") ?: throw BiliHttpException(-404, tr("没有这个直播间"))
    val room = data.at("room_info")
    return LiveRoom(
        roomId = room.long("room_id"),
        uid = room.long("uid"),
        title = room.text("title"),
        uname = data.text("anchor_info", "base_info", "uname"),
        face = BiliClient.normalizeUrl(data.text("anchor_info", "base_info", "face")),
        cover = room.image("cover", "keyframe"),
        description = blockText(room.text("description")),
        notice = data.text("news_info", "content").trim(),
        status = liveStatus(room.int("live_status")),
        startedAt = room.long("live_start_time"),
        parentArea = room.text("parent_area_name"),
        area = room.text("area_name"),
        tags = room.text("tags").split(',').map { it.trim() }.filter { it.isNotEmpty() },
        followers = data.long("anchor_info", "relation_info", "attention"),
        watched = data.text("watched_show", "text_large"),
        online = room.long("online"),
        likes = data.long("like_info_v3", "total_likes"),
        guards = data.int("guard_info", "count"),
        superChats = data.list("super_chat_info", "message_list").mapNotNull(::superChat)
    )
}

private suspend fun BiliClient.basicLiveRoom(id: Long): LiveRoom {
    val room = data("$LIVE/room/v1/Room/get_info?room_id=$id") ?: throw BiliHttpException(-404, tr("没有这个直播间"))
    val anchor = attempt { data("$LIVE/live_user/v1/UserInfo/get_anchor_in_room?roomid=$id") }.getOrNull()
    return LiveRoom(
        roomId = room.long("room_id"),
        uid = room.long("uid"),
        title = room.text("title"),
        uname = anchor.text("info", "uname"),
        face = BiliClient.normalizeUrl(anchor.text("info", "face")),
        cover = room.image("user_cover", "keyframe"),
        description = blockText(room.text("description")),
        status = liveStatus(room.int("live_status")),
        startedAt = beijingSeconds(room.text("live_time")),
        parentArea = room.text("parent_area_name"),
        area = room.text("area_name"),
        tags = room.text("tags").split(',').map { it.trim() }.filter { it.isNotEmpty() },
        followers = room.long("attention"),
        online = room.long("online")
    )
}

/** 「2026-12-27 18:01:42」是北京时间；没开播时是一串 0。 */
internal fun beijingSeconds(text: String): Long {
    val n = Regex("\\d+").findAll(text).map { it.value.toInt() }.toList()
    if (n.size < 6 || n[0] == 0) return 0
    return Calendar.getInstance(TimeZone.getTimeZone("GMT+8")).apply {
        clear()
        set(n[0], n[1] - 1, n[2], n[3], n[4], n[5])
    }.timeInMillis / 1000
}

/** 简介是一小段网页：换行的标签变成换行，其余去掉。 */
internal fun blockText(html: String): String =
    plainText(html.replace(Regex("(?i)<br\\s*/?>|</(p|div|li|h\\d)>"), "\n"))
        .replace("&nbsp;", " ").replace('\u00A0', ' ').replace(Regex("[ \\t]+\\n"), "\n").replace(Regex("\\n{3,}"), "\n\n").trim()

// ==================== 取流 ====================

/** 一条线路。 */
data class LiveLine(val url: String, val hls: Boolean)

data class LivePlay(
    val quality: Int,
    val qualities: List<Pair<Int, String>>,
    val lines: List<LiveLine>,
    val portrait: Boolean = false
) {
    val label: String get() = qualities.firstOrNull { it.first == quality }?.second ?: "$quality"
}

/** 房间现在的状态和播放地址；[play] 为 null 就是没在播。 */
class LivePlayState(val status: LiveStatus, val play: LivePlay?, val locked: Boolean, val encrypted: Boolean)

const val LIVE_QUALITY_BEST = 10000

suspend fun BiliClient.livePlay(roomId: Long, quality: Int = LIVE_QUALITY_BEST): LivePlayState =
    parseLivePlay(
        data(
            "$LIVE/xlive/web-room/v2/index/getRoomPlayInfo?room_id=$roomId&protocol=0,1&format=0,1,2&codec=0,1" +
                "&qn=$quality&platform=web&ptype=8"
        )
    )

internal fun parseLivePlay(data: JsonElement?): LivePlayState {
    val status = liveStatus(data.int("live_status"))
    val locked = data.flag("is_locked") || data.flag("is_hidden")
    val encrypted = data.flag("encrypted") && !data.flag("pwd_verified")
    val playurl = data.at("playurl_info", "playurl")
    val streams = playurl.list("stream").flatMap { stream ->
        val hls = stream.text("protocol_name") != "http_stream"
        stream.list("format").flatMap { format -> format.list("codec").map { Triple(hls, format.text("format_name"), it) } }
    }
    // H.264 到处都能放；直播里只有 H.265 的房间很少，实在没有才用
    val usable = streams.filter { it.third.text("codec_name") == "avc" }.ifEmpty { streams }
        .sortedBy { (hls, format, _) -> if (!hls) 0 else if (format == "ts") 1 else 2 }
    val main = usable.firstOrNull()?.third ?: return LivePlayState(status, null, locked, encrypted)
    val lines = usable.flatMap { (hls, _, codec) ->
        codec.list("url_info").map { LiveLine(it.text("host") + codec.text("base_url") + it.text("extra"), hls) }
    }.filter { it.url.startsWith("http") }.distinct()
    val names = playurl.list("g_qn_desc").associate { it.int("qn") to it.text("desc") }
    val qualities = main.list("accept_qn").map { it.int() }.distinct().sortedDescending().map { it to (names[it] ?: "$it") }
    return LivePlayState(
        status,
        if (lines.isEmpty()) null else LivePlay(main.int("current_qn"), qualities, lines, data.flag("is_portrait")),
        locked, encrypted
    )
}

/** 轮播：主播没开播时房间里循环放自己的录像。[positionMs] 是现在放到哪了。 */
data class LiveRound(val bvid: String, val cid: Long, val title: String, val positionMs: Long)

suspend fun BiliClient.liveRound(roomId: Long): LiveRound? {
    val data = data("$LIVE/live/getRoundPlayVideo?room_id=$roomId")
    val bvid = data.text("bvid")
    val cid = data.long("cid")
    if (bvid.isEmpty() || cid <= 0) return null
    return LiveRound(bvid, cid, data.text("title"), data.long("play_time") * 1000)
}

// ==================== 弹幕服务器 ====================

class LiveChatServer(val token: String, val urls: List<String>, val uid: Long = 0, val buvid: String = "")

suspend fun BiliClient.liveChatServer(roomId: Long): LiveChatServer {
    val uid = BiliSession.account.value.mid
    val buvid = BiliSession.cookieValue("buvid3").ifEmpty { BiliSession.deviceCookie().substringAfter("buvid3=", "").substringBefore(';') }
    val data = attempt { data("$LIVE/xlive/web-room/v1/index/getDanmuInfo?${signed(mapOf("id" to "$roomId", "type" to "0"))}") }
        .getOrNull()?.takeIf { it.list("host_list").isNotEmpty() }
    if (data != null) return LiveChatServer(data.text("token"), chatUrls(data.list("host_list")), uid, buvid)
    val old = data("$LIVE/room/v1/Danmu/getConf?room_id=$roomId&platform=pc&player=web")
    return LiveChatServer(old.text("token"), chatUrls(old.list("host_server_list")), uid, buvid)
}

private fun chatUrls(hosts: List<JsonElement>): List<String> =
    hosts.filter { it.text("host").isNotEmpty() && it.int("wss_port") > 0 }.map { "wss://${it.text("host")}:${it.int("wss_port")}/sub" }

// ==================== 互动 ====================

/** 接口没说能发多长时用的值，新号就是这么多。 */
const val LIVE_DANMAKU_LENGTH = 20

/** 我在这个房间里能发多长的弹幕。 */
suspend fun BiliClient.liveDanmakuLength(roomId: Long): Int {
    if (!BiliSession.isLogin()) return LIVE_DANMAKU_LENGTH
    val data = data("$LIVE/xlive/web-room/v1/index/getInfoByUser?${signed(mapOf("room_id" to "$roomId", "from" to "0"))}")
    return data.int("property", "danmu", "length").takeIf { it > 0 } ?: LIVE_DANMAKU_LENGTH
}

suspend fun BiliClient.sendLiveDanmaku(roomId: Long, text: String) {
    val reply = submit(
        "$LIVE/msg/send",
        mapOf(
            "msg" to text, "roomid" to "$roomId", "rnd" to "${System.currentTimeMillis() / 1000}",
            "color" to "16777215", "fontsize" to "25", "mode" to "1", "bubble" to "0",
            "csrf_token" to BiliSession.csrf()
        )
    )
    // 被拦下来的弹幕也返回成功，只在 message 里留一个字母
    val root = json.parseToJsonElement(reply)
    when (root.text("message").ifEmpty { root.text("msg") }) {
        "f" -> throw BiliHttpException(-1, tr("内容里有 B 站不让发的词"))
        "k" -> throw BiliHttpException(-1, tr("内容里有主播屏蔽的词"))
    }
}

suspend fun BiliClient.likeLiveRoom(room: LiveRoom, times: Int): Boolean {
    val uid = BiliSession.account.value.mid.takeIf { it != 0L }?.toString() ?: BiliSession.cookieValue("DedeUserID")
    return action(
        "$LIVE/xlive/app-ucenter/v1/like_info_v3/like/likeReportV3",
        mapOf("click_time" to "$times", "room_id" to "${room.roomId}", "uid" to uid, "anchor_id" to "${room.uid}")
    )
}

/** 能选的举报理由，由 B 站给。 */
suspend fun BiliClient.liveReportReasons(roomId: Long): List<String> =
    data("$LIVE/xlive/web-ucenter/v1/report/GetReportPageInfo?room_id=$roomId").list("tags").map { it.text() }.filter { it.isNotEmpty() }

/** 返回 B 站给的结果说明，可能为空。 */
suspend fun BiliClient.reportLiveRoom(roomId: Long, reason: String, detail: String): String {
    val body = buildJsonObject {
        put("room_id", roomId)
        put("report_tag", reason)
        put("report_reason", detail)
        put("pic_url", "")
        put("play_stream", "")
        put("live_from", "")
    }
    return json.parseToJsonElement(submitJson("$LIVE/xlive/xroom-extend/report/SendReport", body)).text("data", "toast")
}

// ==================== 榜单 ====================

data class LiveRankUser(val rank: Int, val uid: Long, val name: String, val face: String, val score: Long = 0, val guardLevel: Int = 0)

/** 高能榜：在线的人里贡献最多的。 */
suspend fun BiliClient.liveOnlineRank(room: LiveRoom): List<LiveRankUser> =
    data(
        "$LIVE/xlive/general-interface/v1/rank/queryContributionRank?ruid=${room.uid}&room_id=${room.roomId}" +
            "&page=1&page_size=50&type=online_rank&switch=contribution_rank&platform=web"
    ).list("item").map {
        LiveRankUser(it.int("rank"), it.long("uid"), it.text("name"), it.image("face"), it.long("score"), it.int("guard_level"))
    }

/** 大航海榜。前三名单独放着，只在第一页合进去。 */
suspend fun BiliClient.liveGuards(room: LiveRoom, page: Int): Pair<List<LiveRankUser>, Boolean> {
    val data = data(
        "$LIVE/xlive/app-room/v2/guardTab/topListNew?roomid=${room.roomId}&page=$page&ruid=${room.uid}&page_size=20&typ=5&platform=web"
    )
    val users = (if (page == 1) data.list("top3") else emptyList()) + data.list("list")
    return users.map {
        LiveRankUser(
            it.int("rank"), it.long("uinfo", "uid"), it.text("uinfo", "base", "name"),
            BiliClient.normalizeUrl(it.text("uinfo", "base", "face")), 0, it.int("uinfo", "guard", "level")
        )
    } to (page < data.int("info", "page"))
}
