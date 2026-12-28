package top.nekoh2o.player.playback

import android.app.Application
import android.net.Uri
import java.io.File
import java.io.IOException
import java.nio.file.Files
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.local.FakeFinder
import top.nekoh2o.player.data.local.LocalFolder
import top.nekoh2o.player.data.local.LocalLibrary
import top.nekoh2o.player.data.local.sampleFile

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, application = Application::class, sdk = [28])
class LocalPlaybackTest {
    private val app: Application = RuntimeEnvironment.getApplication()
    private val folder: File = Files.createTempDirectory("playback").toFile()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val finder = FakeFinder()
    private val library = LocalLibrary(finder, File(folder, "index.json"), scope)
    private val music = LocalFolder("content://tree/music", "Music")

    @After fun tearDown() {
        scope.cancel()
        folder.deleteRecursively()
    }

    private fun file(name: String) = Uri.fromFile(File(folder, name).apply { writeText("x") }).toString()

    /** 地址里要带着标识，播放器过一会儿才来问文件在哪。 */
    @Test fun `a local song keeps its identity on the way to the player`() {
        val song = sampleFile(1).song
        val decoded = SongPlaybackUri.decode(SongPlaybackUri.encode(song))!!
        assertEquals(Triple(song.id, song.source, song.hash), Triple(decoded.id, decoded.source, decoded.hash))
    }

    @Test fun `the player gets the file, then another copy, then a clear answer`() {
        val first = file("a.flac")
        val second = file("b.flac")
        finder.folders[music.uri] = listOf(sampleFile(1).copy(uri = first), sampleFile(1).copy(uri = second))
        runBlocking { library.addFolder(music) }
        val song = sampleFile(1).song
        // 几个文件同时读，先用哪一份不一定
        val used = localAddress(app, library, song).toString()
        val other = (setOf(first, second) - used).single()
        File(Uri.parse(used).path!!).delete()
        assertEquals("少了一份就用另一份", other, localAddress(app, library, song).toString())
        File(Uri.parse(other).path!!).delete()
        val failure = assertThrows(LocalFileMissing::class.java) { localAddress(app, library, song) }
        assertTrue(IOException("加载失败", failure).isUnplayableSong())
        assertTrue(IOException("加载失败", failure).isMissingFile())
        assertFalse(UnplayableSongException("没有版权").isMissingFile())
        assertTrue("没了的从列表里拿掉", library.state.value.music.isEmpty())
    }

    @Test fun `missing songs in a row are told in one sentence`() {
        val notice = SkipNotice()
        fun song(n: Int) = sampleFile(n).song
        assertEquals("「歌1」不在这台手机上，已跳过", notice.of(song(1), missing = true))
        assertEquals("「歌1」等 2 首不在这台手机上，已跳过", notice.of(song(2), missing = true))
        assertEquals("「歌3」放不了，已换到下一首", notice.of(song(3), missing = false))
        notice.forget()
        assertEquals("「歌4」不在这台手机上，已跳过", notice.of(song(4), missing = true))
    }
}
