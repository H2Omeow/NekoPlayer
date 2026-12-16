package top.nekoh2o.player.ui.screens.video

import android.app.Application
import android.graphics.Canvas
import android.os.Looper
import android.os.SystemClock
import android.view.MotionEvent
import android.view.View
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.State
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.snapshots.Snapshot
import androidx.compose.ui.Modifier
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.layout.positionInRoot
import androidx.compose.ui.unit.dp
import java.time.Duration
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config

/** 用真实触摸事件驱动视频页的手势和滚动。mdpi 下 1dp = 1px，方便直接写坐标。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class, qualifiers = "w400dp-h800dp-port-mdpi")
class VideoPageTouchTest {
    private val controller: ActivityController<ComponentActivity> =
        Robolectric.buildActivity(ComponentActivity::class.java).setup()
    private val activity = controller.get()
    private var downAt = 0L

    @After
    fun tearDown() {
        controller.pause().stop().destroy()
        // 把主线程上剩余的任务跑完：Compose 的调度器是全局单例，带着没执行的任务进入下一个用例会卡住
        advance(200)
    }

    /** 主线程用虚拟时钟，Compose 手势里的超时用真实时钟，两个一起往前走。 */
    private fun advance(millis: Long) {
        val looper = shadowOf(Looper.getMainLooper())
        var left = millis
        while (left > 0) {
            val step = minOf(left, 16L)
            Thread.sleep(step)
            looper.idleFor(Duration.ofMillis(step))
            left -= step
        }
    }

    private fun touch(action: Int, x: Float, y: Float) {
        val now = SystemClock.uptimeMillis()
        if (action == MotionEvent.ACTION_DOWN) downAt = now
        val event = MotionEvent.obtain(downAt, now, action, x, y, 0)
        // 直接发给内容区，坐标从内容左上角算起，不用管标题栏和状态栏占了多高
        activity.findViewById<View>(android.R.id.content).dispatchTouchEvent(event)
        event.recycle()
        advance(16)
    }

    private fun down(x: Float, y: Float) = touch(MotionEvent.ACTION_DOWN, x, y)
    private fun up(x: Float, y: Float) = touch(MotionEvent.ACTION_UP, x, y)

    private fun move(x: Float, fromY: Float, toY: Float, steps: Int = 10) {
        for (i in 1..steps) touch(MotionEvent.ACTION_MOVE, x, fromY + (toY - fromY) * i / steps)
    }

    // ==================== 画面手势 ====================

    private val events = mutableListOf<String>()

    private fun showGestures(dragEnabled: Boolean = true) {
        activity.setContent {
            Box(
                Modifier.fillMaxWidth().height(225.dp).pointerInput(Unit) {
                    detectVideoGestures(
                        longPressMillis = 420,
                        boostEnabled = { true },
                        dragEnabled = { dragEnabled },
                        onTap = { events += "单击" },
                        onDoubleTap = { events += "双击" },
                        onBoostStart = { events += "倍速开始" },
                        onBoostEnd = { events += "倍速结束" },
                        onDragStart = { events += "调节开始" },
                        onDrag = { if (events.last() != "调节") events += "调节" },
                        onDragEnd = { events += "调节结束" }
                    )
                }
            )
        }
        advance(100)
    }

    @Test
    fun slidingDuringLongPressKeepsBoostAndNeverAdjustsBrightnessOrVolume() {
        showGestures()
        down(100f, 100f)
        advance(500)
        assertEquals(listOf("倍速开始"), events)
        move(100f, 100f, 20f)
        move(100f, 20f, 200f)
        // 滑出画面也不中断，直到抬手
        move(100f, 200f, 400f)
        assertEquals(listOf("倍速开始"), events)
        up(100f, 400f)
        advance(500)
        assertEquals(listOf("倍速开始", "倍速结束"), events)
    }

    @Test
    fun quickVerticalSwipeStillAdjusts() {
        showGestures()
        down(100f, 180f)
        move(100f, 180f, 60f)
        // 调节途中停住不动，也不会变成长按倍速
        advance(800)
        up(100f, 60f)
        advance(500)
        assertEquals(listOf("调节开始", "调节", "调节结束"), events)
    }

    @Test
    fun tapAndDoubleTapAreDistinguished() {
        showGestures()
        down(100f, 100f); up(100f, 100f)
        advance(500)
        assertEquals(listOf("单击"), events)
        events.clear()
        down(100f, 100f); up(100f, 100f)
        advance(60)
        down(100f, 100f); up(100f, 100f)
        advance(500)
        assertEquals(listOf("双击"), events)
    }

    @Test
    fun swipeDoesNothingWhileCollapsing() {
        showGestures(dragEnabled = false)
        down(100f, 180f)
        move(100f, 180f, 60f)
        up(100f, 60f)
        advance(500)
        assertEquals(emptyList<String>(), events)
    }

    // ==================== 固定与收起 ====================

    private val collapse = PlayerCollapseState()
    private val list = LazyListState()
    /** 看得见的播放器高度，也就是标签行的位置。 */
    private var playerHeight = 0
    private val surfaceHeights = mutableSetOf<Int>()

    @Composable
    private fun Tabs() = Box(Modifier.fillMaxSize().onGloballyPositioned { playerHeight = it.positionInRoot().y.toInt() })

    private fun showPage(paused: Boolean) {
        activity.setContent {
            CollapsingPlayerLayout(
                state = collapse,
                collapsible = paused,
                fullscreen = false,
                player = { Box(Modifier.fillMaxSize().onSizeChanged { surfaceHeights += it.height }) },
                tabs = { Tabs() },
                details = {}
            ) { _, padding ->
                LazyColumn(Modifier.fillMaxSize(), list, padding) {
                    items(60) { i ->
                        Box(Modifier.fillMaxWidth().height(80.dp).clickable { clicked += i })
                    }
                }
            }
        }
        advance(100)
        assertEquals(225, playerHeight)
    }

    private val clicked = mutableListOf<Int>()

    private fun swipe(fromY: Float, toY: Float) {
        down(200f, fromY)
        move(200f, fromY, toY)
        // 停一下再抬手，避免带出惯性滚动
        advance(200)
        up(200f, toY)
        advance(300)
    }

    @Test
    fun playerStaysFixedWhilePlaying() {
        showPage(paused = false)
        swipe(700f, 300f)
        assertEquals(225, playerHeight)
        assertTrue("内容应该滚动了", list.firstVisibleItemIndex > 0)
    }

    @Test
    fun pausedPlayerShrinksGraduallyToContinueBar() {
        showPage(paused = true)
        swipe(700f, 600f)
        // 手指上移 100，播放器就该收起 100（减去系统判定为滑动之前的一小段）
        assertTrue("应该只收起一部分，实际高度 $playerHeight", playerHeight in 125..145)
        assertEquals("收起完之前内容不动", 0, list.firstVisibleItemIndex)
        swipe(700f, 300f)
        assertEquals(48, playerHeight)
        assertEquals(1f, collapse.fraction, 0.001f)
        assertTrue("收起完之后内容继续滚动", list.firstVisibleItemIndex > 0)
        assertEquals("画面自己的尺寸一直不变", setOf(225), surfaceHeights)
    }

    @Test
    fun pullingDownAtTopExpandsAgain() {
        showPage(paused = true)
        swipe(700f, 480f)
        assertEquals(48, playerHeight)
        swipe(300f, 750f)
        assertEquals(225, playerHeight)
        assertEquals(0f, collapse.fraction, 0.001f)
    }

    @Test
    fun resumingPlaybackExpandsPlayerAgain() {
        showPage(paused = true)
        swipe(700f, 300f)
        assertEquals(48, playerHeight)
        val paused = mutableStateOf(true)
        showPlayable(paused)
        paused.value = false
        Snapshot.sendApplyNotifications()
        advance(600)
        // 测试环境不会自己绘制，而 Compose 把这类重新布局留到绘制时才做
        activity.window.decorView.draw(Canvas())
        assertEquals(225, playerHeight)
    }

    private fun showPlayable(paused: State<Boolean>) {
        activity.setContent {
            CollapsingPlayerLayout(
                state = collapse,
                collapsible = paused.value,
                fullscreen = false,
                player = { Box(Modifier.fillMaxSize().onSizeChanged { surfaceHeights += it.height }) },
                tabs = { Tabs() },
                details = {}
            ) { _, padding -> LazyColumn(Modifier.fillMaxSize(), list, padding) { items(60) { Box(Modifier.height(80.dp)) } } }
        }
        advance(100)
        assertEquals("还在暂停时保持收起", 48, playerHeight)
    }

    @Test
    fun tabsRowBlocksTouchesToContentBelow() {
        showPage(paused = true)
        // 内容滚动后会有列表项压在标签行和播放器下面，点那里不能误点到列表
        swipe(700f, 300f)
        down(200f, 70f); up(200f, 70f)
        advance(400)
        assertEquals(emptyList<Int>(), clicked)
        down(200f, 400f); up(200f, 400f)
        advance(400)
        assertEquals(1, clicked.size)
    }

    // ==================== 进度条 ====================

    private val seeks = mutableListOf<Long>()
    private val previews = mutableListOf<Long?>()

    private fun showSeekBar(durationMs: Long) {
        activity.setContent {
            VideoSeekBar(0L, 0L, durationMs, { previews += it }, { seeks += it }, Modifier.width(216.dp))
        }
        advance(100)
    }

    @Test
    fun seekBarSeeksOnceOnRelease() {
        // 圆点半径 8，宽 216，有效长度正好 200
        showSeekBar(200_000)
        down(58f, 18f)
        for (i in 1..10) touch(MotionEvent.ACTION_MOVE, 58f + i * 10f, 18f)
        assertEquals("拖动途中只预览，不跳转", emptyList<Long>(), seeks)
        assertEquals(150_000L, previews.last())
        up(158f, 18f)
        assertEquals(listOf(150_000L), seeks)
        assertEquals(null, previews.last())
    }

    @Test
    fun seekBarTapSeeksAndUnknownDurationIsIgnored() {
        showSeekBar(200_000)
        down(108f, 18f); up(108f, 18f)
        assertEquals(listOf(100_000L), seeks)
        seeks.clear()
        showSeekBar(0)
        down(108f, 18f); up(108f, 18f)
        assertEquals(emptyList<Long>(), seeks)
    }

    @Test
    fun cancelledDragDoesNotSeek() {
        showSeekBar(200_000)
        down(58f, 18f)
        touch(MotionEvent.ACTION_MOVE, 120f, 18f)
        touch(MotionEvent.ACTION_CANCEL, 120f, 18f)
        assertEquals(emptyList<Long>(), seeks)
        assertEquals(null, previews.last())
    }

    @Test
    fun smallerPageNeverLeavesPlayerOverCollapsed() {
        collapse.enabled = true
        collapse.updateRange(177f)
        collapse.connection.onPreScroll(
            androidx.compose.ui.geometry.Offset(0f, -500f),
            androidx.compose.ui.input.nestedscroll.NestedScrollSource.UserInput
        )
        assertEquals(177f, collapse.collapsedPx, 0.001f)
        collapse.updateRange(90f)
        assertEquals(90f, collapse.collapsedPx, 0.001f)
        assertEquals(1f, collapse.fraction, 0.001f)
    }
}
