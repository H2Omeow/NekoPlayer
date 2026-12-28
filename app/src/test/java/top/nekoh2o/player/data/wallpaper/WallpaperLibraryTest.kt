package top.nekoh2o.player.data.wallpaper

import java.io.ByteArrayInputStream
import java.io.File
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import top.nekoh2o.player.data.cloud.CategoryChoice
import top.nekoh2o.player.data.cloud.CloudWallpaper
import top.nekoh2o.player.data.repo.PlainException

class WallpaperLibraryTest {
    private val rig = WallpaperRig()
    private val library get() = rig.library
    private val state get() = library.state.value

    @After fun tearDown() = rig.close()

    private val jpg = byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1, 2, 3)
    private val mp4 = byteArrayOf(0, 0, 0, 24) + "ftypisom".toByteArray() + ByteArray(20)
    private suspend fun add(bytes: ByteArray = jpg, name: String = "我的.jpg") = library.importFrom(name) { ByteArrayInputStream(bytes) }

    private fun tall() { library.reshape(400, 800) }
    private fun shownId() = library.showing?.id

    @Test fun aNewPictureEveryTimeTheAppOpensMatchingTheScreen() {
        rig.remote.catalog = WallpaperCatalog(items = listOf(site("t1"), site("t2"), site("w1", wide = true)))
        library.setEnabled(true)
        Thread.sleep(50)
        assertTrue("方向还不知道就下载了", rig.remote.downloads.isEmpty())
        tall()
        rig.waitFor("tall") { library.shown.value != null && !state.busy }
        assertEquals(WallpaperSide.TALL, library.showing!!.side)
        library.reshape(800, 400)
        rig.waitFor("wide") { library.current(WallpaperSide.WIDE) != null && !state.busy }
        assertEquals("site-w1", shownId())
        val first = library.current(WallpaperSide.TALL)!!.id

        rig.restart()
        library.setEnabled(true)
        tall()
        rig.waitFor("changed") { library.current(WallpaperSide.TALL)?.id !in listOf(null, first) }
    }

    @Test fun nothingIsDownloadedWhileWallpapersAreOff() {
        rig.remote.catalog = WallpaperCatalog(items = listOf(site("t1")))
        library.setEnabled(false)
        tall()
        rig.waitFor("ready") { state.ready }
        Thread.sleep(100)
        assertTrue(rig.remote.downloads.isEmpty())
    }

    @Test fun cachedPicturesAreReusedAndOnlyOneNewOneADayAfterEight() = runBlocking {
        rig.remote.catalog = WallpaperCatalog(items = (1..20).map { site("t$it") })
        tall()
        library.start()
        repeat(8) { assertTrue(library.next()) }
        assertEquals(8, rig.remote.downloads.size)
        repeat(5) { library.next() }
        assertEquals(8, rig.remote.downloads.size)
        rig.time += 25 * 3600_000L
        repeat(5) { library.next() }
        assertEquals(9, rig.remote.downloads.size)
    }

    @Test fun offlineFallsBackToWhatIsOnTheDevice() = runBlocking {
        rig.remote.catalog = WallpaperCatalog(items = listOf(site("t1"), site("t2"), site("t3")))
        library.start()
        library.next()
        library.next()
        rig.remote.offline = true
        assertTrue(library.next())
        assertNull(state.error)
    }

    @Test fun aBrokenPictureIsSkipped() = runBlocking {
        rig.remote.catalog = WallpaperCatalog(items = listOf(site("t1"), site("t2")))
        rig.remote.broken += "site-t1"
        assertTrue(library.next())
        assertEquals("site-t2", shownId())
    }

    @Test fun categoriesNarrowTheChoiceAndUnsortedOnlyAppearsInAll() = runBlocking {
        rig.remote.catalog = WallpaperCatalog(listOf(WallpaperCategory(1, "猫")), listOf(site("t1"), site("t2", category = 1)))
        library.start()
        library.setRange("c1")
        rig.waitFor("range") { state.range == "c1" }
        assertTrue(library.next())
        assertEquals("site-t2", shownId())
        assertEquals(listOf("site-t2"), library.candidates().map { it.id })
        assertEquals(2, library.candidates(range = WallpaperLibrary.ALL).size)
    }

    @Test fun choosingOneStopsAutomaticChangesAndTurnsTheBackgroundOn() = runBlocking {
        assertTrue(library.use(site("w", wide = true)))
        assertEquals(WallpaperChange.OFF, state.change)
        assertEquals(setOf(WallpaperSide.TALL, WallpaperSide.WIDE), state.current.keys)
        assertEquals(listOf(true), rig.turns)
        library.stop()
        assertNull(library.shown.value)
        assertEquals(listOf(true, false), rig.turns)
        assertTrue(library.cache.has("site-w"))
    }

    @Test fun aLaterChoiceReplacesTheOneStillDownloading() = runBlocking {
        library.start()
        val gate = CompletableDeferred<Unit>()
        rig.remote.gate = gate
        val first = async(start = CoroutineStart.UNDISPATCHED) { library.use(site("a")) }
        rig.waitFor("first") { "site-a" in rig.remote.downloads }
        rig.remote.gate = null
        assertTrue(library.use(site("b")))
        gate.complete(Unit)
        assertFalse(first.await())
        assertEquals("site-b", shownId())
        assertFalse(state.busy)
    }

    @Test fun aChosenPictureClearedByTheSystemComesBack() = runBlocking {
        rig.remote.catalog = WallpaperCatalog(items = listOf(site("a"), site("b")))
        library.loadCatalog()
        rig.waitFor("catalog") { state.catalog.items.isNotEmpty() }
        library.use(site("a"))
        File(library.cache["site-a"]!!.path).delete()
        rig.restart()
        library.setEnabled(true)
        tall()
        rig.waitFor("back") { shownId() == "site-a" }
    }

    @Test fun deletingTheOneInUseGoesBackToPlain() = runBlocking {
        library.use(site("a"))
        library.cache.remove("site-a")
        rig.waitFor("plain") { library.shown.value == null && state.current.isEmpty() }
    }

    @Test fun importsPicturesAndVideosAndRefusesOtherFiles() = runBlocking {
        val picture = add()
        assertEquals("我的", picture.name)
        assertEquals(picture.id, add(name = "同一张.jpg").id)
        val video = add(mp4, "猫.mp4")
        assertTrue(video.video)
        assertEquals(listOf(video.id, picture.id), state.mine.map { it.id })
        library.use(video)
        assertNotNull(library.shown.value!!.video)
        assertNotEquals(library.shown.value!!.still, library.shown.value!!.video)
        try {
            add("hello, this is text".toByteArray(), "a.jpg")
            fail()
        } catch (e: PlainException) {
            assertEquals("只能用 PNG、JPG、WebP 图片，或 MP4、WebM、MKV、MOV 视频。", e.message)
        }
        assertTrue(library.cache.ownFolder.listFiles()!!.none { it.name.endsWith(".part") })
    }

    @Test fun heicPhotosBecomeJpeg() = runBlocking {
        val photo = add(byteArrayOf(0, 0, 0, 24) + "ftypheic".toByteArray() + ByteArray(20), "照片.heic")
        assertFalse(photo.video)
        assertEquals(0xD8.toByte(), File(library.cache[photo.id]!!.path).readBytes()[1])
    }

    @Test fun picturesOverSixteenMegabytesAreRefused() = runBlocking {
        try {
            add(jpg + ByteArray(16 * 1024 * 1024))
            fail()
        } catch (e: PlainException) {
            assertEquals("图片最多 16 MB，请先缩小。", e.message)
        }
    }

    @Test fun uploadingThenSharing() = runBlocking {
        val item = add()
        library.upload(item)
        val now = state.mine.single()
        assertEquals("w_1" to "f_1", now.cloudId to now.fileId)
        assertEquals("https://player.nekoh2o.top/c/w_1", library.share(now, CategoryChoice(newName = "风景")))
        assertEquals("风景", state.mine.single().newLabel)
        assertEquals("https://player.nekoh2o.top/c/w_1", library.share(now, CategoryChoice("2")))
        assertEquals("明日方舟" to "", state.mine.single().label to state.mine.single().newLabel)
        library.syncCloud()
        assertTrue(state.mine.single().shared)
        library.unshare(state.mine.single())
        assertFalse(state.mine.single().shared)
        assertTrue(rig.remote.shares.isEmpty())
        // 在别的设备上分享过，对一遍就知道；退出登录以后不再显示正在分享
        rig.remote.shares += "w_1"
        library.syncCloud()
        assertTrue(state.mine.single().shared)
        library.forgetCloud()
        assertFalse(state.mine.single().shared)
    }

    @Test fun savedSharesAreListedOnceAndCantBeSharedAgain() = runBlocking {
        val saved = library.save("token")
        assertTrue(saved.fromShare)
        library.save("token")
        library.syncCloud()
        assertEquals(listOf(saved.id), state.mine.map { it.id })
    }

    @Test fun whenTheCloudCopyIsGoneTheOneOnTheDeviceStays() = runBlocking {
        rig.remote.cloud["w_9"] = CloudWallpaper("w_9", "", "a.jpg", 100, false, 900, 1600)
        rig.remote.cloud["w_8"] = CloudWallpaper("w_8", "", "b.jpg", 100, false, 900, 1600)
        library.syncCloud()
        assertEquals(2, state.mine.size)
        library.use(state.mine.first { it.cloudId == "w_9" })
        rig.remote.cloud.clear()
        library.syncCloud()
        val left = state.mine.single()
        assertEquals(WallpaperSource.LOCAL, left.source)
        assertEquals(left.id, shownId())
        assertTrue(File(library.shown.value!!.still!!).exists())
    }

    @Test fun signingOutHidesTheCloudOnesButKeepsWhatIsInUse() = runBlocking {
        rig.remote.cloud["w_9"] = CloudWallpaper("w_9", "", "a.jpg", 100, false, 900, 1600)
        library.syncCloud()
        library.use(state.mine.single())
        val own = add()
        library.forgetCloud()
        assertEquals(listOf(own.id), state.mine.map { it.id })
        assertEquals("cloud-w_9", shownId())
    }

    @Test fun settingsSurviveARestart() = runBlocking {
        library.start()
        library.setRange(WallpaperLibrary.MINE)
        library.setPlayVideo(false)
        library.setChange(WallpaperChange.DAILY)
        rig.waitFor("saved") { state.change == WallpaperChange.DAILY }
        add()
        rig.restart().start()
        assertEquals(WallpaperLibrary.MINE, state.range)
        assertEquals(WallpaperChange.DAILY, state.change)
        assertFalse(state.playVideo)
        assertEquals(1, state.mine.size)
    }

    @Test fun anEmptyLibrarySaysSo() = runBlocking {
        library.start()
        library.setRange(WallpaperLibrary.MINE)
        rig.waitFor("range") { state.range == WallpaperLibrary.MINE }
        assertFalse(library.next())
        assertEquals("我的壁纸库里还没有竖屏壁纸。", state.error)
    }
}
