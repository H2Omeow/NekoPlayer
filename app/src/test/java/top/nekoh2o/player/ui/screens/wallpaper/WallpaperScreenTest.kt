package top.nekoh2o.player.ui.screens.wallpaper

import android.app.Application
import android.content.res.Resources
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import java.io.ByteArrayInputStream
import java.time.Duration
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowChoreographer
import top.nekoh2o.player.data.wallpaper.WallpaperCatalog
import top.nekoh2o.player.data.wallpaper.WallpaperCategory
import top.nekoh2o.player.data.wallpaper.WallpaperChange
import top.nekoh2o.player.data.wallpaper.WallpaperLibrary
import top.nekoh2o.player.data.wallpaper.WallpaperRig
import top.nekoh2o.player.data.wallpaper.site
import top.nekoh2o.player.ui.ScreenReader
import top.nekoh2o.player.ui.theme.NekoTheme

/** 单测里没有打包安卓资源，弹窗要读的读屏文字找不到就给空的。 */
class PlainActivity : ComponentActivity() {
    private val plain by lazy {
        val real = super.getResources()
        @Suppress("DEPRECATION")
        object : Resources(real.assets, real.displayMetrics, real.configuration) {
            override fun getText(id: Int): CharSequence = try {
                super.getText(id)
            } catch (_: NotFoundException) {
                ""
            }
        }
    }

    override fun getResources(): Resources = plain
}

/** 壁纸库页面：像读屏软件那样按名字找按钮、点下去。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class, qualifiers = "zh-rCN-w400dp-h2400dp-port-mdpi")
class WallpaperScreenTest {
    private val rig = WallpaperRig()
    private val messages = mutableListOf<String>()

    private val screen = ScreenReader { step() }
    private lateinit var controller: ActivityController<PlainActivity>

    @Before fun setUp() {
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
        screen.start()
        controller = Robolectric.buildActivity(PlainActivity::class.java).setup()
    }

    @After fun tearDown() {
        controller.pause().stop().destroy()
        repeat(10) { step() }
        screen.stop()
        rig.close()
    }

    private fun step() {
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(50))
        Thread.sleep(5)
    }

    private fun show(onPublicLibrary: (() -> Unit)? = null) {
        controller.get().setContent { NekoTheme { WallpaperScreen(rig.library, messages::add, {}, onPublicLibrary) } }
        repeat(20) { step() }
    }

    private fun sees(text: String) = screen.sees(text)

    private fun waitFor(what: String, check: () -> Boolean) {
        repeat(200) { if (check()) return; step() }
        throw AssertionError("没等到：$what；${rig.library.state.value}")
    }

    /** 同样的字有几处时点最后一处（弹窗在最上面）。 */
    private fun tap(text: String) {
        waitFor(text) { screen.buttons(text).isNotEmpty() }
        screen.click(text, -1)
    }

    private fun fill() {
        rig.remote.catalog = WallpaperCatalog(
            listOf(WallpaperCategory(1, "猫")),
            listOf(site("a").copy(name = "海边"), site("b", category = 1).copy(name = "小猫"), site("c", wide = true).copy(name = "宽图"))
        )
    }

    private fun addOwn() = runBlocking {
        rig.library.importFrom("我的.jpg") { ByteArrayInputStream(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1)) }
    }

    @Test fun sitePicturesAreFilteredByCategoryAndOrientation() {
        fill()
        show()
        waitFor("本站") { sees("海边") && sees("小猫") }
        assertFalse(sees("宽图"))
        tap("猫")
        waitFor("分类") { !sees("海边") && sees("小猫") }
        tap("全部")
        tap("横屏")
        waitFor("横屏") { sees("宽图") && !sees("海边") }
    }

    @Test fun shufflingAndGoingBackToPlain() {
        fill()
        show()
        assertFalse(sees("恢复纯色背景"))
        tap("随机换一张")
        waitFor("换好") { rig.library.shown.value != null && sees("恢复纯色背景") }
        tap("恢复纯色背景")
        waitFor("纯色") { rig.library.shown.value == null }
        assertEquals(listOf(true, false), rig.turns)
    }

    @Test fun rangeAndTimingCanBeChanged() {
        fill()
        show()
        waitFor("本站") { sees("海边") }
        tap("每天")
        waitFor("每天") { rig.library.state.value.change == WallpaperChange.DAILY }
        tap("我的壁纸库")
        waitFor("我的") { sees("还没有壁纸") || rig.library.state.value.range == WallpaperLibrary.MINE }
    }

    @Test fun anEmptyLibraryOffersWaysToGetOneButNotThePublicLibrary() {
        fill()
        show()
        tap("我的壁纸库")
        waitFor("空的") { sees("还没有壁纸") }
        assertTrue(sees("从本机添加"))
        assertFalse(sees("去公开文件库下载"))
        tap("从本站选")
        waitFor("本站") { sees("海边") }
    }

    @Test fun thePublicLibraryEntryIsReady() {
        var opened = 0
        show { opened++ }
        tap("我的壁纸库")
        waitFor("说明") { sees("下载会消耗流量和你的下载额度") }
        tap("去公开文件库下载")
        assertEquals(1, opened)
    }

    @Test fun offlineCanRetry() {
        fill()
        rig.remote.offline = true
        show()
        waitFor("没网") { sees("没有加载出来") }
        rig.remote.offline = false
        tap("重试")
        waitFor("好了") { sees("海边") }
    }

    @Test fun openingOneAndSettingIt() {
        fill()
        show()
        tap("海边")
        tap("设为壁纸")
        waitFor("用上") { rig.library.showing?.id == "site-a" }
        assertEquals(WallpaperChange.OFF, rig.library.state.value.change)
    }

    @Test fun deletingAsksFirst() {
        addOwn()
        show()
        tap("我的壁纸库")
        tap("我的")
        tap("删除")
        waitFor("先问") { sees("确定删除「我的」？只有本机这一份，删了找不回来。") }
        assertEquals(1, rig.library.state.value.mine.size)
        tap("删除")
        waitFor("删掉") { rig.library.state.value.mine.isEmpty() }
    }

    @Test fun sharingOneThatIsNotInTheCloudSaysItTakesSpace() {
        addOwn()
        show()
        tap("我的壁纸库")
        tap("我的")
        tap("分享")
        waitFor("说明") { sees("链接一直有效，可以随时取消分享。") }
        assertFalse(sees("有效期"))
        tap("存到云端并复制链接")
        waitFor("复制") { "分享链接已复制，取消分享前一直有效" in messages }
        assertEquals("f_1", rig.library.state.value.mine.single().fileId)
        assertNull(rig.library.state.value.error)
    }

    @Test fun aSharedOneCanBeCopiedAgainOrCancelled() {
        addOwn()
        runBlocking {
            rig.library.upload(rig.library.state.value.mine.single())
            rig.library.share(rig.library.state.value.mine.single())
        }
        show()
        tap("我的壁纸库")
        tap("我的")
        waitFor("正在分享") { sees("已存到云端，正在分享") }
        tap("复制分享链接")
        waitFor("再复制") { "分享链接已复制，取消分享前一直有效" in messages }
        assertEquals(setOf("w_1"), rig.remote.shares.toSet())
        tap("取消分享")
        waitFor("取消") { "已取消分享，链接失效了" in messages }
        assertTrue(rig.remote.shares.isEmpty())
        waitFor("能再分享") { sees("已存到云端") && screen.buttons("分享").isNotEmpty() }
    }
}
