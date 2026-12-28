package top.nekoh2o.player.playback

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Canvas
import android.view.View
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import top.nekoh2o.player.data.model.LyricAlign
import top.nekoh2o.player.data.model.LyricStyle
import top.nekoh2o.player.data.store.SettingsStore

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class)
class LyricOverlayViewTest {
    private val red = 0xFFFF0000.toInt()
    private val blue = 0xFF0000FF.toInt()
    private val plain = LyricStyle(
        sung = red, sungEnd = null, idle = blue, shadow = 0f, backgroundAlpha = 0f, size = 30f
    )

    private fun draw(style: LyricStyle, text: String, progress: Float, second: String = "", limit: Int = 600): Bitmap {
        val view = LyricOverlayView(RuntimeEnvironment.getApplication())
        view.setLook(style, null, limit)
        view.setLine(text, second, progress)
        val free = View.MeasureSpec.makeMeasureSpec(0, View.MeasureSpec.UNSPECIFIED)
        view.measure(free, free)
        view.layout(0, 0, view.measuredWidth, view.measuredHeight)
        return Bitmap.createBitmap(view.width, view.height, Bitmap.Config.ARGB_8888).also { view.draw(Canvas(it)) }
    }

    /** 某种颜色出现在哪些列（或行）。 */
    private fun Bitmap.columns(color: Int) = (0 until width).filter { x -> (0 until height).any { getPixel(x, it) == color } }
    private fun Bitmap.rows(color: Int) = (0 until height).filter { y -> (0 until width).any { getPixel(it, y) == color } }

    @Test
    fun `唱到一半时左边变色右边没变`() {
        val image = draw(plain, "HHHHHHHH", 0.5f)
        assertTrue(image.columns(red).last() <= image.columns(blue).first())
        assertEquals(emptyList<Int>(), draw(plain, "HHHHHHHH", 0f).columns(red))
        assertEquals(emptyList<Int>(), draw(plain, "HHHHHHHH", 1f).columns(blue))
    }

    @Test
    fun `长句换行后一行一行地唱`() {
        val image = draw(plain, "HHHHH HHHHH HHHHH HHHHH", 0.3f, limit = 260)
        assertTrue("应该换行了", image.height > draw(plain, "H", 0f).height * 1.5)
        assertTrue(image.width <= 260)
        assertTrue("第二行还没唱到", image.rows(red).last() < image.rows(blue).last())
    }

    @Test
    fun `第二行不跟着变色，对齐决定短的那行靠哪边`() {
        fun left(align: LyricAlign) = draw(plain.copy(align = align), "HH", 1f, second = "HHHHHHHHHHHH").columns(red).first()
        assertTrue(left(LyricAlign.LEFT) < left(LyricAlign.CENTER))
        assertTrue(left(LyricAlign.CENTER) < left(LyricAlign.RIGHT))
        assertTrue(draw(plain, "HH", 1f, second = "HHHH").columns(blue).isNotEmpty())
    }

    @Test
    fun `背景、描边都画得出来`() {
        val green = 0xFF00FF00.toInt()
        val image = draw(plain.copy(background = green, backgroundAlpha = 1f, radius = 12f), "HH", 0f)
        assertEquals("圆角外面是透明的", 0, image.getPixel(0, 0) ushr 24)
        assertEquals(green, image.getPixel(image.width / 2, 1))
        assertTrue(draw(plain.copy(stroke = green, strokeWidth = 4f), "HH", 0f).columns(green).isNotEmpty())
    }

    @Test
    fun `外观和位置跟着设置存下来`() {
        val app = RuntimeEnvironment.getApplication()
        val store = SettingsStore(app)
        assertEquals(null, store.floatingLyricPosition)
        store.floatingLyricPosition = -30 to 500
        val style = plain.copy(preset = "")
        store.save(store.load().copy(floatingLyricStyle = style))
        assertEquals(style, SettingsStore(app).load().floatingLyricStyle)
        assertEquals(-30 to 500, SettingsStore(app).floatingLyricPosition)
        store.floatingLyricPosition = null
        assertEquals(null, SettingsStore(app).floatingLyricPosition)
    }
}
