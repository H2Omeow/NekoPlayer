package top.nekoh2o.player.data.festival

import kotlin.math.abs

/** 倒计时用哪个时区。存成文字：下面两个词，或者和 UTC 差多少分钟（手动选的）。 */
object FestivalZone {
    /** 跟随本机；本机的钟明显不对时按网络位置猜。平时不看网络位置，开着代理会猜成别的国家。 */
    const val AUTO = "auto"
    const val DEVICE = "device"

    /** 480 写成 UTC+8，-210 写成 UTC-3:30。 */
    fun label(minutes: Int): String {
        val rest = abs(minutes) % 60
        return "UTC" + (if (minutes < 0) "-" else "+") + abs(minutes) / 60 +
            if (rest == 0) "" else ":" + rest.toString().padStart(2, '0')
    }

    /** 可以手动选的：和 UTC 差多少分钟，代表城市。按元旦当天的偏移写，桌面端用同一张表。 */
    val all: List<Pair<Int, String>> = listOf(
        -720 to "贝克岛",
        -660 to "帕果帕果",
        -600 to "檀香山",
        -570 to "马克萨斯群岛",
        -540 to "安克雷奇",
        -480 to "洛杉矶、温哥华",
        -420 to "丹佛",
        -360 to "芝加哥、墨西哥城",
        -300 to "纽约、多伦多",
        -240 to "加拉加斯、哈利法克斯",
        -210 to "圣约翰斯",
        -180 to "圣保罗、布宜诺斯艾利斯、圣地亚哥",
        -120 to "南乔治亚岛",
        -60 to "亚速尔群岛",
        0 to "伦敦",
        60 to "巴黎、柏林",
        120 to "开罗、赫尔辛基",
        180 to "莫斯科、伊斯坦布尔",
        210 to "德黑兰",
        240 to "迪拜",
        270 to "喀布尔",
        300 to "塔什干",
        330 to "新德里",
        345 to "加德满都",
        360 to "达卡",
        390 to "仰光",
        420 to "曼谷、河内",
        480 to "北京、香港、台北、新加坡",
        540 to "东京、首尔",
        570 to "达尔文",
        600 to "布里斯班",
        630 to "阿德莱德",
        660 to "悉尼、墨尔本",
        720 to "斐济",
        780 to "奥克兰",
        825 to "查塔姆群岛",
        840 to "圣诞岛"
    )
}
