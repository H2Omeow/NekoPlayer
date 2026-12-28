package top.nekoh2o.player.ui.local

import android.Manifest
import android.app.Application
import android.content.res.Resources
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.mutableStateOf
import java.io.File
import java.nio.file.Files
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
import top.nekoh2o.player.data.local.FakeFinder
import top.nekoh2o.player.data.local.LocalFolder
import top.nekoh2o.player.data.local.LocalLibrary
import top.nekoh2o.player.data.local.LocalLibraryState
import top.nekoh2o.player.data.local.MediaAccess
import top.nekoh2o.player.data.local.ScanProgress
import top.nekoh2o.player.data.local.sampleFile
import top.nekoh2o.player.data.model.Playlist
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.LocalStore
import top.nekoh2o.player.ui.ScreenReader
import top.nekoh2o.player.ui.components.LocalSongExtras
import top.nekoh2o.player.ui.components.SongActions
import top.nekoh2o.player.ui.components.SongRow
import top.nekoh2o.player.ui.theme.NekoTheme

/** 单测里没有打包安卓资源，弹窗和输入框要读的系统文字找不到时给空的。 */
class LocalMediaActivity : ComponentActivity() {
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

/** 点一遍本地媒体的界面。 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class, qualifiers = "zh-rCN-w400dp-h800dp-port-mdpi")
class LocalMediaUiTest {
    private val screen = ScreenReader { settle() }
    private lateinit var controller: ActivityController<LocalMediaActivity>
    private val folder: File = Files.createTempDirectory("ui").toFile()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val finder = FakeFinder()
    private val library = LocalLibrary(finder, File(folder, "index.json"), scope)
    private val store = LocalStore(RuntimeEnvironment.getApplication())
    private val log = mutableListOf<String>()

    @Before fun setUp() {
        ShadowChoreographer.setPaused(true)
        ShadowChoreographer.setFrameDelay(Duration.ofMillis(16))
        screen.start()
        controller = Robolectric.buildActivity(LocalMediaActivity::class.java).setup()
    }

    @After fun tearDown() {
        controller.pause().stop().destroy()
        settle()
        screen.stop()
        scope.cancel()
        folder.deleteRecursively()
    }

    private val host = object : LocalMediaModel.Host {
        override val loggedIn = true
        override val busy = false
        override fun toast(message: String) { log += message }
        override fun songsChanged() = Unit
        override fun original(uri: String) = uri
        override suspend fun beforeDownload() = Unit
    }

    private fun model() = LocalMediaModel(library, store, scope, host) { error("这里不传文件") }

    private val actions = object : SongActions {
        override fun play(song: Song) { log += "放 ${song.nm}" }
        override fun playAll(songs: List<Song>) { log += "全放 ${songs.size}" }
        override fun queue(song: Song) = Unit
        override fun toggleFav(song: Song) { log += "收藏 ${song.nm}" }
        override fun isFav(song: Song) = false
        override fun addToPlaylist(song: Song) = Unit
    }

    private fun show(content: @Composable () -> Unit) {
        controller.get().setContent { NekoTheme { content() } }
        settle()
    }

    private fun settle() = repeat(25) {
        Thread.sleep(4)
        shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(16))
    }

    private fun has(text: String) = screen.sees(text)

    /** 弹窗盖在页面上面，同名的点最上面那个。 */
    private fun tap(text: String) = screen.click(text, -1)

    private val found = LocalLibraryState(
        loaded = true, wholeDisk = true,
        music = listOf(sampleFile(1, "夜曲"), sampleFile(2, "晴天", artist = "")), videos = listOf(sampleFile(3, "毕业旅行", video = true))
    )

    private fun page(state: LocalMediaState, access: MediaAccess = MediaAccess(audio = true, video = true)) = show {
        LocalMediaContent(
            state, access, null, actions, onAsk = { log += "问 $it" }, onWatch = { log += "看 ${it.nm}" },
            onRescan = { log += "重扫" }, onCancel = { log += "取消" }, onBack = { log += "返回" }
        )
    }

    @Test fun `music plays and videos open`() {
        page(LocalMediaState(found, missing = listOf(sampleFile(9).song)))
        assertTrue(has("歌单里有 1 首本地歌曲不在这台手机上"))
        tap("夜曲，猫")
        tap("找回来")
        tap("视频 1")
        assertFalse(has("夜曲"))
        tap("毕业旅行，猫")
        tap("重新扫描")
        assertEquals("放 夜曲", log.first())
        assertTrue(log[1], log[1].startsWith("问 Missing"))
        assertEquals(listOf("看 毕业旅行", "重扫"), log.drop(2))
    }

    @Test fun `nothing yet offers both ways to scan`() {
        page(LocalMediaState(LocalLibraryState(loaded = true)))
        tap("全盘扫描")
        tap("选择文件夹")
        assertEquals(listOf("问 ${LocalAsk.Disk()}", "问 ${LocalAsk.Folder}"), log)
    }

    @Test fun `a running scan can be cancelled`() {
        page(LocalMediaState(found.copy(progress = ScanProgress(found = 20, done = 5, total = 20))))
        assertTrue(has("正在读取文件信息 5/20"))
        tap("取消")
        assertEquals(listOf("取消"), log)
    }

    @Test fun `missing permissions are explained on the page`() {
        page(LocalMediaState(found), MediaAccess(audio = true, video = false, someVideos = true))
        assertTrue(has("系统只让 NekoPlayer 看到你选的那些视频。"))
        tap("更改")
        assertEquals(listOf("问 ${LocalAsk.Disk(again = true)}"), log)
    }

    /** 新设备拿到歌单：先提醒，选了全盘扫描再说明要什么权限，继续以后才让系统去问。 */
    @Test fun `a new phone is asked, then told why permissions are needed`() {
        store.replacePlaylists(listOf(Playlist("p", "歌单", mutableListOf(sampleFile(1, "夜曲").song))), emptyList())
        val model = model()
        val end = System.currentTimeMillis() + 10_000
        while (model.ask.value == null && System.currentTimeMillis() < end) Thread.sleep(10)
        show { LocalMediaHost(model) { log += it } }
        assertTrue(has("有 1 首本地歌曲不在这台手机上"))
        assertTrue(has("夜曲 · 猫"))
        tap("全盘扫描")
        assertTrue(has("需要读取音乐和视频"))
        assertNull(shadowOf(controller.get()).lastRequestedPermission)
        tap("继续")
        assertEquals(
            listOf(
                Manifest.permission.READ_MEDIA_AUDIO, Manifest.permission.READ_MEDIA_VIDEO,
                Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED, Manifest.permission.ACCESS_MEDIA_LOCATION
            ),
            shadowOf(controller.get()).lastRequestedPermission.requestedPermissions.toList()
        )
        assertNull(model.ask.value)
    }

    @Test fun `file info lists everything that was read`() {
        val file = sampleFile(1, "夜曲")
        val shown = mutableStateOf(true)
        show { if (shown.value) InfoDialog(file.song, file) { shown.value = false } }
        for (text in listOf("夜曲.flac", "猫", "十一月", "96 kHz · 24 bit · 2800 kbps", "FLAC", "03:21", "28.61MB", "Music/夜曲.flac", "没有上传")) {
            assertTrue(text, has(text))
        }
        tap("关闭")
        assertFalse(shown.value)
    }

    @Test fun `removing a scan location only forgets its files`() {
        val music = LocalFolder("content://tree/music", "Music", "x/primary:Music")
        finder.folders[music.uri] = listOf(sampleFile(1, "夜曲"))
        runBlocking { library.addFolder(music) }
        val model = model()
        model.ask(LocalAsk.Sources)
        show { LocalMediaHost(model) { log += it } }
        assertTrue(has("Music"))
        tap("去掉")
        assertTrue(has("还没有选过扫描位置。"))
        assertTrue(library.state.value.music.isEmpty())
    }

    /** 列表里分得出哪些歌不在这台手机上，菜单里有本地文件的操作，没有分享。 */
    @Test fun `song rows know about local files`() {
        val here = sampleFile(1, "夜曲")
        val away = sampleFile(2, "晴天", cloudId = "c2")
        finder.folders[LocalFolder.DISK] = listOf(here)
        runBlocking { library.addWholeDisk() }
        val model = model()
        settle()
        val menu = LocalSongMenu(model, LocalMediaState(library.state.value)) {}
        val shown = mutableStateOf(here.song)
        show {
            CompositionLocalProvider(LocalSongExtras provides menu) {
                SongRow(shown.value, onPlay = {}, onAdd = {})
            }
        }
        tap("歌曲操作")
        assertTrue(has("传到云存储"))
        assertFalse(has("分享"))
        tap("文件信息")
        assertEquals(LocalAsk.Info(here.song), model.ask.value)
        assertFalse(has("不在这台手机上"))
        shown.value = away.song
        settle()
        assertTrue(has("晴天，猫，不在这台手机上"))
        tap("歌曲操作")
        assertTrue(has("从云存储下载"))
    }
}
