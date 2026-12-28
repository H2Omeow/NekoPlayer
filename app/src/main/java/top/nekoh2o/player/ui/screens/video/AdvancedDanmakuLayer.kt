package top.nekoh2o.player.ui.screens.video

import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Fill
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.withTransform
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.sp
import top.nekoh2o.player.data.bilibili.AdvancedDanmaku
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.bilibili.DanmakuStage
import top.nekoh2o.player.data.store.DanmakuSettings
import kotlin.math.cos

/** 同一时刻最多画这么多条高级弹幕，防止有人用几千条拼画把手机拖慢。 */
private const val MAX_AT_ONCE = 150

/** 解析好的高级弹幕，播放和编辑预览共用。 */
internal class PreparedAdvanced(val progressMs: Long, val body: AdvancedDanmaku, val color: Color, val fontSize: Int) {
    val text = AnnotatedString(body.text)
}

internal fun prepareAdvanced(items: List<DanmakuItem>, settings: DanmakuSettings): List<PreparedAdvanced> {
    if (!settings.showAdvanced) return emptyList()
    val alpha = settings.opacity.coerceIn(0.1f, 1f)
    return items.filter { it.mode == AdvancedDanmaku.MODE }.mapNotNull { item ->
        val body = AdvancedDanmaku.parse(item.content) ?: return@mapNotNull null
        PreparedAdvanced(item.progressMs, body, Color(0xFF000000.toInt() or item.color).copy(alpha = alpha), item.fontSize)
    }.sortedBy { it.progressMs }
}

/** 画 [now] 这一刻该看见的高级弹幕。 */
internal fun DrawScope.drawAdvanced(measurer: TextMeasurer, items: List<PreparedAdvanced>, now: Long) {
    if (items.isEmpty()) return
    val stage = DanmakuStage(size.width, size.height)
    val first = items.binarySearchBy(now - AdvancedDanmaku.MAX_LIFE_MS) { it.progressMs }.let { if (it < 0) -it - 1 else it }
    var drawn = 0
    for (i in first until items.size) {
        val age = now - items[i].progressMs
        if (age < 0 || drawn >= MAX_AT_ONCE) break
        if (age > items[i].body.lifeMs) continue
        drawAdvancedAt(measurer, items[i], stage, age)
        drawn++
    }
}

internal fun DrawScope.drawAdvancedAt(measurer: TextMeasurer, item: PreparedAdvanced, stage: DanmakuStage, age: Long) {
    val body = item.body
    val alpha = body.alphaAt(age) * item.color.alpha
    if (alpha <= 0.004f) return
    val at = body.positionAt(age)
    val layout = measurer.measure(item.text, advancedStyle(item, stage.scale / density / fontScale), softWrap = false, constraints = Constraints())
    val origin = Offset(stage.x(at.x), stage.y(at.y))
    withTransform({
        translate(origin.x, origin.y)
        if (body.rotateZ != 0f) rotate(body.rotateZ, Offset.Zero)
        // 绕竖轴转只影响宽度；转过 90 度就是背面的反字
        if (body.rotateY != 0f) scale(cos(Math.toRadians(body.rotateY.toDouble())).toFloat(), 1f, Offset.Zero)
    }) {
        if (body.outline) drawText(
            layout, color = outlineOf(item.color).copy(alpha = 0.7f * alpha), shadow = Shadow.None,
            drawStyle = Stroke(maxOf(1.5f, 2.4f * stage.scale), join = StrokeJoin.Round)
        )
        drawText(layout, color = item.color.copy(alpha = alpha), shadow = Shadow.None, drawStyle = Fill)
    }
}

/** 字号是按舞台的像素写的，换成 sp 时把系统字号抵掉。 */
private fun advancedStyle(item: PreparedAdvanced, scale: Float) = TextStyle(
    color = Color.White,
    fontSize = (item.fontSize.coerceIn(8, 128) * scale).sp,
    fontWeight = FontWeight.Bold,
    fontFamily = when {
        listOf("宋", "Song", "SimSun", "Serif", "明").any { item.body.font.contains(it, ignoreCase = true) } -> FontFamily.Serif
        listOf("Mono", "Consolas", "Courier").any { item.body.font.contains(it, ignoreCase = true) } -> FontFamily.Monospace
        else -> FontFamily.Default
    }
)

/** 黑字配白边，别的配黑边。 */
private fun outlineOf(color: Color): Color = if (color.red + color.green + color.blue < 0.3f) Color.White else Color.Black
