package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.height
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.ProgressBarRangeInfo
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.progressBarRangeInfo
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.setProgress
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.bilibili.BiliChapter
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.festival.lanternThumb
import top.nekoh2o.player.ui.theme.LocalFestive

private val ThumbRadius = 8.dp

/**
 * 播放进度条：一条细线加小圆点，尽量不挡画面；可触摸的高度比看到的大得多。
 *
 * 按住和拖动时只通过 [onPreview] 预览时间，松手才 [onSeek]。在线视频每跳一次都要重新缓冲，边拖边跳会一直转圈。
 */
@Composable
internal fun VideoSeekBar(
    positionMs: Long,
    bufferedMs: Long,
    durationMs: Long,
    /** 正在拖到的时间；松手或取消后为 null。 */
    onPreview: (Long?) -> Unit,
    onSeek: (Long) -> Unit,
    modifier: Modifier = Modifier,
    /** 章节之间断开一点。 */
    chapters: List<BiliChapter> = emptyList()
) {
    val accent = MaterialTheme.colorScheme.primary
    val festive = LocalFestive.current
    val label = tr("播放进度")
    var dragging by remember { mutableStateOf(false) }
    val duration by rememberUpdatedState(durationMs)
    val preview by rememberUpdatedState(onPreview)
    val seek by rememberUpdatedState(onSeek)

    Canvas(
        modifier
            .height(36.dp)
            .semantics {
                contentDescription = label
                if (durationMs > 0L) {
                    progressBarRangeInfo = ProgressBarRangeInfo(
                        positionMs.coerceIn(0L, durationMs).toFloat(), 0f..durationMs.toFloat()
                    )
                    setProgress { target ->
                        seek(target.toLong().coerceIn(0L, durationMs))
                        true
                    }
                }
            }
            .pointerInput(Unit) {
                awaitEachGesture {
                    val down = awaitFirstDown()
                    val total = duration
                    if (total <= 0L) return@awaitEachGesture
                    down.consume()
                    val inset = ThumbRadius.toPx()
                    fun timeAt(x: Float): Long {
                        val span = (size.width - inset * 2).coerceAtLeast(1f)
                        return (((x - inset) / span).coerceIn(0f, 1f) * total).toLong()
                    }
                    var target = timeAt(down.position.x)
                    dragging = true
                    preview(target)
                    try {
                        while (true) {
                            val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                            if (!change.pressed) {
                                // 手势被系统取消时，收到的「抬手」是已经消费过的，不能当成松手跳转
                                if (!change.isConsumed) {
                                    change.consume()
                                    seek(target)
                                }
                                break
                            }
                            target = timeAt(change.position.x)
                            preview(target)
                            change.consume()
                        }
                    } finally {
                        dragging = false
                        preview(null)
                    }
                }
            }
    ) {
        val inset = ThumbRadius.toPx()
        val y = size.height / 2f
        val span = (size.width - inset * 2).coerceAtLeast(0f)
        fun x(ms: Long): Float =
            if (durationMs <= 0L) inset else inset + span * (ms.toFloat() / durationMs).coerceIn(0f, 1f)
        val gap = 1.dp.toPx()
        val cuts = if (durationMs > 0L) chapters.drop(1).map { x(it.startMs) } else emptyList()
        fun line(color: Color, to: Float) {
            var from = inset
            for (cut in cuts + (inset + span + gap)) {
                val end = minOf(cut - gap, to)
                if (end > from) {
                    drawLine(color, Offset(from, y), Offset(end, y), 3.dp.toPx(), if (cuts.isEmpty()) StrokeCap.Round else StrokeCap.Butt)
                }
                from = maxOf(from, cut + gap)
            }
        }

        line(Color.White.copy(alpha = 0.28f), inset + span)
        if (durationMs > 0L) {
            line(Color.White.copy(alpha = 0.4f), x(bufferedMs))
            line(accent, x(positionMs))
            val thumb = Offset(x(positionMs), y)
            if (festive) lanternThumb(thumb, (if (dragging) 21 else 17).dp.toPx())
            else drawCircle(Color.White, if (dragging) inset else inset * 0.7f, thumb)
        }
    }
}
