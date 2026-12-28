package top.nekoh2o.player.ui.local

import android.app.Application
import java.io.File
import java.nio.file.Files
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
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.cloud.CloudChunk
import top.nekoh2o.player.data.cloud.CloudRemote
import top.nekoh2o.player.data.cloud.CloudTransfers
import top.nekoh2o.player.data.local.FakeFinder
import top.nekoh2o.player.data.local.LocalFolder
import top.nekoh2o.player.data.local.LocalLibrary
import top.nekoh2o.player.data.local.LocalLibraryState
import top.nekoh2o.player.data.local.sampleFile
import top.nekoh2o.player.data.local.sampleHash
import top.nekoh2o.player.data.model.Playlist
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.LocalStore
import top.nekoh2o.player.data.repo.PlainException

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, application = Application::class, sdk = [28])
class LocalMediaModelTest {
    private val folder: File = Files.createTempDirectory("model").toFile()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val finder = FakeFinder()
    private val library = LocalLibrary(finder, File(folder, "index.json"), scope)
    private val store = LocalStore(RuntimeEnvironment.getApplication())
    private val toasts = java.util.Collections.synchronizedList(mutableListOf<String>())
    private val music = LocalFolder("content://tree/music", "Music", "docs/primary:Music")
    private val opened = java.util.Collections.synchronizedList(mutableListOf<String>())
    private var signedIn = true
    private var fullscreen = false
    private var mayStore = false

    private val transfers by lazy {
        CloudTransfers(
            Remote(), File(folder, "transfers"), open = { opened += it; ByteArray(3).inputStream() },
            keep = { name, _ -> "content://downloads/$name" }, scope = scope
        )
    }
    private val host = object : LocalMediaModel.Host {
        override val loggedIn get() = signedIn
        override fun toast(message: String) { toasts += message }
        override fun songsChanged() = Unit
        override val busy get() = fullscreen
        override fun original(uri: String) = "$uri?original"
        override suspend fun beforeDownload() { if (!mayStore) throw PlainException("没有存储权限") }
    }

    private fun model() = LocalMediaModel(library, store, scope, host) { transfers }

    private class Remote : CloudRemote {
        override suspend fun chunk(fileId: String?, shareToken: String?, publicId: String?, offset: Long) = CloudChunk("url", "", offset, 2)
        override fun fetch(chunk: CloudChunk, onBytes: (ByteArray, Int) -> Unit) = onBytes(ByteArray(3), 3)
        // 上传会话的编号，和传好以后的文件编号不是同一个
        override suspend fun uploadUrl(name: String, size: Long, category: String) = "p-$name" to "url"
        override suspend fun complete(fileId: String) = fileId.replaceFirst("p-", "cloud-")
        override suspend fun createMultipart(name: String, size: Long, category: String) = CloudApi.Multipart("m-$name", 5 * 1024 * 1024, 1)
        override suspend fun partUrl(fileId: String, index: Int) = "url"
        override fun putBytes(url: String, bytes: ByteArray) = "etag"
        override suspend fun completeMultipart(fileId: String, etags: List<String>) = fileId.replaceFirst("m-", "cloud-")
        override suspend fun abortMultipart(fileId: String) = Unit
    }

    @After fun tearDown() {
        scope.cancel()
        folder.deleteRecursively()
    }

    private fun waitFor(what: String, check: () -> Boolean) {
        val end = System.currentTimeMillis() + 10_000
        while (!check()) {
            if (System.currentTimeMillis() > end) throw AssertionError("timed out: $what；提示：$toasts")
            Thread.sleep(10)
        }
    }

    private fun playlist(vararg songs: Song) = store.replacePlaylists(listOf(Playlist("p", "歌单", songs.toMutableList())), emptyList())
    private fun small(n: Int, cloudId: String = "") = sampleFile(n, cloudId = cloudId).run { copy(media = media.copy(size = 3)) }

    @Test fun `songs from another device are asked about once, and scanning brings them back`() {
        playlist(Song(1, "在线", "歌手"), sampleFile(1).song, sampleFile(2).song)
        finder.folders[music.uri] = listOf(sampleFile(1))
        val model = model()
        waitFor("asked") { model.ask.value != null }
        assertEquals(listOf("歌1", "歌2"), (model.ask.value as LocalAsk.Missing).songs.map { it.nm })
        model.answered()
        model.onSongsChanged(fromCloud = true)
        model.scanFolder(music)
        waitFor("toast") { toasts.isNotEmpty() }
        assertEquals("扫描完成：新增 1 个，移除 0 个，找回了歌单里的 1 首", toasts.single())
        waitFor("missing") { model.state.value.missing.map { it.nm } == listOf("歌2") }
        assertNull("问过的不再问", model.ask.value)

        // 云端又来了一首新的，只问这一首
        playlist(sampleFile(1).song, sampleFile(2).song, sampleFile(3).song)
        model.onSongsChanged(fromCloud = true)
        waitFor("asked again") { model.ask.value != null }
        assertEquals(listOf("歌3"), (model.ask.value as LocalAsk.Missing).songs.map { it.nm })
    }

    @Test fun `nothing pops up over a fullscreen video, the question waits`() {
        playlist(sampleFile(1).song)
        fullscreen = true
        val model = model()
        waitFor("loaded") { model.state.value.missing.size == 1 }
        Thread.sleep(100)
        assertNull(model.ask.value)
        fullscreen = false
        model.onSongsChanged(fromCloud = true)
        waitFor("asked") { model.ask.value != null }
    }

    @Test fun `uploading remembers the cloud copy in the playlist`() {
        finder.folders[music.uri] = listOf(small(1))
        runBlocking { library.addFolder(music) }
        playlist(small(1).song)
        val model = model()
        signedIn = false
        model.send(listOf(small(1).song))
        assertEquals(listOf("登录后才能用云存储。"), toasts)
        signedIn = true
        model.send(listOf(small(1).song, small(1).song, small(9).song))
        waitFor("remembered") { store.playlists.single().songs.single().local?.cloudId == "cloud-歌1.flac" }
        assertEquals("要传没被系统改过的原文件，同一个只传一遍", listOf("content://files/1?original"), opened)
        assertEquals("cloud-歌1.flac", library.fileOf(sampleHash(1))?.media?.cloudId)
        waitFor("idle") { model.state.value.sending.isEmpty() }
        assertEquals("正在把 1 个文件传到云存储", toasts.last())
    }

    @Test fun `a song fetched from the cloud plays afterwards`() {
        val far = small(4, cloudId = "c4")
        playlist(far.song, small(5).song)
        finder.single["content://downloads/歌4.flac"] = far.copy(uri = "content://downloads/歌4.flac")
        val model = model()
        model.fetch(store.playlists.single().songs)
        waitFor("told") { toasts.isNotEmpty() }
        assertEquals("没有存储权限", toasts.removeAt(0))
        mayStore = true
        model.fetch(store.playlists.single().songs)
        waitFor("recognised") { library.fileOf(far.hash) != null }
        waitFor("missing") { model.state.value.missing.map { it.nm } == listOf("歌5") }
        assertEquals("正在从云存储下载 1 个文件", toasts.single())
    }

    @Test fun `the menu offers what the song allows`() {
        finder.folders[music.uri] = listOf(sampleFile(1), sampleFile(2, video = true), sampleFile(3, cloudId = "c3"))
        runBlocking { library.addFolder(music) }
        val model = model()
        val watched = mutableListOf<String>()
        fun labels(song: Song) = LocalSongMenu(model, model.state.value) { watched += it.nm }.actions(song).map { it.label }
        waitFor("loaded") { model.state.value.library.music.size == 2 }
        assertEquals(listOf("文件信息", "传到云存储"), labels(sampleFile(1).song))
        assertEquals(listOf("看视频", "文件信息", "传到云存储"), labels(sampleFile(2, video = true).song))
        assertEquals(listOf("文件信息", "重新传到云存储"), labels(sampleFile(3).song))
        assertEquals(listOf("文件信息"), labels(sampleFile(7).song))
        assertEquals(listOf("文件信息", "从云存储下载"), labels(sampleFile(8, cloudId = "c8").song))
        assertEquals(emptyList<String>(), labels(Song(1, "在线", "歌手")))
        val menu = LocalSongMenu(model, model.state.value) { watched += it.nm }
        assertTrue(menu.isMissing(sampleFile(7).song))
        assertFalse(menu.isMissing(sampleFile(1).song) || menu.isMissing(Song(1, "在线", "歌手")))
        menu.actions(sampleFile(2, video = true).song).first().run()
        assertEquals(listOf("歌2"), watched)
    }

    @Test fun `watching a video that is not here only says so`() {
        val model = model()
        assertFalse(model.watch(sampleFile(1, video = true).song))
        assertEquals("这台手机上没有这个文件。扫描本机找到它以后就能放。", toasts.single())
        assertNull(model.watching.value)
        assertEquals(toasts.single(), model.whyNotPlayable(sampleFile(1).song))
        assertNull(model.whyNotPlayable(Song(1, "在线", "歌手")))
    }

    /** 提醒和上传按钮看的是这个列表里的歌。 */
    @Test fun `a list knows which local songs are away and which were never uploaded`() {
        val online = Song(1, "在线", "歌手")
        val here = sampleFile(1).song
        val sent = sampleFile(2, cloudId = "c2").song
        val away = sampleFile(3).song
        val songs = listOf(online, here, sent, away, here)
        val state = LocalMediaState(LocalLibraryState(loaded = true), missing = listOf(away))
        assertEquals(LocalSongs(missing = listOf(away), unsent = listOf(here)), state.within(songs))
        assertEquals(emptyList<Song>(), state.copy(sending = setOf(here.hash)).within(songs).unsent)
        assertEquals(LocalSongs(emptyList(), emptyList()), LocalMediaState().within(songs))
    }

    /** 踩点跨年和抽签只从放得了的歌里选，历史里的也算。 */
    @Test fun `songs that are not on this phone can be left out`() {
        val songs = listOf(Song(1, "在线", "歌手"), sampleFile(1).song, sampleFile(2).song)
        val model = model()
        finder.folders[music.uri] = listOf(sampleFile(1))
        runBlocking { library.addFolder(music) }
        assertEquals(listOf("在线", "歌1"), model.here(songs).map { it.nm })
    }
}
