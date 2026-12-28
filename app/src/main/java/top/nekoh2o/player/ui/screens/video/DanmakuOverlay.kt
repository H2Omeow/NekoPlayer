package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.store.DanmakuSettings

/** 弹幕基础字号（标准档），字号档位在此基础上缩放。 */
private const val BASE_SP = 15f

/** 单条滚动弹幕的基准飞行时间（速度 1.0）。 */
private const val SCROLL_MS = 9000L

/** 顶部/底部弹幕停留时间。 */
private const val STATIC_MS = 4200L

/**
 * 弹幕层：Canvas 直接绘制，按播放进度驱动，不参与重组循环。
 * 只依赖当前播放位置（positionProvider），暂停/拖动/倍速都自然同步。
 */
@Composable
fun DanmakuOverlay(
    items: List<DanmakuItem>,
    settings: DanmakuSettings,
    playing: Boolean,
    positionProvider: () -> Long,
    modifier: Modifier = Modifier
) {
    if (!settings.enabled || items.isEmpty()) return
    val measurer = rememberTextMeasurer(cacheSize = 512)
    val density = LocalDensity.current
    var size by remember { mutableStateOf(IntSize.Zero) }
    val position = remember { mutableLongStateOf(0L) }

    val laneHeightPx = with(density) { (BASE_SP.sp.toPx() * 1.62f) * settings.fontScale.coerceIn(0.6f, 2f) }
    val laneCount = ((size.height * settings.area.coerceIn(0.25f, 1f)) / laneHeightPx)
        .toInt().coerceIn(1, 24)

    val prepared = remember(items, settings, size) {
        prepareDanmaku(items, settings, laneCount)
    }

    val advanced = remember(items, settings) { prepareAdvanced(items, settings) }

    val now by rememberUpdatedState(positionProvider)
    LaunchedEffect(playing) {
        while (playing) withFrameNanos { position.longValue = now() }
        // 暂停时画面不动，只有拖进度时才重画，不用每一帧都醒来
        snapshotFlow { now() }.collect { position.longValue = it }
    }

    Canvas(modifier.fillMaxSize().onSizeChanged { size = it }) {
        if (prepared.isEmpty() && advanced.isEmpty()) return@Canvas
        drawAdvanced(measurer, advanced, position.longValue)
        drawDanmaku(this, measurer, prepared, settings, position.longValue, size.width.toFloat(), size.height.toFloat(), laneHeightPx, laneCount)
    }
}

/** 预处理：过滤 + 度量估算 + 轨道分配，帧循环里只做位置计算。 */
internal class PreparedDanmaku(
    val text: AnnotatedString,
    val color: Color,
    val fontSizeSp: Float,
    val mode: Int,
    val progressMs: Long,
    val weight: Int,
    val gradient: Boolean = false,
    var lane: Int = 0,
    var durationMs: Long = 0L
)

internal fun prepareDanmaku(
    items: List<DanmakuItem>,
    settings: DanmakuSettings,
    laneCount: Int
): List<PreparedDanmaku> {
    val alpha = settings.opacity.coerceIn(0.1f, 1f)
    val speed = settings.speed.coerceIn(0.4f, 2.5f)
    val scrollMs = (SCROLL_MS / speed).toLong()
    val cap = settings.density.coerceIn(20, 400)
    val out = ArrayList<PreparedDanmaku>(items.size)

    for (d in items) {
        if (d.mode in 7..9) continue // 高级弹幕自己画，见 [prepareAdvanced]；代码弹幕不支持
        val scroll = d.mode in 1..3 || d.mode == 6
        if (scroll && !settings.showScroll) continue
        if (d.mode == 5 && !settings.showTop) continue
        if (d.mode == 4 && !settings.showBottom) continue
        if (!settings.keepColor && d.color != 0xFFFFFF) continue
        if (settings.blockWords.any { it.isNotEmpty() && d.content.contains(it, ignoreCase = true) }) continue
        if (d.content.isBlank()) continue
        val sp = when (d.fontSize) {
            18 -> BASE_SP * 0.8f
            36 -> BASE_SP * 1.35f
            else -> BASE_SP
        } * settings.fontScale.coerceIn(0.6f, 2f)
        out += PreparedDanmaku(
            text = AnnotatedString(d.content),
            color = Color(0xFF000000.toInt() or (d.color and 0xFFFFFF)).copy(alpha = alpha),
            fontSizeSp = sp,
            mode = d.mode,
            progressMs = d.progressMs,
            weight = d.weight,
            gradient = d.colorful && settings.keepColor
        )
    }
    out.sortBy { it.progressMs }

    // 轨道分配：同一轨道上一条飞完才允许下一条进入
    val lanesFree = LongArray(laneCount) { Long.MIN_VALUE }
    // 还在屏幕上的滚动弹幕各在什么时候飞完；「同屏上限」只管这些，不是整个视频加起来
    val onScreen = ArrayDeque<Long>()
    for (p in out) {
        if (p.mode == 4 || p.mode == 5) {
            // 固定弹幕也占用轨道，避免和滚动弹幕、其它固定弹幕叠字
            val slot = lanesFree.indexOfFirst { it <= p.progressMs }
            if (slot < 0) continue
            p.lane = slot
            p.durationMs = STATIC_MS
            lanesFree[slot] = p.progressMs + STATIC_MS
            continue
        }
        while (onScreen.isNotEmpty() && onScreen.first() <= p.progressMs) onScreen.removeFirst()
        if (onScreen.size >= cap) continue
        val idx = lanesFree.indexOfFirst { it <= p.progressMs }
        if (idx < 0) continue // 没有空轨：丢弃，避免叠字
        p.lane = idx
        p.durationMs = scrollMs
        lanesFree[idx] = p.progressMs + scrollMs
        onScreen.addLast(p.progressMs + scrollMs)
    }
    return out.filter { it.durationMs > 0L }
}

private fun drawDanmaku(
    scope: androidx.compose.ui.graphics.drawscope.DrawScope,
    measurer: androidx.compose.ui.text.TextMeasurer,
    prepared: List<PreparedDanmaku>,
    settings: DanmakuSettings,
    posMs: Long,
    width: Float,
    height: Float,
    laneHeightPx: Float,
    laneCount: Int
) {
    // 设置里的粗细指看得见的描边宽度；描边以字形轮廓为中线，有一半压在字下面，所以线宽要翻倍
    val strokePx = with(scope) { settings.strokeWidth.coerceIn(0f, 6f).dp.toPx() * 2f }
    val outline = if (strokePx > 0.2f) Stroke(strokePx, join = StrokeJoin.Round) else null
    val shadow = if (settings.shadow) Shadow(Color.Black.copy(alpha = 0.9f), Offset(0f, 1.5f), 3f) else Shadow.None
    val family = when (settings.fontFamily) {
        "serif" -> FontFamily.Serif
        "mono" -> FontFamily.Monospace
        else -> FontFamily.Default
    }

    // 按时间排好了，只看可能还在屏幕上的那一段
    val longest = maxOf(STATIC_MS, (SCROLL_MS / settings.speed.coerceIn(0.4f, 2.5f)).toLong())
    val first = prepared.binarySearchBy(posMs - longest - 1) { it.progressMs }.let { if (it < 0) -it - 1 else it }
    for (i in first until prepared.size) {
        val p = prepared[i]
        val t = posMs - p.progressMs
        if (t < 0) break
        if (p.mode == 4 || p.mode == 5) {
            if (t > STATIC_MS) continue
            val layout = measurer.measure(p.text, baseStyle(p, settings.bold, family))
            val x = (width - layout.size.width) / 2f
            val y = if (p.mode == 5) {
                p.lane * laneHeightPx + 6f
            } else {
                height - (p.lane + 1) * laneHeightPx - 6f
            }
            drawStyled(scope, layout, p.color, p.gradient, outline, shadow, Offset(x, y))
            continue
        }
        if (p.durationMs <= 0L || t > p.durationMs) continue
        val progress = t.toFloat() / p.durationMs
        val layout = measurer.measure(p.text, baseStyle(p, settings.bold, family))
        val textW = layout.size.width.toFloat()
        val x = width - progress * (width + textW)
        if (x + textW < 0f || x > width) continue
        val lane = p.lane % laneCount
        drawStyled(scope, layout, p.color, p.gradient, outline, shadow, Offset(x, lane * laneHeightPx + 4f))
    }
}

private fun baseStyle(
    p: PreparedDanmaku,
    bold: Boolean,
    family: FontFamily
): TextStyle = TextStyle(
    color = p.color,
    fontSize = p.fontSizeSp.sp,
    fontWeight = if (bold) FontWeight.Bold else FontWeight.Medium,
    fontFamily = family
)

/**
 * 先描边再填充。两遍用的是同一份排版，也就是同一支画笔，所以每一遍都要写明线条样式和阴影：
 * 不写就会沿用上一遍的，填充画成描边，字就成了空心的。
 */
internal fun drawStyled(
    scope: androidx.compose.ui.graphics.drawscope.DrawScope,
    layout: TextLayoutResult,
    color: Color,
    gradient: Boolean,
    outline: Stroke?,
    shadow: Shadow,
    offset: Offset
) {
    if (outline != null) {
        scope.drawText(
            layout,
            color = Color.Black.copy(alpha = 0.62f * color.alpha),
            topLeft = offset,
            shadow = Shadow.None,
            drawStyle = outline
        )
    }
    if (gradient) scope.drawText(
        layout, Brush.linearGradient(VipGradient, Offset(offset.x, 0f), Offset(offset.x + layout.size.width, 0f)),
        topLeft = offset, alpha = color.alpha, shadow = shadow, drawStyle = Fill
    ) else scope.drawText(layout, color = color, topLeft = offset, shadow = shadow, drawStyle = Fill)
}

/** 大会员渐变彩色。 */
internal val VipGradient = listOf(Color(0xFFFF8FB4), Color(0xFFFFC46B), Color(0xFF7ADBFF))

/** 进度条上的弹幕热力条：按 1% 分桶统计，返回 0..1 的归一化数组。 */
fun danmakuHeat(items: List<DanmakuItem>, durationMs: Long, buckets: Int = 100): FloatArray {
    val out = FloatArray(buckets)
    if (durationMs <= 0L || items.isEmpty()) return out
    for (d in items) {
        val i = ((d.progressMs.toDouble() / durationMs) * buckets).toInt().coerceIn(0, buckets - 1)
        out[i] += 1f
    }
    val max = out.maxOrNull() ?: 0f
    if (max <= 0f) return out
    for (i in out.indices) out[i] = (out[i] / max).coerceIn(0f, 1f)
    return out
}
