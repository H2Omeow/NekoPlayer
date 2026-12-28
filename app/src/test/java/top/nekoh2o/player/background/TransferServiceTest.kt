package top.nekoh2o.player.background

import android.app.Application
import android.app.Notification
import android.os.Looper
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import top.nekoh2o.player.AppVisibility
import java.util.concurrent.TimeUnit

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28], application = Application::class)
class TransferServiceTest {
    private val app = RuntimeEnvironment.getApplication()
    private var now = emptyList<Transfer>()

    init {
        TransferService.transfers = { now }
        AppVisibility.onStop()
    }

    @After
    fun tearDown() {
        TransferService.transfers = ::activeTransfers
        AppVisibility.onStop()
    }

    private fun wait(seconds: Int) = shadowOf(Looper.getMainLooper()).idleFor(seconds.toLong(), TimeUnit.SECONDS)
    private val Notification.title get() = extras.getString(Notification.EXTRA_TITLE)
    private val Notification.percent get() = extras.getInt(Notification.EXTRA_PROGRESS)

    @Test
    fun `没东西在传就不出现`() {
        TransferService.startIfNeeded(app)
        assertNull(shadowOf(app).nextStartedService)
        now = listOf(Transfer("歌", 0f))
        TransferService.startIfNeeded(app)
        assertEquals(TransferService::class.java.name, shadowOf(app).nextStartedService.component?.className)
    }

    @Test
    fun `显示进度，两首之间空一下不消失，传完才收走`() {
        now = listOf(Transfer("第一首", 0.25f))
        val service = Robolectric.buildService(TransferService::class.java).create().get()
        val shadow = shadowOf(service)
        assertEquals("第一首" to 25, shadow.lastForegroundNotification.run { title to percent })
        now = listOf(Transfer("第一首", 0.5f), Transfer("视频", 0f))
        wait(1)
        assertEquals(25, shadow.lastForegroundNotification.percent)
        assertTrue(shadow.lastForegroundNotification.title!!.contains("2"))
        now = listOf(Transfer("不知道多大", null))
        wait(1)
        assertTrue(shadow.lastForegroundNotification.extras.getBoolean(Notification.EXTRA_PROGRESS_INDETERMINATE))
        now = emptyList()
        wait(5)
        assertFalse(shadow.isStoppedBySelf)
        now = listOf(Transfer("第二首", 0f))
        wait(8)
        assertFalse(shadow.isStoppedBySelf)
        now = emptyList()
        wait(11)
        assertTrue(shadow.isStoppedBySelf)
    }

    @Test
    fun `回到软件里就收走`() {
        now = listOf(Transfer("歌", 0.1f))
        val service = Robolectric.buildService(TransferService::class.java).create().get()
        AppVisibility.onStart()
        wait(1)
        assertTrue(shadowOf(service).isStoppedBySelf)
    }
}
