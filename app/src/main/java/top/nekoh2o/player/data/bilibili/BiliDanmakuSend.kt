package top.nekoh2o.player.data.bilibili

import kotlinx.serialization.Serializable
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 普通弹幕最多这么多字。 */
const val DANMAKU_MAX_LENGTH = 100

/** 大会员渐变彩色在接口里的编号。 */
private const val COLORFUL_VIP = 60001

/** B 站网页上的常用色。 */
val DanmakuColors = listOf(
    0xFFFFFF, 0xFE0302, 0xFF7204, 0xFFAA02, 0xFFD302, 0xFFFF00, 0xA0EE00,
    0x00CD00, 0x019899, 0x4266BE, 0x89D5FF, 0xCC0273, 0x222222, 0x9B9B9B
)

/** 发弹幕的选项。[mode]：1 滚动，4 底部，5 顶部；[size]：18 小，25 标准，36 大。 */
@Serializable
data class DanmakuStyle(
    val color: Int = 0xFFFFFF,
    val mode: Int = 1,
    val size: Int = 25,
    /** 大会员专属渐变彩色。 */
    val gradient: Boolean = false
) {
    fun normalized() = DanmakuStyle(
        color and 0xFFFFFF, if (mode in setOf(1, 4, 5)) mode else 1, if (size in setOf(18, 25, 36)) size else 25, gradient
    )
}

/** 发一条弹幕，返回它的编号。 */
suspend fun BiliClient.sendDanmaku(
    cid: Long, aid: Long, content: String, progressMs: Long, style: DanmakuStyle, mode: Int = style.mode
): Long {
    val fields = buildMap {
        put("type", "1")
        put("oid", cid.toString())
        put("msg", content)
        put("aid", aid.toString())
        put("progress", progressMs.toString())
        put("mode", mode.toString())
        put("fontsize", style.size.toString())
        put("color", style.color.toString())
        put("pool", "0")
        put("rnd", (System.currentTimeMillis() * 1000).toString())
        if (style.gradient) put("colorful", COLORFUL_VIP.toString())
    }
    val url = "https://api.bilibili.com/x/v2/dm/post"
    // 签名拿不到时也照发，服务器要是不收会说明原因
    val query = attempt { signed(mapOf("web_location" to "1315873")) }.getOrNull()
    val text = try {
        submit(if (query == null) url else "$url?$query", fields)
    } catch (e: BiliHttpException) {
        throw BiliHttpException(e.code, danmakuError(e.code) ?: e.message)
    }
    return json.parseToJsonElement(text).at("data").long("dmid")
}

/** 接口只给编号或很短的话，换成看得懂的；不认识的返回 null。 */
internal fun danmakuError(code: Int): String? = when (code) {
    36701 -> tr("弹幕里有 B 站不让发的内容，改一改再发")
    36702 -> tr("弹幕太长了，最多 {count} 个字", "count" to DANMAKU_MAX_LENGTH)
    36703 -> tr("发得太快了，歇几秒再发")
    36704 -> tr("视频还没通过审核，暂时不能发弹幕")
    36705 -> tr("B 站账号等级不够，还不能发弹幕")
    36706 -> tr("B 站账号等级不够，还不能发顶部弹幕，换成滚动试试")
    36707 -> tr("B 站账号等级不够，还不能发底部弹幕，换成滚动试试")
    36708 -> tr("B 站账号等级不够，还不能发彩色弹幕，换成白色试试")
    36709 -> tr("还没有在这个视频发高级弹幕的权限")
    36710 -> tr("你的账号不能用这种样式，换成滚动、白色、标准字号试试")
    36711 -> tr("这个视频关闭了弹幕")
    36712 -> tr("1 级账号一条弹幕最多 20 个字")
    36713 -> tr("购买这个视频以后才能发弹幕")
    36714 -> tr("这个时间点不能发弹幕")
    36715 -> tr("今天发的弹幕太多了，明天再来")
    36718 -> tr("渐变彩色弹幕只有大会员能发")
    -102 -> tr("你的 B 站账号被封禁，暂时不能发")
    else -> null
}

// ==================== 高级弹幕的权限 ====================

/** 能不能在这个视频里发高级弹幕。 */
data class AdvancedPermission(
    /** 申请要花多少硬币。 */
    val coins: Int,
    /** 申请过。 */
    val requested: Boolean,
    /** UP 主同意了。 */
    val granted: Boolean,
    /** UP 主接受申请。 */
    val open: Boolean
)

suspend fun BiliClient.advancedPermission(cid: Long): AdvancedPermission {
    val data = data("https://api.bilibili.com/x/dm/adv/state?cid=$cid&mode=sp")
    val requested = data.flag("hasBuy")
    return AdvancedPermission(
        coins = data.int("coins"), requested = requested,
        granted = requested && data.int("confirm") == 1, open = data.flag("accept")
    )
}

/** 花硬币申请；调用前必须让用户确认过数量。 */
suspend fun BiliClient.requestAdvancedPermission(cid: Long) {
    try {
        action("https://api.bilibili.com/x/dm/adv/buy", mapOf("cid" to cid.toString(), "mode" to "sp"))
    } catch (e: BiliHttpException) {
        throw BiliHttpException(e.code, when (e.code) {
            -107 -> tr("硬币不够")
            36007 -> tr("UP 主没有开放高级弹幕申请")
            36009 -> tr("已经申请过了，等 UP 主同意")
            36010 -> tr("已经有权限了")
            else -> e.message
        })
    }
}
