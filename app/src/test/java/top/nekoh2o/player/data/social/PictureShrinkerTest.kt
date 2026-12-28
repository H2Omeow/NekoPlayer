package top.nekoh2o.player.data.social

import android.app.Application
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Color
import android.media.ExifInterface
import android.net.Uri
import android.os.Looper
import coil.ImageLoader
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import top.nekoh2o.player.data.attempt
import java.io.File

/** 真的解码、缩放、压缩一遍，看发出去的是不是说好的样子。 */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(manifest = Config.NONE, sdk = [34], application = Application::class)
class PictureShrinkerTest {
    private val app = RuntimeEnvironment.getApplication()

    private fun file(name: String, bitmap: Bitmap, format: Bitmap.CompressFormat) =
        File(app.cacheDir, name).also { out -> out.outputStream().use { bitmap.compress(format, 95, it) } }

    /** Coil 要用主线程，测试就跑在主线程上，不能堵着等。 */
    private fun bytes(file: File): ByteArray {
        val job = CoroutineScope(Dispatchers.Default).async { attempt { PictureShrinker.shrink(app, Uri.fromFile(file), ImageLoader(app)) } }
        val end = System.nanoTime() + 20_000_000_000
        while (!job.isCompleted) {
            check(System.nanoTime() < end) { "处理图片太久" }
            shadowOf(Looper.getMainLooper()).idle()
            Thread.sleep(5)
        }
        return runBlocking { job.await() }.getOrThrow()
    }

    private fun shrink(file: File): Bitmap {
        val bytes = bytes(file)
        assertEquals("JPEG 开头", 0xFF to 0xD8, (bytes[0].toInt() and 0xFF) to (bytes[1].toInt() and 0xFF))
        return BitmapFactory.decodeByteArray(bytes, 0, bytes.size)
    }

    private fun solid(width: Int, height: Int, color: Int) =
        Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply { eraseColor(color) }

    @Test
    fun `大图长边缩到 2048，小图不放大`() {
        val large = shrink(file("large.jpg", solid(3000, 1500, Color.BLUE), Bitmap.CompressFormat.JPEG))
        assertEquals(2048 to 1024, large.width to large.height)
        val small = shrink(file("small.jpg", solid(300, 200, Color.BLUE), Bitmap.CompressFormat.JPEG))
        assertEquals(300 to 200, small.width to small.height)
    }

    @Test
    fun `竖着拍的照片转正`() {
        val photo = file("photo.jpg", solid(400, 200, Color.BLUE), Bitmap.CompressFormat.JPEG)
        ExifInterface(photo.path).apply {
            setAttribute(ExifInterface.TAG_ORIENTATION, ExifInterface.ORIENTATION_ROTATE_90.toString())
            saveAttributes()
        }
        val upright = shrink(photo)
        assertEquals(200 to 400, upright.width to upright.height)
    }

    @Test
    fun `透明的地方铺成白色`() {
        val pixel = shrink(file("clear.png", solid(100, 100, Color.TRANSPARENT), Bitmap.CompressFormat.PNG)).getPixel(50, 50)
        assertTrue(listOf(Color.red(pixel), Color.green(pixel), Color.blue(pixel)).all { it > 250 })
    }

    @Test
    fun `不是图片就说读不出来`() {
        val text = File(app.cacheDir, "a.txt").apply { writeText("不是图片") }
        assertThrows(SocialException::class.java) { bytes(text) }
    }
}
