package top.nekoh2o.player.data.storage

import android.app.Application
import android.content.Context
import android.net.Uri
import androidx.annotation.OptIn
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.ByteArrayDataSource
import androidx.media3.datasource.DataSpec
import java.io.File
import java.io.IOException
import kotlinx.coroutines.job
import kotlinx.coroutines.runBlocking
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.cache.MusicCache
import top.nekoh2o.player.data.cloud.CloudTransfers
import top.nekoh2o.player.data.model.DownloadedSong
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.net.ApiFactory
import top.nekoh2o.player.data.repo.DownloadIndex
import top.nekoh2o.player.data.repo.VideoDownloader
import top.nekoh2o.player.data.wallpaper.Wallpaper
import top.nekoh2o.player.data.wallpaper.WallpaperRig
import top.nekoh2o.player.data.wallpaper.WallpaperSource

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class)
class StorageShelvesTest {
    private val app = RuntimeEnvironment.getApplication()
    private val book = StorageBook(app.getSharedPreferences("storage-test", Context.MODE_PRIVATE))
    private var current: Song? = null
    private val first = Song(1, "晴天", "周杰伦", pc = "https://img/1")
    private val second = Song(2, "稻香", "周杰伦")

    @Before fun setUp() = DownloadIndex.init(app)

    private fun list(shelf: StorageShelf) = runBlocking { shelf.list() }
    private fun remove(shelf: StorageShelf, items: List<StorageItem>) = runBlocking { shelf.remove(items) }

    // ==================== 音乐缓存 ====================

    /** 和播放器一样边读边存，读到一半就停也行。 */
    @OptIn(UnstableApi::class)
    private fun play(key: String, length: Int, listened: Int) {
        val source = MusicCache.dataSourceFactory { ByteArrayDataSource(ByteArray(length)) }.createDataSource()
        source.open(DataSpec.Builder().setUri("https://cdn/song").setKey(key).build())
        val buffer = ByteArray(100)
        var left = listened
        while (left > 0) left -= source.read(buffer, 0, minOf(left, buffer.size))
        source.close()
    }

    @Test fun cachedSongsShowRealSizesAndThePlayingOneCannotBeRemoved() {
        val added = mutableListOf<Unit>()
        MusicCache.onAdded = { added += Unit }
        MusicCache.init(app)
        val key = "1:quality:lossless"
        MusicCache.opened(key, first)
        play(key, length = 1000, listened = 1000)
        play("2:quality:exhigh", length = 500, listened = 300)
        assertTrue(added.size >= 2)
        assertEquals(key, MusicCache.openedKey(first))

        val shelf = MusicShelf { current }
        val items = list(shelf).associateBy { it.id }
        assertEquals(1000L, items.getValue(key).size)
        assertEquals("晴天", items.getValue(key).title)
        assertEquals("https://img/1", items.getValue(key).image)
        assertTrue(items.getValue(key).used > 0)
        // 没记歌名的照样列出来，没存完的要说明
        assertEquals("未知歌曲", items.getValue("2:quality:exhigh").title)
        assertTrue(items.getValue("2:quality:exhigh").detail.endsWith("没存完"))

        current = first
        assertTrue(list(shelf).single { it.id == key }.inUse)
        remove(shelf, items.values.toList())
        assertEquals(listOf(key), list(shelf).map { it.id })
        current = second
        remove(shelf, list(shelf))
        assertEquals(emptyList<StorageItem>(), list(shelf))
        MusicCache.onAdded = {}
    }

    // ==================== 壁纸 ====================

    @Test fun wallpapersInUseStayAndTheirMarksLiveInTheWallpaperLibrary() = runBlocking {
        val rig = WallpaperRig()
        val cache = rig.cache()
        cache.load()
        suspend fun put(id: String, source: WallpaperSource = WallpaperSource.SITE) {
            val wallpaper = Wallpaper(id, source, width = 1920, height = 1080)
            cache.put(wallpaper, cache.partFile(wallpaper).apply { writeBytes(ByteArray(10)) })
        }
        put("site-sea")
        put("site-old")
        put("local-own", WallpaperSource.LOCAL)
        cache.use(setOf("site-sea"))
        val shelf = WallpaperShelf(cache, this)
        val items = shelf.list().associateBy { it.id }
        assertTrue(items.getValue("site-sea").inUse)
        assertTrue(items.getValue("local-own").onlyCopy)
        assertTrue(File(items.getValue("site-old").path!!).exists())
        assertTrue(shelf.keep(items.getValue("site-old"), true))
        coroutineContext.job.children.forEach { it.join() }
        assertTrue(cache["site-old"]!!.kept)
        shelf.remove(items.values.filter { !it.onlyCopy })
        assertEquals(setOf("site-sea", "local-own"), shelf.list().map { it.id }.toSet())
        rig.close()
    }

    // ==================== 下载的文件 ====================

    private fun file(name: String, size: Int) = File(app.filesDir, "out").apply { mkdirs() }.resolve(name).apply { writeBytes(ByteArray(size)) }

    private fun downloads(): DownloadShelf {
        ApiFactory.init(app)
        return DownloadShelf(app, book, { VideoDownloader.get(app) }, { CloudTransfers.get(app) }) { current }
    }

    @Test fun downloadedSongsGoWithTheirLyricsUnlessPlaying() {
        val audio = file("a.mp3", 700)
        val lyrics = file("a.lrc", 50)
        val playing = file("b.mp3", 100)
        DownloadIndex.add(DownloadedSong(1, first, audio.path, lyrics.path, "exhigh"))
        DownloadIndex.add(DownloadedSong(2, second, playing.path, null, "exhigh"))
        DownloadIndex.add(DownloadedSong(3, Song(3, "没了", ""), File(audio.parentFile, "gone.mp3").path, null, "exhigh"))
        current = second
        val shelf = downloads()
        val items = list(shelf)
        assertEquals(mapOf("晴天" to 750L, "稻香" to 100L), items.associate { it.title to it.size })
        remove(shelf, items)
        assertFalse(audio.exists() || lyrics.exists())
        assertTrue(playing.exists())
        assertFalse(DownloadIndex.isDownloaded(first))
        assertTrue(DownloadIndex.isDownloaded(second))
    }

    @Test fun savedVideosAreListedUntilTheyAreGone() {
        val video = file("v.mp4", 900)
        val gone = file("gone.mp4", 10).also { it.delete() }
        val unreachable = "/没插上的卡/x.mp4"
        listOf(video, gone).forEach { book.addSaved(Uri.fromFile(it).toString(), it.name) }
        book.addSaved(unreachable, "x.mp4")
        val shelf = downloads()
        val item = list(shelf).single()
        assertEquals("v.mp4" to 900L, item.title to item.size)
        // 真没了的忘掉，暂时看不到的先记着
        assertEquals(setOf(item.path, unreachable), book.saved.map { it.uri }.toSet())
        remove(shelf, listOf(item))
        assertFalse(video.exists())
        assertEquals(listOf(unreachable), book.saved.map { it.uri })
    }

    // ==================== 其他和软件本体 ====================

    @Test fun strayTemporaryFilesAreFoundButFreshOnesAreLeftAlone() {
        val old = System.currentTimeMillis() - 2 * 3600_000
        val stray = File(app.cacheDir, "share/half.bin").apply { parentFile!!.mkdirs(); writeBytes(ByteArray(40)); setLastModified(old) }
        val fresh = File(app.cacheDir, "fresh.bin").apply { writeBytes(ByteArray(40)) }
        val music = File(app.cacheDir, "music/x.exo").apply { parentFile!!.mkdirs(); writeBytes(ByteArray(40)); setLastModified(old) }
        val update = File(app.cacheDir, "updates/NekoPlayer-9.apk").apply { parentFile!!.mkdirs(); writeBytes(ByteArray(90)); setLastModified(old) }
        ApiFactory.init(app)
        val shelf = OtherShelf(app, { VideoDownloader.get(app) }, { CloudTransfers.get(app) })
        val items = list(shelf).associateBy { it.id }
        assertEquals(40L, items.getValue("leftovers").size)
        assertEquals(90L, items.getValue("updates").size)
        remove(shelf, items.values.toList())
        assertFalse(stray.exists() || update.exists())
        assertTrue(fresh.exists() && music.exists())
    }

    @Test fun theAppItselfIsMeasuredButNeverRemoved() {
        val mine = File(app.filesDir, "mine.json").apply { writeBytes(ByteArray(123)) }
        File(app.cacheDir, "big.bin").writeBytes(ByteArray(9000))
        val shelf = AppShelf(app)
        val items = list(shelf)
        assertEquals(listOf("program", "data"), items.map { it.id })
        assertTrue(items[1].size in 123..8999)
        remove(shelf, items)
        assertTrue(mine.exists())
    }
}
