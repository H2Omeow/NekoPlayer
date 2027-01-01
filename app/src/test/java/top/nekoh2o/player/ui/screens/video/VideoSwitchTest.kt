package top.nekoh2o.player.ui.screens.video

import android.app.Application
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.time.Duration
import okhttp3.mockwebserver.MockResponse
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.bilibili.BiliAccount
import top.nekoh2o.player.data.bilibili.FakeBiliServer
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.store.VideoSettings
import top.nekoh2o.player.ui.Immersive
import top.nekoh2o.player.ui.theme.NekoTheme

/** 在视频页里换到合集的另一集、点相关推荐。要设 NEKO_TEST_RES=1 才会跑；改坏了多半是一直跑不完，不是报失败。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class, qualifiers = "w400dp-h800dp-port-mdpi")
class VideoSwitchTest {
    private val fake = FakeBiliServer()
    private val controller = Robolectric.buildActivity(ComponentActivity::class.java).setup()

    @After
    fun tearDown() {
        controller.pause().stop().destroy()
        advance(200)
        VideoNow.close()
        fake.close()
    }

    private fun advance(millis: Long) = repeat((millis / 16).toInt()) {
        Thread.sleep(4)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(16))
    }

    @Test
    fun `the next video keeps playing after the page switches to it`() {
        assumeTrue("播放器控件要用到资源，设了 NEKO_TEST_RES 才有", System.getenv("NEKO_TEST_RES") != null)
        fake.on("/x/web-interface/wbi/view") {
            val bvid = it.requestUrl!!.queryParameter("bvid")
            MockResponse().setBody("""{"code":0,"data":{"bvid":"$bvid","aid":1,"cid":2,"title":"$bvid","duration":60,"pages":[{"cid":2,"page":1,"part":"","duration":60}]}}""")
        }
        val repo = VideoRepository(fake.client)
        var bvid by mutableStateOf("BV1")
        controller.get().setContent {
            NekoTheme {
                VideoDetailScreen(
                    bvid = bvid, start = VideoStart(), settings = VideoSettings(), repo = repo, account = BiliAccount(),
                    onBack = {}, onOpenVideo = {}, onOpenUp = {}, onLogin = {}, onOpenDanmakuSettings = {},
                    onOpenPlayerSettings = {}, onToggleDanmaku = {}, onToggleAutoPlay = {}, onSubtitle = {}
                )
            }
        }
        advance(600)
        for (next in listOf("BV2", "BV3")) {
            bvid = next
            advance(100)
            val session = VideoNow.session
            assertEquals(next, session?.bvid)
            advance(600)
            assertSame("刚打开就被关掉了", session, VideoNow.session)
            assertEquals(next, session?.detail?.item?.bvid)
            assertTrue("底部导航不该出来", Immersive.videoPage && VideoNow.pageVisible)
        }
    }
}
