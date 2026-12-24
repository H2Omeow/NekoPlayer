package top.nekoh2o.player.ui.screens.video

import android.graphics.Rect
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class PictureInPictureTest {
    /** 系统只接受 0.418 到 2.39 之间的比例，超出会直接抛异常。 */
    @Test fun `the window shape stays inside what android accepts`() {
        assertEquals(16f / 9f, windowAspect(null))
        assertEquals(9f / 16f, windowAspect(9f / 16f))
        assertEquals(2.38f, windowAspect(3.2f))
        assertEquals(0.42f, windowAspect(0.3f))
    }

    /** 小窗从画面实际的位置展开，不带黑边。 */
    @Test fun `the picture is centred in its box`() {
        assertEquals(Rect(0, 100, 1600, 1000), pictureRect(Rect(0, 0, 1600, 1100), 16f / 9f))
        assertEquals(Rect(150, 50, 1050, 1650), pictureRect(Rect(0, 50, 1200, 1650), 9f / 16f))
    }
}
