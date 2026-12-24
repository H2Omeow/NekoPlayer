package top.nekoh2o.player.ui.screens.video

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import java.time.Duration
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import org.robolectric.shadows.ShadowChoreographer
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.store.DanmakuSettings

/**
 * 弹幕要是实心字加描边。描边和填充共用一份排版缓存（也就是同一支画笔），
 * 画完描边不把画笔切回填充的话，正文会变成只剩轮廓的空心字。
 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class, qualifiers = "w400dp-h225dp-land-xxhdpi")
class DanmakuRenderTest {

    /** 弹幕层每帧都会请求下一帧；默认的 Choreographer 立即执行回调，主线程会永远空不下来。 */
    @Before
    fun setUp() {
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
    }

    /** 有一段不短于 4 像素的纯白的行数：实心笔画每一行都有，空心字只有上下两条横边有。 */
    private fun solidRows(settings: DanmakuSettings): Int {
        val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()
        val activity = controller.get()
        val item = DanmakuItem(id = 1, progressMs = 1000, mode = 5, fontSize = 36, color = 0xFFFFFF, content = "IIII", weight = 10)
        activity.setContent {
            Box(Modifier.fillMaxSize().background(Color(0xFF2050A0))) {
                DanmakuOverlay(listOf(item), settings, playing = false, positionProvider = { 2000L })
            }
        }
        val looper = shadowOf(Looper.getMainLooper())
        repeat(20) { Thread.sleep(10); looper.idleFor(Duration.ofMillis(32)) }
        val view = activity.window.decorView
        val bitmap = Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888)
        // 连画两帧：第二帧用到的就是第一帧留下的画笔状态
        repeat(2) { view.draw(Canvas(bitmap)) }
        var rows = 0
        val line = IntArray(bitmap.width)
        for (y in 0 until bitmap.height) {
            bitmap.getPixels(line, 0, bitmap.width, 0, y, bitmap.width, 1)
            var run = 0
            var best = 0
            for (p in line) {
                val white = (p shr 16 and 0xFF) > 235 && (p shr 8 and 0xFF) > 235 && (p and 0xFF) > 235
                run = if (white) run + 1 else 0
                if (run > best) best = run
            }
            if (best >= 4) rows++
        }
        controller.pause().stop().destroy()
        repeat(5) { Thread.sleep(10); looper.idleFor(Duration.ofMillis(32)) }
        return rows
    }

    @Test
    fun textIsFilledWithOutline() {
        val outlined = solidRows(DanmakuSettings())
        val plain = solidRows(DanmakuSettings(strokeWidth = 0f))
        println("实心行数：带描边 $outlined，不描边 $plain")
        assertTrue("不描边时应该是实心字，实际只有 $plain 行", plain >= 20)
        assertTrue("带描边时也应该是实心字，实际只有 $outlined 行（不描边 $plain 行）", outlined >= plain * 0.8)
    }
}
