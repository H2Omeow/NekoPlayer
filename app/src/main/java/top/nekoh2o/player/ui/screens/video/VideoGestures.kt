package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.changedToUp
import androidx.compose.ui.input.pointer.positionChange
import androidx.compose.ui.input.pointer.positionChangeIgnoreConsumed
import kotlin.math.abs

/** 一次按下最后算什么：抬手、长按、上下滑动，或者作废。 */
private enum class PressResult { UP, LONG_PRESS, DRAG, CANCEL }

/**
 * 视频画面上的全部手势：单击、双击、长按倍速、上下滑动调亮度/音量。
 *
 * 放在同一个识别器里是为了让它们互斥。分成两个识别器时，长按倍速期间手指稍微滑动，
 * 滑动那边就会抢走触摸：倍速中断，亮度或音量也跟着变。现在一旦进入长按，直到抬手都只算长按，
 * 手指怎么滑、滑出画面都不影响。
 */
internal suspend fun PointerInputScope.detectVideoGestures(
    longPressMillis: Long,
    boostEnabled: () -> Boolean,
    dragEnabled: () -> Boolean,
    onTap: () -> Unit,
    onDoubleTap: (Offset) -> Unit,
    onBoostStart: () -> Unit,
    onBoostEnd: () -> Unit,
    onDragStart: (Offset) -> Unit,
    onDrag: (Float) -> Unit,
    onDragEnd: () -> Unit
) = awaitEachGesture {
    var down = awaitFirstDown()
    var secondTap = false
    while (true) {
        down.consume()
        when (awaitPress(down, if (boostEnabled()) longPressMillis else null, dragEnabled)) {
            PressResult.UP -> {
                if (secondTap) {
                    onDoubleTap(down.position)
                    return@awaitEachGesture
                }
                val next = withTimeoutOrNull(viewConfiguration.doubleTapTimeoutMillis) { awaitFirstDown() }
                if (next == null) {
                    onTap()
                    return@awaitEachGesture
                }
                secondTap = true
                down = next
            }
            PressResult.LONG_PRESS -> {
                onBoostStart()
                try {
                    do {
                        val event = awaitPointerEvent()
                        event.changes.forEach { it.consume() }
                    } while (event.changes.any { it.id == down.id && it.pressed })
                } finally {
                    onBoostEnd()
                }
                return@awaitEachGesture
            }
            PressResult.DRAG -> {
                onDragStart(down.position)
                try {
                    while (true) {
                        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                        if (!change.pressed) break
                        onDrag(change.positionChangeIgnoreConsumed().y)
                        change.consume()
                    }
                } finally {
                    onDragEnd()
                }
                return@awaitEachGesture
            }
            PressResult.CANCEL -> return@awaitEachGesture
        }
    }
}

private suspend fun AwaitPointerEventScope.awaitPress(
    down: PointerInputChange,
    longPressMillis: Long?,
    dragEnabled: () -> Boolean
): PressResult {
    if (longPressMillis == null) return trackPress(down, dragEnabled)
    return withTimeoutOrNull(longPressMillis) { trackPress(down, dragEnabled) } ?: PressResult.LONG_PRESS
}

private suspend fun AwaitPointerEventScope.trackPress(
    down: PointerInputChange,
    dragEnabled: () -> Boolean
): PressResult {
    var moved = Offset.Zero
    while (true) {
        val change = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: return PressResult.CANCEL
        if (change.isConsumed) return PressResult.CANCEL
        if (change.changedToUp()) {
            change.consume()
            return PressResult.UP
        }
        moved += change.positionChange()
        if (abs(moved.y) > viewConfiguration.touchSlop && abs(moved.y) > abs(moved.x)) {
            change.consume()
            return if (dragEnabled()) PressResult.DRAG else PressResult.CANCEL
        }
    }
}
