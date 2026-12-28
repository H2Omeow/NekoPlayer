package top.nekoh2o.player.data.bilibili

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.contentOrNull
import java.util.Locale
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/** 舞台上的一个点，按舞台宽高的比例算：左上角 (0,0)，右下角 (1,1)，可以在外面。 */
data class StagePoint(val x: Float, val y: Float)

/**
 * 高级弹幕（mode 7）：正文是一个 JSON 数组，写着从哪走到哪、多透明、转多少度。
 *
 * 顺序：起点 x、起点 y、"起始-结束透明度"、停留秒数、文字、Z 轴旋转、Y 轴旋转、
 * 终点 x、终点 y、移动毫秒数、等待毫秒数、描边、字体、匀速、路径。
 * 坐标小于 1 是比例，其余是像素，按 [STAGE_WIDTH] × [STAGE_HEIGHT] 的舞台算；这里读进来一律换成比例。
 *
 * 桌面端 `lib/video/advanced_danmaku.dart` 是同一套解析，改一边要一起改。
 */
data class AdvancedDanmaku(
    val text: String,
    val from: StagePoint = StagePoint(0.1f, 0.1f),
    val to: StagePoint = from,
    val alphaFrom: Float = 1f,
    val alphaTo: Float = 1f,
    val lifeMs: Long = 4500,
    val rotateZ: Float = 0f,
    val rotateY: Float = 0f,
    val moveMs: Long = 500,
    val delayMs: Long = 0,
    val outline: Boolean = true,
    val font: String = "",
    val linear: Boolean = true,
    /** 有路径时沿着它走，起点终点不算。 */
    val path: List<StagePoint> = emptyList()
) {
    /** 出现 [t] 毫秒后在哪里。 */
    fun positionAt(t: Long): StagePoint {
        val moved = if (moveMs <= 0) (if (t >= delayMs) 1f else 0f) else ((t - delayMs).toFloat() / moveMs).coerceIn(0f, 1f)
        if (path.size < 2) return between(from, to, moved)
        val lengths = path.zipWithNext { a, b -> hypot((b.x - a.x) * STAGE_WIDTH, (b.y - a.y) * STAGE_HEIGHT) }
        var left = lengths.sum() * moved
        for ((i, length) in lengths.withIndex()) {
            if (left <= length && length > 0f) return between(path[i], path[i + 1], left / length)
            left -= length
        }
        return path.last()
    }

    fun alphaAt(t: Long): Float =
        if (lifeMs <= 0) alphaTo else alphaFrom + (alphaTo - alphaFrom) * (t.toFloat() / lifeMs).coerceIn(0f, 1f)

    fun encode(): String {
        val alpha = "${number(alphaFrom)}-${number(alphaTo)}"
        val items = mutableListOf(
            coordinate(from.x, STAGE_WIDTH), coordinate(from.y, STAGE_HEIGHT), JsonPrimitive(alpha),
            JsonPrimitive(number(lifeMs / 1000f)), JsonPrimitive(text),
            JsonPrimitive(rotateZ.roundToInt()), JsonPrimitive(rotateY.roundToInt()),
            coordinate(to.x, STAGE_WIDTH), coordinate(to.y, STAGE_HEIGHT),
            JsonPrimitive(moveMs), JsonPrimitive(delayMs), JsonPrimitive(outline),
            JsonPrimitive(font), JsonPrimitive(if (linear) 1 else 0)
        )
        if (path.size >= 2) items += JsonPrimitive(path.mapIndexed { i, p ->
            (if (i == 0) "M" else "L") + coordinate(p.x, STAGE_WIDTH).content + "," + coordinate(p.y, STAGE_HEIGHT).content
        }.joinToString(""))
        return JsonArray(items).toString()
    }

    companion object {
        const val MODE = 7
        const val STAGE_WIDTH = 891f
        const val STAGE_HEIGHT = 589f

        /** 一条最多显示这么久；别人写的更长也只显示到这里，免得一直挡着。 */
        const val MAX_LIFE_MS = 60_000L

        private val json = Json { isLenient = true }

        /** 读不懂时返回 null。 */
        fun parse(content: String): AdvancedDanmaku? {
            val list = runCatching { json.parseToJsonElement(content) as? JsonArray }.getOrNull() ?: return null
            fun raw(i: Int): String? = (list.getOrNull(i) as? JsonPrimitive)?.contentOrNull?.trim()?.takeIf { it.isNotEmpty() }
            fun float(i: Int): Float? = raw(i)?.toFloatOrNull()?.takeIf { it.isFinite() }
            val text = (list.getOrNull(4) as? JsonPrimitive)?.contentOrNull.orEmpty().replace("/n", "\n").replace("\\n", "\n")
            if (text.isBlank()) return null
            val from = StagePoint(ratio(raw(0), STAGE_WIDTH) ?: 0f, ratio(raw(1), STAGE_HEIGHT) ?: 0f)
            val alpha = raw(2)?.split('-').orEmpty()
            val alphaFrom = alpha.getOrNull(0)?.toFloatOrNull()?.coerceIn(0f, 1f) ?: 1f
            val life = ((float(3) ?: 4.5f) * 1000).roundToLong().coerceIn(0, MAX_LIFE_MS)
            val delay = (float(10) ?: 0f).toLong().coerceIn(0, MAX_LIFE_MS)
            return AdvancedDanmaku(
                text = text,
                from = from,
                to = StagePoint(ratio(raw(7), STAGE_WIDTH) ?: from.x, ratio(raw(8), STAGE_HEIGHT) ?: from.y),
                alphaFrom = alphaFrom,
                alphaTo = alpha.getOrNull(1)?.toFloatOrNull()?.coerceIn(0f, 1f) ?: alphaFrom,
                lifeMs = life,
                rotateZ = float(5) ?: 0f,
                rotateY = float(6) ?: 0f,
                moveMs = (float(9)?.toLong() ?: (life - delay)).coerceIn(0, MAX_LIFE_MS),
                delayMs = delay,
                outline = raw(11)?.lowercase(Locale.ROOT).let { it != "false" && it != "0" },
                font = raw(12).orEmpty(),
                linear = raw(13).let { it == "1" || it == "true" },
                path = parsePath(raw(14))
            )
        }

        private val PathPoint = Regex("""[ML]\s*(-?[\d.]+)[\s,]+(-?[\d.]+)""", RegexOption.IGNORE_CASE)

        private fun parsePath(raw: String?): List<StagePoint> {
            val points = PathPoint.findAll(raw.orEmpty()).take(500).mapNotNull {
                val x = ratio(it.groupValues[1], STAGE_WIDTH) ?: return@mapNotNull null
                val y = ratio(it.groupValues[2], STAGE_HEIGHT) ?: return@mapNotNull null
                StagePoint(x, y)
            }.toList()
            return if (points.size >= 2) points else emptyList()
        }

        private fun ratio(raw: String?, size: Float): Float? {
            val value = raw?.toFloatOrNull()?.takeIf { it.isFinite() } ?: return null
            // 「1.0」是最右边，「1」是第一个像素
            return if (abs(value) < 1f || (value == 1f && '.' in raw)) value else value / size
        }

        private fun coordinate(ratio: Float, size: Float): JsonPrimitive =
            if (ratio >= 0f && ratio < 0.99995f) JsonPrimitive(number(ratio, 4)) else JsonPrimitive((ratio * size).roundToInt().toString())

        internal fun number(value: Float, digits: Int = 2): String =
            String.format(Locale.ROOT, "%.${digits}f", value).trimEnd('0').trimEnd('.').ifEmpty { "0" }

        private fun between(a: StagePoint, b: StagePoint, t: Float) = StagePoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)
    }
}

/** 舞台在画面里的位置：保持比例居中，字号跟着一起缩放。 */
class DanmakuStage(width: Float, height: Float) {
    val scale = minOf(width / AdvancedDanmaku.STAGE_WIDTH, height / AdvancedDanmaku.STAGE_HEIGHT)
    val left = (width - AdvancedDanmaku.STAGE_WIDTH * scale) / 2
    val top = (height - AdvancedDanmaku.STAGE_HEIGHT * scale) / 2

    fun x(ratio: Float) = left + ratio * AdvancedDanmaku.STAGE_WIDTH * scale
    fun y(ratio: Float) = top + ratio * AdvancedDanmaku.STAGE_HEIGHT * scale
    fun ratioX(x: Float) = (x - left) / (AdvancedDanmaku.STAGE_WIDTH * scale)
    fun ratioY(y: Float) = (y - top) / (AdvancedDanmaku.STAGE_HEIGHT * scale)
}
