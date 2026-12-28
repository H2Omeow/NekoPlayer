package top.nekoh2o.player.ui.festival

import android.content.Context
import android.os.PowerManager
import android.provider.Settings
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.lerp
import androidx.compose.ui.unit.dp
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin
import top.nekoh2o.player.ui.inSaveMode

private val Gold = Color(0xFFFFC24B)

internal val LanternsWidth = 68.dp

/** 从上边缘垂下来的一大一小两盏灯笼，不会动。 */
@Composable
internal fun Lanterns(modifier: Modifier = Modifier) {
    Canvas(modifier.size(LanternsWidth, 74.dp)) {
        lantern(x = 15.dp.toPx(), rope = 22.dp.toPx(), width = 20.dp.toPx())
        lantern(x = 47.dp.toPx(), rope = 10.dp.toPx(), width = 32.dp.toPx())
    }
}

private fun DrawScope.lantern(x: Float, rope: Float, width: Float) {
    val line = width * 0.05f
    drawLine(Gold, Offset(x, 0f), Offset(x, rope), line)
    val tassel = lamp(x, rope, width)
    for (step in -1..1) drawLine(
        Gold, Offset(x + step * width * 0.09f, tassel), Offset(x + step * width * 0.09f, tassel + width * 0.34f),
        line, StrokeCap.Round
    )
}

/** 过节时代替进度条上的圆点，[center] 是正中间。 */
internal fun DrawScope.lanternThumb(center: Offset, width: Float) {
    lamp(center.x, center.y - width * (0.4f + 0.12f), width)
}

/** 灯身和金色的上下沿，从 [y] 往下画，返回最下面在哪里。 */
private fun DrawScope.lamp(x: Float, y: Float, width: Float): Float {
    val height = width * 0.8f
    val cap = Size(width * 0.42f, width * 0.12f)
    val top = y + cap.height
    val line = width * 0.05f
    drawOval(
        Brush.radialGradient(
            listOf(Color(0xFFFF8A4F), Color(0xFFD9321F)),
            center = Offset(x, top + height / 2), radius = width * 0.6f
        ),
        Offset(x - width / 2, top), Size(width, height)
    )
    for (part in listOf(0.34f, 0.72f)) drawOval(
        Gold.copy(alpha = 0.55f), Offset(x - width * part / 2, top), Size(width * part, height), style = Stroke(line)
    )
    val round = CornerRadius(cap.height / 2)
    drawRoundRect(Gold, Offset(x - cap.width / 2, y), cap, round)
    drawRoundRect(Gold, Offset(x - cap.width / 2, top + height), cap, round)
    return top + height + cap.height
}

/** 一朵烟花：位置按宽高的比例，大小按短边的比例，[start] 是第几秒炸开。 */
internal class Burst(val x: Float, val y: Float, val start: Float, val radius: Float, val color: Color)

/** 一场烟花。[life] 是一朵亮多少秒；同时亮着的加起来不超过 80 条，免得老手机卡。 */
internal class FireworkShow(val rays: Int, val life: Float, val bursts: List<Burst>) {
    val seconds: Float get() = bursts.last().start + life
}

/** 倒计时卡片上放的。 */
internal val CardShow = FireworkShow(16, 1.5f, listOf(
    Burst(0.74f, 0.42f, 0.1f, 0.34f, Gold),
    Burst(0.22f, 0.36f, 0.7f, 0.28f, Color(0xFFFF8A73)),
    Burst(0.50f, 0.58f, 1.3f, 0.32f, Color(0xFFFFE2B0)),
    Burst(0.88f, 0.66f, 1.9f, 0.26f, Color(0xFFFF6B57)),
    Burst(0.12f, 0.70f, 2.4f, 0.26f, Gold),
    Burst(0.64f, 0.34f, 3.0f, 0.36f, Color(0xFFFFE2B0))
))

/** 零点时铺满整个屏幕的，让开中间的字。 */
internal val SkyShow = FireworkShow(20, 1.9f, listOf(
    Burst(0.50f, 0.20f, 0.0f, 0.30f, Gold),
    Burst(0.20f, 0.30f, 0.6f, 0.24f, Color(0xFFFF8A73)),
    Burst(0.80f, 0.26f, 1.3f, 0.26f, Color(0xFFFFE2B0)),
    Burst(0.30f, 0.78f, 2.0f, 0.22f, Color(0xFFFF6B57)),
    Burst(0.74f, 0.74f, 2.7f, 0.24f, Gold),
    Burst(0.36f, 0.18f, 3.4f, 0.28f, Color(0xFFFFE2B0)),
    Burst(0.84f, 0.36f, 4.0f, 0.22f, Color(0xFFFF8A73)),
    Burst(0.16f, 0.24f, 4.6f, 0.24f, Gold),
    Burst(0.60f, 0.16f, 5.2f, 0.32f, Color(0xFFFFE2B0))
))

/** 放一场烟花，放完叫 [onEnd]。 */
@Composable
internal fun Fireworks(show: FireworkShow, modifier: Modifier = Modifier, onEnd: () -> Unit = {}) {
    val end by rememberUpdatedState(onEnd)
    var seconds by remember { mutableFloatStateOf(0f) }
    LaunchedEffect(show) {
        val start = withFrameNanos { it }
        while (seconds < show.seconds) withFrameNanos { seconds = (it - start) / 1e9f }
        end()
    }
    Canvas(modifier) { fireworks(show, seconds) }
}

/** 开了省电，或者系统设置里关掉了动画：不放烟花。 */
internal fun savesPower(context: Context): Boolean =
    (context.getSystemService(Context.POWER_SERVICE) as? PowerManager)?.inSaveMode == true ||
        Settings.Global.getFloat(context.contentResolver, Settings.Global.ANIMATOR_DURATION_SCALE, 1f) == 0f

internal fun DrawScope.fireworks(show: FireworkShow, seconds: Float) {
    val width = (size.minDimension * 0.006f).coerceIn(1.5.dp.toPx(), 4.dp.toPx())
    for (burst in show.bursts) {
        val age = (seconds - burst.start) / show.life
        if (age <= 0f || age >= 1f) continue
        val center = Offset(burst.x * size.width, burst.y * size.height)
        // 先快后慢地散开，越往后越淡，稍微往下掉
        fun reach(part: Float) = 1 - (1 - part.coerceAtLeast(0f)).let { it * it * it }
        val fall = age * age * size.minDimension * 0.08f
        val light = 1 - age * age
        for (ray in 0 until show.rays) {
            // 每朵歪一点，不会都一个样
            val angle = burst.start + 2 * PI.toFloat() * ray / show.rays
            val outer = ray % 2 == 0
            val length = burst.radius * size.minDimension * if (outer) 1.5f else 0.9f
            val color = if (outer) burst.color else lerp(burst.color, Color.White, 0.4f)
            fun at(part: Float) = center + Offset(cos(angle), sin(angle)) * (reach(part) * length) + Offset(0f, fall)
            // 淡淡的长尾巴，加上亮的头
            drawLine(color.copy(alpha = light * 0.35f), at(age - 0.32f), at(age), width, StrokeCap.Round)
            drawLine(color.copy(alpha = light), at(age - 0.1f), at(age), width * 1.4f, StrokeCap.Round)
        }
    }
}
