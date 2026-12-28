package top.nekoh2o.player.data.bilibili

import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 举报评论的原因，编号是接口定的。 */
enum class ReportReason(val code: Int, private val text: String) {
    AD(1, "垃圾广告"),
    PORN(2, "色情"),
    VULGAR(10, "低俗"),
    ATTACK(7, "人身攻击"),
    FLAME(4, "引战"),
    SPOILER(5, "剧透"),
    SPAM(3, "刷屏"),
    OFF_TOPIC(8, "内容不相关"),
    ILLEGAL(9, "违法违规"),
    GAMBLING(12, "赌博诈骗"),
    RUMOR(13, "传播不实信息"),
    PRIVACY(15, "侵犯隐私"),
    MINORS(17, "青少年不良信息"),
    OTHER(0, "其他");

    val label: String get() = tr(text)
}

/** 举报一条评论；[detail] 只有选「其他」时才用得上。 */
suspend fun BiliClient.reportComment(aid: Long, rpid: Long, reason: ReportReason, detail: String = "") {
    try {
        action("https://api.bilibili.com/x/v2/reply/report", buildMap {
            put("type", "1")
            put("oid", aid.toString())
            put("rpid", rpid.toString())
            put("reason", reason.code.toString())
            if (reason == ReportReason.OTHER) put("content", detail)
        })
    } catch (e: BiliHttpException) {
        throw BiliHttpException(e.code, when (e.code) {
            12006 -> tr("这条评论已经不在了")
            12008 -> tr("已经举报过这条评论了")
            12019 -> tr("举报得太频繁了，过一会儿再试")
            12077 -> tr("说明太短或太长了，改一改再试")
            else -> e.message
        })
    }
}

/**
 * 告诉 B 站不想看这个视频，[wholeUp] 时是不想看这个 UP 主。
 * 首页用的是热门列表，没有推荐编号，B 站收下了也不一定影响推荐，所以本机还要自己记。
 */
suspend fun BiliClient.dislike(item: VideoItem, wholeUp: Boolean): Boolean {
    val aid = item.aid.takeIf { it != 0L } ?: view(item.bvid).item.aid
    val url = "https://api.bilibili.com/x/web-interface/feedback/dislike"
    val query = attempt { signed(emptyMap()) }.getOrNull()
    return action(if (query == null) url else "$url?$query", mapOf(
        "app_id" to "100",
        "platform" to "5",
        "from_spmid" to "",
        "spmid" to "333.1007.0.0",
        "feedback_page" to "1",
        // 1 是对内容不感兴趣，4 是不想看这个 UP 主
        "reason_id" to if (wholeUp) "4" else "1",
        "goto" to "av",
        "id" to aid.toString(),
        "mid" to item.upMid.toString(),
        "track_id" to ""
    ))
}

/** 网页版的举报页。提交接口要带一个凭空生成的设备编号，那是伪造，所以不在软件里提交。 */
fun videoReportPage(item: VideoItem): String =
    "https://www.bilibili.com/appeal/?" + listOfNotNull(
        item.aid.takeIf { it != 0L }?.let { "avid=$it" }, "bvid=${item.bvid}"
    ).joinToString("&")
