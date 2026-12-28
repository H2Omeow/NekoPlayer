package top.nekoh2o.player.ui.screens.stats

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlin.math.min
import kotlin.math.roundToInt
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 纵轴最高到多少秒：取整的分钟或小时，两格正好也是整的。 */
internal fun niceTop(seconds: Int): Int {
    val steps = intArrayOf(2, 10, 20, 30, 60, 120, 240, 360, 480, 720, 1200, 1800, 2400, 3600, 4800, 7200, 12000)
    val minutes = (seconds + 59) / 60
    return (steps.firstOrNull { it >= minutes } ?: (minutes + 5999) / 6000 * 6000) * 60
}

private fun axisLabel(seconds: Int): String =
    if (seconds < 3600) tr("{count} 分钟", "count" to seconds / 60) else tr("{count} 小时", "count" to seconds / 3600)

/**
 * 柱状图：点一下或者左右划，上面写出是哪一根、多久。
 * [tick] 是下面的字，空的不写；[label] 是选中时的名字。
 */
@Composable
internal fun BarChart(
    values: List<Int>,
    tick: (Int) -> String,
    label: (Int) -> String,
    description: String,
    modifier: Modifier = Modifier,
    chartHeight: Dp = 160.dp
) {
    val colors = MaterialTheme.colorScheme
    val measurer = rememberTextMeasurer()
    val small = MaterialTheme.typography.labelSmall.copy(color = colors.onSurfaceVariant)
    val best = values.indices.maxByOrNull { values[it] } ?: return
    var picked by remember(values) { mutableStateOf<Int?>(null) }
    val shown = picked ?: best
    val top = niceTop(values[best])
    // 左边留出写刻度的地方，不和柱子叠在一起
    val axis = remember(top, small, measurer) { listOf(top / 2, top).map { measurer.measure(axisLabel(it), small) } }
    val space = with(LocalDensity.current) { 6.dp.toPx() }
    val gutter = axis.maxOf { it.size.width } + space
    Column(modifier) {
        Text(
            if (picked == null) tr("最多：{name}，{time}", "name" to label(shown), "time" to statTime(values[shown]))
            else label(shown) + " · " + statTime(values[shown]),
            style = MaterialTheme.typography.bodyMedium, color = if (picked == null) colors.onSurfaceVariant else colors.onSurface
        )
        Canvas(
            Modifier.fillMaxWidth().height(chartHeight)
                .semantics { contentDescription = description }
                .pointerInput(values, gutter) { detectTapGestures { pick(it.x - gutter, size.width - gutter, values.size)?.let { index -> picked = index.takeIf { it != picked } } } }
                .pointerInput(values, gutter) {
                    detectHorizontalDragGestures { change, _ -> pick(change.position.x - gutter, size.width - gutter, values.size)?.let { picked = it } }
                }
        ) {
            val head = 18.dp.toPx()
            val floor = size.height - 20.dp.toPx()
            val hair = 1.dp.toPx()
            for (step in 0..2) {
                val y = floor - (floor - head) * step / 2
                drawLine(colors.outlineVariant, Offset(gutter, y), Offset(size.width, y), hair)
                if (step > 0) {
                    val text = axis[step - 1]
                    drawText(text, topLeft = Offset(gutter - space - text.size.width, y - text.size.height / 2))
                }
            }
            val slot = (size.width - gutter) / values.size
            val width = min(slot - 2.dp.toPx(), 24.dp.toPx()).coerceAtLeast(1f)
            val radius = min(4.dp.toPx(), width / 2)
            values.forEachIndexed { index, value ->
                val left = gutter + slot * index + (slot - width) / 2
                if (value > 0) {
                    val high = ((floor - head) * value / top).coerceAtLeast(2.dp.toPx())
                    val round = CornerRadius(min(radius, high))
                    val bar = Path().apply {
                        addRoundRect(RoundRect(Rect(Offset(left, floor - high), Size(width, high)), round, round, CornerRadius.Zero, CornerRadius.Zero))
                    }
                    drawPath(bar, if (index == shown) colors.primary else colors.primary.copy(alpha = 0.55f))
                }
                val name = tick(index)
                if (name.isNotEmpty()) {
                    val text = measurer.measure(name, small)
                    drawText(text, topLeft = Offset((left + width / 2 - text.size.width / 2).coerceIn(0f, (size.width - text.size.width).coerceAtLeast(0f)), floor + 4.dp.toPx()))
                }
            }
        }
    }
}

private fun pick(x: Float, width: Float, count: Int): Int? =
    if (count == 0 || width <= 0) null else (x / width * count).toInt().coerceIn(0, count - 1)

/** 一条细细的比例：满格是第一名。 */
@Composable
internal fun ShareBar(part: Float, modifier: Modifier = Modifier) {
    val color = MaterialTheme.colorScheme.primary
    Canvas(modifier.fillMaxWidth().height(4.dp)) {
        val round = CornerRadius(size.height / 2)
        drawRoundRect(color.copy(alpha = 0.16f), cornerRadius = round)
        drawRoundRect(color, size = Size((size.width * part.coerceIn(0f, 1f)).coerceAtLeast(size.height), size.height), cornerRadius = round)
    }
}

internal fun percent(part: Double): String = "${(part * 100).roundToInt()}%"
