package top.nekoh2o.player.ui.screens.video.live

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameMillis
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.channels.Channel
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.store.DanmakuSettings
import top.nekoh2o.player.ui.screens.video.drawStyled

// 字号和快慢跟点播的弹幕一样
private const val BASE_SP = 15f
private const val SCROLL_MS = 9000L
private const val STATIC_MS = 4200L

/**
 * 弹幕走哪一行。和点播不同，这里不知道后面还有什么，只能来一条排一条：
 * 前一条整个进了画面、后一条又追不上它，就能走同一行。
 */
internal class LiveDanmakuLanes(private val count: Int, private val width: Float, private val scrollMs: Long, private val gap: Float) {
    private class Tail(val start: Long, val width: Float)

    private val scrolling = arrayOfNulls<Tail>(count)
    private val topUntil = LongArray(count)
    private val bottomUntil = LongArray(count)

    /** 滚动弹幕能走的那一行，都占着时返回 -1。 */
    fun scroll(now: Long, textWidth: Float): Int {
        for (lane in 0 until count) {
            val before = scrolling[lane]
            if (before != null) {
                val elapsed = now - before.start
                val entered = elapsed * (width + before.width) / scrollMs >= before.width + gap
                // 新的一条到达左边时，前一条得已经走完
                val reachesLeft = scrollMs * width / (width + textWidth)
                if (!entered || elapsed + reachesLeft < scrollMs) continue
            }
            scrolling[lane] = Tail(now, textWidth)
            return lane
        }
        return -1
    }

    fun fixed(now: Long, bottom: Boolean): Int {
        val until = if (bottom) bottomUntil else topUntil
        val lane = until.indexOfFirst { it <= now }
        if (lane >= 0) until[lane] = now + STATIC_MS
        return lane
    }
}

private class Flying(val layout: TextLayoutResult, val color: Color, val mode: Int, val lane: Int, val start: Long)

/** 直播弹幕：来一条飞一条。没有弹幕时不刷新画面。 */
@Composable
fun LiveDanmakuOverlay(queue: LiveDanmakuQueue, settings: DanmakuSettings, modifier: Modifier = Modifier) {
    if (!settings.enabled) return
    val measurer = rememberTextMeasurer(cacheSize = 0)
    var size by remember { mutableStateOf(IntSize.Zero) }
    val frame = remember { mutableLongStateOf(0L) }
    val flying = remember { ArrayList<Flying>() }
    val density = LocalDensity.current
    val scale = settings.fontScale.coerceIn(0.6f, 2f)
    val laneHeight = with(density) { BASE_SP.sp.toPx() * 1.62f * scale }
    val scrollMs = (SCROLL_MS / settings.speed.coerceIn(0.4f, 2.5f)).toLong()
    val laneCount = (size.height * settings.area.coerceIn(0.25f, 1f) / laneHeight).toInt().coerceIn(1, 24)
    val lanes = remember(size, laneCount, scrollMs) {
        // 尺寸变了，原来排好的位置就不对了
        flying.clear()
        LiveDanmakuLanes(laneCount, size.width.toFloat(), scrollMs, with(density) { 16.dp.toPx() })
    }
    val family = when (settings.fontFamily) {
        "serif" -> FontFamily.Serif
        "mono" -> FontFamily.Monospace
        else -> FontFamily.Default
    }

    fun launchOne(item: DanmakuItem, now: Long): Boolean {
        val text = item.content.replace('\n', ' ').take(120)
        val layout = measurer.measure(
            AnnotatedString(text),
            TextStyle(
                fontSize = (BASE_SP * scale * if (item.fontSize < 25) 0.8f else if (item.fontSize > 30) 1.35f else 1f).sp,
                fontWeight = if (settings.bold) FontWeight.Bold else FontWeight.Medium,
                fontFamily = family
            ),
            softWrap = false, maxLines = 1
        )
        val lane = when (item.mode) {
            4, 5 -> lanes.fixed(now, bottom = item.mode == 4)
            else -> lanes.scroll(now, layout.size.width.toFloat())
        }
        if (lane < 0) return false
        val color = Color(0xFF000000.toInt() or item.color).copy(alpha = settings.opacity.coerceIn(0.1f, 1f))
        flying += Flying(layout, color, item.mode, lane, now)
        return true
    }

    val wake = remember { Channel<Unit>(Channel.CONFLATED) }
    DisposableEffect(queue) {
        queue.active = true
        queue.onArrive = { wake.trySend(Unit) }
        onDispose { queue.active = false; queue.onArrive = {}; queue.clear() }
    }
    LaunchedEffect(queue, lanes, settings) {
        while (true) {
            if (size.width == 0 || flying.isEmpty() && queue.peek() == null) wake.receive()
            withFrameMillis { now ->
                flying.removeAll { now - it.start > if (it.mode == 4 || it.mode == 5) STATIC_MS else scrollMs }
                // 一帧最多排几条，突然来一大批也不会卡这一帧
                var room = 3
                while (room-- > 0 && size.width > 0 && flying.size < settings.density.coerceIn(20, 400)) {
                    val next = queue.peek() ?: break
                    if (!launchOne(next, now)) {
                        // 现在没有空行。等太久的不要了，不然画面上全是很早以前的话
                        if (android.os.SystemClock.elapsedRealtime() - next.progressMs > 2_000) queue.take()
                        break
                    }
                    queue.take()
                }
                frame.longValue = now
            }
        }
    }

    Canvas(modifier.fillMaxSize().onSizeChanged { size = it }) {
        val now = frame.longValue
        val strokePx = settings.strokeWidth.coerceIn(0f, 6f).dp.toPx() * 2f
        val outline = if (strokePx > 0.2f) Stroke(strokePx, join = StrokeJoin.Round) else null
        val shadow = if (settings.shadow) Shadow(Color.Black.copy(alpha = 0.9f), Offset(0f, 1.5f), 3f) else Shadow.None
        for (item in flying) {
            val width = item.layout.size.width.toFloat()
            val at = when (item.mode) {
                5 -> Offset((this.size.width - width) / 2f, item.lane * laneHeight + 6f)
                4 -> Offset((this.size.width - width) / 2f, this.size.height - (item.lane + 1) * laneHeight - 6f)
                else -> Offset(this.size.width - (now - item.start) / scrollMs.toFloat() * (this.size.width + width), item.lane * laneHeight + 4f)
            }
            drawStyled(this, item.layout, item.color, gradient = false, outline, shadow, at)
        }
    }
}
