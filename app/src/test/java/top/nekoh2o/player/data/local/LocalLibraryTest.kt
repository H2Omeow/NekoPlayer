package top.nekoh2o.player.data.local

import java.io.File
import java.nio.file.Files
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class LocalLibraryTest {
    private val folder: File = Files.createTempDirectory("library").toFile()
    private val index = File(folder, "local-media.json")
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val finder = FakeFinder()
    private val music = LocalFolder("content://tree/music", "Music", "docs/primary:Music")

    private fun library() = LocalLibrary(finder, index, scope)
    private fun test(block: suspend () -> Unit) = runBlocking { withTimeout(20_000) { block() } }

    @After fun tearDown() {
        scope.cancel()
        folder.deleteRecursively()
    }

    private suspend fun waitFor(what: String, check: () -> Boolean) {
        val end = System.currentTimeMillis() + 5_000
        while (!check()) {
            if (System.currentTimeMillis() > end) throw AssertionError("timed out: $what")
            kotlinx.coroutines.delay(10)
        }
    }

    @Test fun `scanning again only reads what changed`() = test {
        finder.folders[music.uri] = listOf(sampleFile(1), sampleFile(2), sampleFile(3, video = true))
        val library = library()
        assertEquals(ScanResult(added = 3), library.addFolder(music))
        library.state.value.let {
            assertEquals(listOf("歌1", "歌2"), it.music.map { file -> file.title })
            assertEquals(listOf("歌3"), it.videos.map { file -> file.title })
            assertFalse(it.scanning)
        }
        finder.read.clear()
        assertEquals(ScanResult(), library.scan())
        assertEquals(emptyList<String>(), finder.read)

        finder.folders[music.uri] = listOf(sampleFile(1), sampleFile(2, stamp = "2:2"), sampleFile(4))
        assertEquals(ScanResult(added = 1, removed = 1), library.scan())
        assertEquals(setOf("content://files/2", "content://files/4"), finder.read.toSet())
        assertTrue(library.state.value.videos.isEmpty())
    }

    @Test fun `what was found is still there after a restart`() = test {
        finder.folders[music.uri] = listOf(sampleFile(1))
        val first = library()
        first.addFolder(music)
        waitFor("saved") { index.exists() && "歌1" in index.readText() }
        val second = library()
        second.ready()
        assertEquals(first.state.value, second.state.value)
        finder.read.clear()
        assertEquals(ScanResult(), second.scan())
        assertEquals(0, finder.read.size)
    }

    @Test fun `a broken index does not stop anything`() = test {
        index.writeText("{ not json")
        val library = library()
        library.ready()
        assertTrue(library.state.value.loaded)
        assertNull("还没选过位置", library.scan())
    }

    @Test fun `cancelling keeps what was read and a new scan can start`() = test {
        finder.folders[music.uri] = List(20) { sampleFile(it) }
        val library = library()
        val gate = CompletableDeferred<Unit>()
        finder.gate = gate
        val scan = scope.async { library.addFolder(music) }
        finder.waiting.await()
        library.state.first { it.progress?.total == 20 }
        library.cancel()
        assertNull(scan.await())
        assertFalse(library.state.value.scanning)
        assertEquals(0, library.state.value.music.size)
        finder.gate = null
        gate.complete(Unit)
        assertEquals(20, library.scan()!!.added)
    }

    @Test fun `a folder that cannot be opened keeps its files and is reported`() = test {
        finder.folders[music.uri] = listOf(sampleFile(1))
        val library = library()
        library.addFolder(music)
        finder.folders.remove(music.uri)
        assertEquals(ScanResult(unreadable = listOf(music)), library.scan())
        assertEquals(1, library.state.value.music.size)
    }

    @Test fun `removing a place takes out only its files`() = test {
        finder.folders[music.uri] = listOf(sampleFile(1))
        finder.folders[LocalFolder.DISK] = listOf(sampleFile(2), sampleFile(3))
        val library = library()
        library.addFolder(music)
        library.addWholeDisk()
        assertEquals(3, library.state.value.music.size)
        library.remove(LocalFolder(LocalFolder.DISK))
        assertEquals(listOf("歌1"), library.state.value.music.map { it.title })
        assertFalse(library.state.value.wholeDisk)
    }

    @Test fun `a bigger folder replaces the ones inside it`() = test {
        val inner = LocalFolder("content://tree/inner", "Live", "docs/primary:Music/Live")
        val other = LocalFolder("content://tree/other", "Musical", "docs/primary:Musical")
        val card = LocalFolder("content://tree/card", "SD", "docs/primary:")
        listOf(music, inner, other, card).forEach { finder.folders[it.uri] = emptyList() }
        val library = library()
        library.addFolder(inner)
        library.addFolder(other)
        library.addFolder(music)
        assertEquals("名字开头一样的不算在里面", listOf(other, music), library.state.value.folders)
        library.addFolder(inner)
        assertEquals("已经包含的不再加", listOf(other, music), library.state.value.folders)
        library.addFolder(card)
        assertEquals(listOf(card), library.state.value.folders)
    }

    /** 歌单里记的是改标签之前的标识，在这台手机上仍然放得了。 */
    @Test fun `a song still plays after its tags were edited`() = test {
        finder.folders[music.uri] = listOf(sampleFile(1))
        val library = library()
        library.addFolder(music)
        val edited = sampleFile(1, title = "改过名", stamp = "9:9").copy(hash = sampleHash(50))
        finder.folders[music.uri] = listOf(edited)
        library.scan()
        assertEquals("改过名", library.fileOf(sampleHash(1))?.title)
        assertEquals("改过名", library.fileOf(sampleHash(50))?.title)
        finder.folders[music.uri] = listOf(sampleFile(1, stamp = "10:10"))
        library.scan()
        assertEquals("改回来也不会绕圈", "歌1", library.fileOf(sampleHash(50))?.title)
        assertNull(library.fileOf(sampleHash(7)))
    }

    @Test fun `the same file in two places is listed once and survives losing one copy`() = test {
        val copy = sampleFile(1).copy(uri = "content://files/copy")
        finder.folders[music.uri] = listOf(sampleFile(1), copy)
        val library = library()
        library.addFolder(music)
        assertEquals(1, library.state.value.music.size)
        // 几个文件同时读，先列出哪一份不一定
        val both = setOf("content://files/1", copy.uri)
        val listed = library.fileOf(sampleHash(1))!!
        assertTrue(listed.uri in both)
        library.forget(listed)
        assertEquals((both - listed.uri).single(), library.fileOf(sampleHash(1))?.uri)
    }

    @Test fun `lyrics put next to a song later are found without reading the song again`() = test {
        finder.folders[music.uri] = listOf(sampleFile(1))
        finder.folders[LocalFolder.DISK] = listOf(sampleFile(1).copy(uri = "content://media/1"))
        val library = library()
        library.addWholeDisk()
        library.addFolder(music)
        finder.read.clear()
        finder.folders[music.uri] = listOf(sampleFile(1).copy(lyric = "content://files/1.lrc"))
        library.scan()
        assertEquals(0, finder.read.size)
        assertEquals("content://files/1.lrc", library.fileOf(sampleHash(1))?.lyric)
    }

    @Test fun `downloaded files join the list and leave when deleted`() = test {
        finder.single["content://files/5"] = sampleFile(5)
        val library = library()
        assertNotNull(library.identify("content://files/5"))
        assertNull(library.identify("content://files/6"))
        finder.folders[music.uri] = emptyList()
        library.addFolder(music)
        assertNotNull("不在扫描位置里也留着", library.fileOf(sampleHash(5)))
        finder.single.clear()
        assertEquals(1, library.scan()!!.removed)
        assertNull(library.fileOf(sampleHash(5)))
    }

    @Test fun `the cloud copy is remembered when the file moves`() = test {
        finder.folders[music.uri] = listOf(sampleFile(1))
        val library = library()
        library.addFolder(music)
        library.setCloudId(sampleHash(1), "c1")
        finder.folders[music.uri] = listOf(sampleFile(1), sampleFile(1).copy(uri = "content://files/moved"))
        library.scan()
        library.forget(library.fileOf(sampleHash(1))!!)
        assertEquals("c1", library.fileOf(sampleHash(1))?.media?.cloudId)
    }

    @Test fun `each missing song is asked about once`() = test {
        val library = library()
        library.ready()
        val songs = listOf(sampleFile(1).song, sampleFile(2).song)
        assertEquals(songs, library.takeUnasked(songs))
        assertEquals(listOf(sampleFile(3).song), library.takeUnasked(songs + sampleFile(3).song))
        waitFor("saved") { index.exists() && sampleHash(3) in index.readText() }
        val again = library()
        again.ready()
        assertEquals(emptyList<Any>(), again.takeUnasked(songs))
    }
}
