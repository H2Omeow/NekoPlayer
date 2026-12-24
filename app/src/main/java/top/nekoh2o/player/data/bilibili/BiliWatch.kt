package top.nekoh2o.player.data.bilibili

/** 播放器信息（`x/player/wbi/v2`）：云端的观看进度、互动视频的剧情图版本和 UP 主分的章节。 */
data class PlayerInfo(
    val lastCid: Long = 0,
    val lastPositionMs: Long = 0,
    val graphVersion: Long = 0,
    /** 按时间排好；没分章节时是空的。 */
    val chapters: List<BiliChapter> = emptyList()
)

data class BiliChapter(val startMs: Long, val endMs: Long, val title: String)

suspend fun BiliClient.playerInfo(bvid: String, aid: Long, cid: Long): PlayerInfo {
    val params = linkedMapOf("aid" to aid.toString(), "bvid" to bvid, "cid" to cid.toString())
    val data = data("https://api.bilibili.com/x/player/wbi/v2?${signed(params)}")
    return PlayerInfo(
        lastCid = data.long("last_play_cid"),
        // 看完的视频是 -1
        lastPositionMs = data.long("last_play_time").coerceAtLeast(0),
        graphVersion = data.long("interaction", "graph_version"),
        // 只要 UP 主自己分的段（类型 2）；只有一段等于没分
        chapters = data.list("view_points")
            .filter { it.int("type") == 2 && it.long("to") > it.long("from") && it.text("content").isNotBlank() }
            .map { BiliChapter(it.long("from") * 1000, it.long("to") * 1000, it.text("content").trim()) }
            .sortedBy { it.startMs }.takeIf { it.size > 1 }.orEmpty()
    )
}

/** 把观看进度同步到账号的历史记录。 */
suspend fun BiliClient.reportProgress(aid: Long, cid: Long, progressSec: Long): Boolean =
    action(
        "https://api.bilibili.com/x/v2/history/report",
        mapOf("aid" to aid.toString(), "cid" to cid.toString(), "progress" to progressSec.toString())
    )

// ==================== 互动视频 ====================

data class SteinVariable(val id: String, val name: String, val value: Double, val random: Boolean, val shown: Boolean)

data class SteinChoice(
    val edgeId: Long,
    val cid: Long,
    val text: String,
    val condition: String = "",
    val action: String = "",
    val isDefault: Boolean = false,
    /** 在原始画面上的坐标，没有时为 null。 */
    val x: Float? = null,
    val y: Float? = null
)

data class SteinQuestion(
    val choices: List<SteinChoice>,
    val title: String = "",
    /** 离片尾还有多少毫秒时出现。 */
    val startBeforeEndMs: Long = 0,
    /** 倒计时毫秒数，到点选默认项；小于等于 0 表示一直等。 */
    val durationMs: Long = -1,
    val pause: Boolean = false,
    /** 不问用户，片尾直接走默认项。 */
    val silent: Boolean = false
)

data class SteinNode(
    val edgeId: Long,
    val title: String,
    val isLeaf: Boolean,
    val question: SteinQuestion?,
    val variables: List<SteinVariable>,
    val width: Int,
    val height: Int
)

/** 剧情节点；[edgeId] 为 0 时取开头。 */
suspend fun BiliClient.steinNode(bvid: String, graphVersion: Long, edgeId: Long = 0): SteinNode {
    val edge = if (edgeId != 0L) "&edge_id=$edgeId" else ""
    val data = data("https://api.bilibili.com/x/stein/edgeinfo_v2?bvid=$bvid&graph_version=$graphVersion$edge")
    val question = data.list("edges", "questions").firstOrNull()?.let { q ->
        val type = q.int("type")
        val choices = q.list("choices").map { c ->
            SteinChoice(
                edgeId = c.long("id"),
                cid = c.long("cid"),
                text = c.text("option"),
                condition = c.text("condition"),
                action = c.text("native_action"),
                isDefault = c.flag("is_default"),
                x = c.text("x").toFloatOrNull()?.takeIf { type == 2 },
                y = c.text("y").toFloatOrNull()?.takeIf { type == 2 }
            )
        }.filter { it.cid != 0L }
        SteinQuestion(
            choices = choices,
            title = q.text("title"),
            startBeforeEndMs = q.long("start_time_r").coerceAtLeast(0),
            durationMs = q.long("duration"),
            pause = q.flag("pause_video"),
            silent = type == 0 || choices.none { it.text.isNotBlank() }
        ).takeIf { choices.isNotEmpty() }
    }
    return SteinNode(
        edgeId = data.long("edge_id"),
        title = data.text("title"),
        isLeaf = data.flag("is_leaf") || question == null,
        question = question,
        variables = data.list("hidden_vars").map { v ->
            SteinVariable(
                id = v.text("id_v2"),
                name = v.text("name"),
                value = v.text("value").toDoubleOrNull() ?: 0.0,
                random = v.int("type") == 2,
                shown = v.flag("is_show")
            )
        }.filter { it.id.isNotEmpty() },
        width = data.int("edges", "dimension", "width"),
        height = data.int("edges", "dimension", "height")
    )
}
