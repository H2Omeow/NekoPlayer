package top.nekoh2o.player.data.wallpaper

import java.io.File
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class WallpaperCacheTest {
    private val rig = WallpaperRig(maxBytes = 250)
    private val cache = rig.cache()

    @After fun tearDown() = rig.close()

    private suspend fun put(wallpaper: Wallpaper, size: Int = 100, cache: WallpaperCache = this.cache): CachedWallpaper {
        cache.load()
        val part = cache.partFile(wallpaper)
        part.writeBytes(ByteArray(size))
        return cache.put(wallpaper, part)
    }

    private val own = Wallpaper("local-1", WallpaperSource.LOCAL, width = 9, height = 16)

    @Test fun listsEveryPictureWithItsSizeAndSurvivesARestart() = runBlocking {
        put(site("a"))
        put(own, 40)
        cache.setKept("site-a", true)
        val again = rig.cache().list()
        assertEquals(listOf("local-1" to 40L, "site-a" to 100L), again.map { it.id to it.bytes })
        assertTrue(again.last().kept)
        assertTrue(again.first().onlyCopy)
    }

    @Test fun removeDeletesTheFile() = runBlocking {
        val entry = put(site("a"))
        assertTrue(cache.remove("site-a"))
        assertFalse(File(entry.path).exists())
        assertFalse(cache.remove("site-a"))
    }

    @Test fun clearSkipsKeptUsedAndOnlyCopies() = runBlocking {
        put(site("free"), 50)
        put(site("kept"), 50)
        put(site("used"), 50)
        put(own, 50)
        cache.setKept("site-kept", true)
        cache.use(setOf("site-used"))
        assertEquals(50L, cache.clear())
        assertEquals(setOf("site-kept", "site-used", "local-1"), cache.list().map { it.id }.toSet())
    }

    @Test fun downloadsOverTheLimitDropTheOldestButNeverTheUsersOwn() = runBlocking {
        put(own, 500)
        put(site("a"))
        put(site("b"))
        put(site("c"))
        assertEquals(setOf("local-1", "site-b", "site-c"), cache.list().map { it.id }.toSet())
    }

    @Test fun leftoversAreSweptButOtherFilesStay() = runBlocking {
        put(site("a"))
        val folder = File(cache.list().single().path).parentFile!!
        val half = File(folder, "site-b.part").apply { writeText("x") }
        val other = File(folder, "note.txt").apply { writeText("x") }
        rig.cache().load()
        assertFalse(half.exists())
        assertTrue(other.exists())
    }

    @Test fun aDamagedListStartsEmpty() = runBlocking {
        rig.cacheStore.text = "{oops"
        assertTrue(rig.cache().list().isEmpty())
    }

    @Test fun adoptMovesTheFileWhereTheSystemWontClearIt() = runBlocking {
        val cloud = Wallpaper("cloud-1", WallpaperSource.CLOUD, width = 9, height = 16, cloudId = "w_1")
        val before = put(cloud)
        val after = cache.adopt("cloud-1")!!
        assertEquals(WallpaperSource.LOCAL, after.source)
        assertFalse(after.inCloud)
        assertFalse(File(before.path).exists())
        assertTrue(File(cache["cloud-1"]!!.path).path.startsWith(File(rig.folder, "data").path))
        assertNull(cache.adopt("missing"))
    }

    @Test fun thumbsAreFetchedOnce() = runBlocking {
        var fetches = 0
        val fetch: suspend (String, File) -> Unit = { path, target -> fetches++; target.writeText(path) }
        val file = cache.thumb(site("a"), fetch)
        assertEquals("/cloud/wallpapers/site/a/thumb.jpg", file!!.readText())
        cache.thumb(site("a"), fetch)
        assertEquals(1, fetches)
    }

    @Test fun onlyPathsOnThisSiteAreAccepted() {
        assertEquals("", Wallpaper.sitePath("https://evil.example/a.jpg"))
        assertEquals("", Wallpaper.sitePath("//evil.example/cloud/wallpapers/a.jpg"))
        assertEquals("", Wallpaper.sitePath("/cloud/wallpapers/../a.jpg"))
        assertEquals("/cloud/wallpapers/site/a/view.jpg", Wallpaper.sitePath("/cloud/wallpapers/site/a/view.jpg"))
        assertNull(Wallpaper("../a").checked())
    }
}
