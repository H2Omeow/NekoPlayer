package top.nekoh2o.player.ui.screens.storage

import android.app.Application
import android.content.Context
import android.content.res.Resources
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import java.time.Duration
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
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
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.android.controller.ActivityController
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowChoreographer
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.storage.MemoryShelf
import top.nekoh2o.player.data.storage.STORAGE_MEGABYTE
import top.nekoh2o.player.data.storage.StorageBook
import top.nekoh2o.player.data.storage.StorageItem
import top.nekoh2o.player.data.storage.StorageKeeper
import top.nekoh2o.player.data.storage.StorageKind
import top.nekoh2o.player.ui.ScreenReader
import top.nekoh2o.player.ui.theme.NekoTheme

/** 单测里没有打包安卓资源，弹窗要读「对话框」之类的读屏文字，找不到就给空的。 */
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

/** 真的把页面画出来，再像读屏软件那样按名字找按钮、点下去。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class, qualifiers = "zh-rCN-w411dp-h1800dp-port-mdpi")
class StorageScreenTest {
    private val screen = ScreenReader { finish() }
    private lateinit var controller: ActivityController<PlainActivity>
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private val book = StorageBook(RuntimeEnvironment.getApplication().getSharedPreferences("storage-test", Context.MODE_PRIVATE))
    private val month = System.currentTimeMillis() - 30 * 24 * 3600_000L
    private val played = mutableListOf<String>()
    private var closed = false
    private var cacheEnabled by mutableStateOf(true)

    private fun item(kind: StorageKind, id: String, megabytes: Long, inUse: Boolean = false, song: Song? = null) =
        StorageItem(kind, id, id, megabytes * STORAGE_MEGABYTE, used = month, inUse = inUse, song = song)

    private val music = MemoryShelf(
        StorageKind.MUSIC,
        listOf(
            item(StorageKind.MUSIC, "晴天", 40, song = Song(1, "晴天", "周杰伦")), item(StorageKind.MUSIC, "稻香", 30, inUse = true),
            item(StorageKind.MUSIC, "平凡之路", 20), item(StorageKind.MUSIC, "起风了", 10)
        )
    )
    private val downloads = MemoryShelf(StorageKind.DOWNLOAD, listOf(item(StorageKind.DOWNLOAD, "a.mp4", 900)))
    private val accounts = MemoryShelf(StorageKind.ACCOUNT, listOf(StorageItem(StorageKind.ACCOUNT, "netease", "网易云音乐", 900)))
    private val software = MemoryShelf(StorageKind.APP, listOf(item(StorageKind.APP, "软件本体", 50)))
    private val keeper by lazy { StorageKeeper(book, listOf(music, downloads, accounts, software), scope) }

    @Before fun setUp() {
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
        screen.start()
        controller = Robolectric.buildActivity(PlainActivity::class.java).setup()
    }

    @After fun tearDown() {
        controller.pause().stop().destroy()
        settle()
        screen.stop()
        scope.cancel()
    }

    private fun settle(rounds: Int = 25) = repeat(rounds) {
        Thread.sleep(4)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(16))
    }

    /** 删除和清理在后台排队做：等前面的都做完，画面也跟上。 */
    private fun finish() {
        settle()
        runBlocking { keeper.refresh() }
        settle()
    }

    private fun show(open: String? = null) {
        controller.get().setContent {
            NekoTheme {
                StorageScreen(keeper, StorageActions(cacheEnabled, { cacheEnabled = it }, { played += it.nm }, {})) { closed = true }
            }
        }
        finish()
        if (open != null) click(open)
    }

    private fun sees(text: String) = screen.sees(text)
    private fun click(text: String, index: Int = 0) = screen.click(text, index)

    @Test fun theOverviewListsEveryKindAndTheTotal() {
        show()
        assertTrue(sees("1.03GB"))
        for (text in listOf("音乐缓存", "4 项 · 最多 2GB", "100MB", "下载的文件", "1 项 · 不自动清理", "网易云音乐", "软件和你存的数据")) assertTrue(text, sees(text))
        click("音乐缓存")
        assertTrue(sees("正在播放"))
        click("返回")
        assertTrue(sees("一共占用"))
        click("返回")
        assertTrue(closed)
    }

    @Test fun oneCachedSongGoesWithoutAskingAndClearingLeavesKeptAndPlaying() {
        book.keep(StorageKind.MUSIC, "平凡之路", true)
        show("音乐缓存")
        // 正在播放的「稻香」没有删除按钮，所以第三个是「起风了」
        click("删除", 2)
        assertEquals(listOf("起风了"), music.removed)
        click("清空")
        assertTrue(sees("没网时这些歌就听不了了"))
        click("清空", -1)
        assertEquals(listOf("稻香", "平凡之路"), music.items.map { it.id })
    }

    @Test fun clearingCanIncludeKeptOnes() {
        book.keep(StorageKind.MUSIC, "平凡之路", true)
        show("音乐缓存")
        click("清空")
        click("标了保留的 1 项也一起删")
        click("清空", -1)
        assertEquals(listOf("稻香"), music.items.map { it.id })
    }

    @Test fun theOnlyCopyIsSkippedWhenClearingAndExplainedWhenDeleting() {
        music.items = music.items + item(StorageKind.MUSIC, "自己的", 90).copy(onlyCopy = true)
        show("音乐缓存")
        click("删除")
        assertTrue(sees("只有本机有这一份"))
        click("取消")
        click("多选")
        click("全选")
        click("删除选中")
        assertTrue(sees("其中 1 项只有本机有"))
        click("取消")
        click("返回")
        click("清空")
        click("清空", -1)
        assertEquals(listOf("稻香", "自己的"), music.items.map { it.id })
    }

    @Test fun selectingAllSkipsWhatIsPlaying() {
        show("音乐缓存")
        click("多选")
        click("全选")
        assertTrue(sees("已选 3 项"))
        click("删除选中")
        click("删除", -1)
        assertEquals(setOf("晴天", "平凡之路", "起风了"), music.removed.toSet())
        assertFalse(sees("已选"))
    }

    @Test fun keepingAndPlayingFromTheList() {
        show("音乐缓存")
        click("保留，自动清理时不删")
        assertTrue(book.mark(StorageKind.MUSIC, "晴天").kept)
        click("取消保留")
        assertFalse(book.mark(StorageKind.MUSIC, "晴天").kept)
        click("晴天")
        assertEquals(listOf("晴天"), played)
        click("缓存播放过的歌曲")
        assertFalse(cacheEnabled)
    }

    @Test fun aSmallerLimitCleansAtOnce() {
        show("音乐缓存")
        click("超出时先删")
        click("最大的")
        click("最多占用")
        click("自定义")
        click("MB")
        screen.type("5")
        assertTrue(sees("最少 10MB"))
        screen.type("60")
        click("确定")
        settle()
        assertEquals(60 * STORAGE_MEGABYTE, book.rule(StorageKind.MUSIC).limit)
        assertEquals(listOf("晴天"), music.removed)
        assertTrue(sees("上次自动清理：今天，删了 1 项，腾出 40MB。"))
    }

    @Test fun deletingDownloadsAsksFirstAndSoDoesAutomaticCleaning() {
        show("下载的文件")
        click("删除")
        assertTrue(sees("要再用得重新下载"))
        click("取消")
        assertEquals(emptyList<String>(), downloads.removed)
        click("最多占用")
        click("100MB")
        assertTrue(sees("自动删除下载的文件？"))
        click("取消")
        assertFalse(book.rule(StorageKind.DOWNLOAD).active)
        click("定期删掉很久没用的")
        click("7 天没用过")
        click("开启")
        settle()
        assertEquals(listOf("a.mp4"), downloads.removed)
    }

    @Test fun signingOutExplainsWhatIsLostAndTheAppCannotBeRemoved() {
        show("账户信息")
        click("退出")
        assertTrue(sees("会员歌曲和高音质会放不了"))
        click("退出", -1)
        assertEquals(listOf("netease"), accounts.removed)
        assertTrue(sees("没有登录"))
        click("返回")
        click("软件本体")
        assertEquals(0, screen.buttons("删除").size)
        assertFalse(sees("自动清理"))
    }

    @Test fun typedLimitsAreCheckedBeforeUse() {
        assertEquals(1536 * STORAGE_MEGABYTE, parseLimit(" 1.5 ", gigabytes = true))
        assertEquals(10 * STORAGE_MEGABYTE, parseLimit("10", gigabytes = false))
        for (bad in listOf("", ".", "1.2.3", "9", "0")) assertNull(bad, parseLimit(bad, gigabytes = false))
        assertNull(parseLimit("99999999", gigabytes = true))
    }
}
