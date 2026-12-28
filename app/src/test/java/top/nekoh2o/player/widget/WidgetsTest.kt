package top.nekoh2o.player.widget

import android.content.ComponentName
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.view.View
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.ProgressBar
import android.widget.TextView
import androidx.core.graphics.ColorUtils
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import top.nekoh2o.player.AppPage
import top.nekoh2o.player.AppPages
import top.nekoh2o.player.R
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.playback.NowPlaying

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = android.app.Application::class)
class WidgetsTest {
    private val app = RuntimeEnvironment.getApplication()
    private val song = Song(1, "海边的夏天", "椰子汽水乐队", null)
    private val lines = listOf(LyricLine(10.0, "第一句"), LyricLine(20.0, "  "), LyricLine(30.0, "第三句"))

    /** 平时的单元测试不带布局文件，画不出来；本机用 NEKO_TEST_RES=1 tools/check.sh 跑。 */
    private fun show(views: android.widget.RemoteViews): View {
        assumeTrue(runCatching { app.resources.getLayout(R.layout.widget_player).close() }.isSuccess)
        return views.apply(app, FrameLayout(app))
    }
    private fun View.text(id: Int) = findViewById<TextView>(id).text.toString()
    private fun View.shown(id: Int) = findViewById<View>(id).visibility == View.VISIBLE

    @Test fun lyricFollowsThePosition() {
        assertEquals(listOf("", "", "", "第一句", "♪"), WidgetLyric.at(lines, 0, 100_000).lines)
        val now = WidgetLyric.at(lines, 21_000, 100_000)
        assertEquals(listOf("", "第一句", "♪", "第三句", ""), now.lines)
        assertEquals("♪", now.now)
        assertEquals(210, now.progress)
        // 还不知道多长
        assertEquals(0, WidgetLyric.at(emptyList(), 21_000, 0).progress)
    }

    @Test fun narrowPlayerDropsWhatDoesNotFit() {
        val now = NowPlaying(song, true, 0)
        val wide = show(WidgetViews.player(app, WidgetSize(360, 80), now, true, null, WidgetLyric()))
        assertEquals("海边的夏天", wide.text(R.id.title))
        assertTrue(wide.shown(R.id.favorite) && wide.shown(R.id.previous) && wide.shown(R.id.next))
        val narrow = show(WidgetViews.player(app, WidgetSize(250, 80), now, true, null, WidgetLyric()))
        assertTrue(!narrow.shown(R.id.favorite) && !narrow.shown(R.id.previous) && narrow.shown(R.id.play) && narrow.shown(R.id.next))
    }

    @Test fun tallPlayerHasLyricAndProgress() {
        val size = WidgetSize(320, 200)
        val view = show(WidgetViews.player(app, size, NowPlaying(song, true, 0), false, null, WidgetLyric.at(lines, 31_000, 62_000)))
        assertEquals("第三句", view.text(R.id.lyric))
        assertEquals(500, view.findViewById<ProgressBar>(R.id.progress).progress)
        // 只换歌词时别的不动
        WidgetViews.playerLyric(app, size, WidgetLyric.at(lines, 11_000, 62_000)).reapply(app, view)
        assertEquals("第一句", view.text(R.id.lyric))
        assertEquals("海边的夏天", view.text(R.id.title))
    }

    @Test fun nothingPlayedYet() {
        val view = show(WidgetViews.player(app, WidgetSize(360, 80), null, false, null, WidgetLyric()))
        assertEquals("NekoPlayer", view.text(R.id.title))
        assertTrue(view.shown(R.id.play) && !view.shown(R.id.next) && !view.shown(R.id.favorite))
    }

    @Test fun lyricsShowAsManyLinesAsFit() {
        val lyric = WidgetLyric(listOf("一", "二", "三", "四", "五"))
        val ids = listOf(R.id.line0, R.id.line1, R.id.line2, R.id.line3, R.id.line4)
        fun lines(height: Int, lyric: WidgetLyric) = show(WidgetViews.lyrics(app, WidgetSize(300, height), song, null, lyric))
            .let { view -> ids.filter { view.shown(it) }.map { view.text(it) } }
        assertEquals(listOf("三"), lines(70, lyric))
        assertEquals(listOf("二", "三", "四"), lines(110, lyric))
        assertEquals(listOf("一", "二", "三", "四", "五"), lines(200, lyric))
        // 没有歌词写歌名和歌手；还没唱到第一句也写着歌名
        assertEquals(listOf("", "海边的夏天", "椰子汽水乐队"), lines(110, WidgetLyric()))
        assertEquals(listOf("", "海边的夏天", "第一句"), lines(110, WidgetLyric.at(this.lines, 0, 0)))
    }

    @Test fun cardIsDarkEnoughForWhiteText() {
        for (color in listOf(Color.WHITE, Color.YELLOW, 0xFF80D0FF.toInt(), Color.BLACK)) {
            val picture = Bitmap.createBitmap(240, 240, Bitmap.Config.ARGB_8888).apply { eraseColor(color) }
            assertTrue(ColorUtils.calculateContrast(Color.WHITE, Widgets.cardColor(picture)) >= 6)
        }
    }

    @Test fun playIconIsCutOutOfTheCircle() {
        val cover = WidgetCover("x", Bitmap.createBitmap(4, 4, Bitmap.Config.ARGB_8888), 0xFF204060.toInt())
        val view = show(WidgetViews.player(app, WidgetSize(360, 80), NowPlaying(song, false, 0), false, cover, WidgetLyric()))
        assertEquals(view.findViewById<ImageView>(R.id.card).colorFilter, view.findViewById<ImageView>(R.id.play_icon).colorFilter)
    }

    @Test fun onlyOurOwnEntryOpensAPage() {
        AppPages.request = null
        // 别的软件直接打开主界面时带上同样的内容，不理它
        val forged = Intent(AppPages.intent(app, AppPage.LISTEN)).setComponent(ComponentName(app, "top.nekoh2o.player.MainActivity"))
        AppPages.handle(forged)
        assertNull(AppPages.request)
        val real = AppPages.intent(app, AppPage.LISTEN)
        AppPages.handle(real)
        assertEquals(AppPage.LISTEN, AppPages.request)
        // 转屏后还是同一个 Intent
        AppPages.request = null
        AppPages.handle(real)
        assertNull(AppPages.request)
    }
}
