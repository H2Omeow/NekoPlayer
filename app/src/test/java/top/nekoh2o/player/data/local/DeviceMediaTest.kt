package top.nekoh2o.player.data.local

import android.Manifest
import android.app.Application
import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import java.io.File
import java.io.FileNotFoundException
import java.nio.file.Files
import kotlinx.coroutines.runBlocking
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

private lateinit var disk: File

/** 假的文件夹：把 [disk] 当成用户选的目录，编号就是相对路径。 */
private class FakeDocuments : FakeProvider() {
    override fun query(uri: Uri, columns: Array<out String>?, a: String?, b: Array<out String>?, c: String?): Cursor {
        val wanted = columns!!
        val file = File(disk, DocumentsContract.getDocumentId(uri))
        val rows = if (uri.lastPathSegment == "children") file.listFiles() ?: throw SecurityException("没有许可") else arrayOf(file)
        return MatrixCursor(wanted).apply {
            rows.sortedBy { it.name }.forEach { row ->
                addRow(wanted.map { column ->
                    when (column) {
                        "document_id" -> row.relativeTo(disk).path
                        "_display_name" -> row.name
                        "mime_type" -> if (row.isDirectory) "vnd.android.document/directory" else "audio/x"
                        "_size" -> row.length()
                        else -> 7L
                    }
                })
            }
        }
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor = open(File(disk, DocumentsContract.getDocumentId(uri)))
}

/** 假的系统媒体库。 */
private class FakeMediaStore : FakeProvider() {
    override fun query(uri: Uri, columns: Array<out String>?, a: String?, b: Array<out String>?, c: String?): Cursor {
        val wanted = columns!!
        val video = "/video/" in uri.toString()
        return MatrixCursor(wanted).apply {
            (if (video) videos else music).forEachIndexed { id, row -> addRow(wanted.map { if (it == "_id") id + 1 else row[it] }) }
        }
    }

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor = open(File(disk, "library.bin"))
    override fun openFile(uri: Uri, mode: String, signal: android.os.CancellationSignal?) = openFile(uri, mode)

    companion object {
        var music = emptyList<Map<String, Any?>>()
        var videos = emptyList<Map<String, Any?>>()
    }
}

private abstract class FakeProvider : ContentProvider() {
    protected fun open(file: File): ParcelFileDescriptor =
        if (file.isFile) ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY) else throw FileNotFoundException()

    override fun onCreate() = true
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, a: String?, b: Array<out String>?) = 0
    override fun update(uri: Uri, values: ContentValues?, a: String?, b: Array<out String>?) = 0
}

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, application = Application::class, sdk = [34])
class DeviceMediaTest {
    private val app: Application = RuntimeEnvironment.getApplication()
    private val finder = DeviceMedia(app)
    private val folder = LocalFolder(DocumentsContract.buildTreeDocumentUri("docs.test", "Music").toString(), "Music", "docs.test/Music")

    @Before fun setUp() {
        disk = Files.createTempDirectory("disk").toFile()
        Robolectric.buildContentProvider(FakeDocuments::class.java).create("docs.test")
        Robolectric.buildContentProvider(FakeMediaStore::class.java).create("media")
    }

    @After fun tearDown() { disk.deleteRecursively() }

    private fun write(path: String, size: Int = 1000) = File(disk, path).apply {
        parentFile!!.mkdirs()
        writeBytes(ByteArray(size) { ((it * 31L + it / 251) % 256).toByte() })
    }

    private fun list(where: LocalFolder) = runBlocking { finder.list(where) {} }

    @Test fun `a chosen folder is searched all the way down`() {
        write("Music/猫 - 夜曲.flac")
        write("Music/猫 - 夜曲.lrc")
        write("Music/封面.jpg")
        write("Music/现场/2026/晴天.mp3")
        write("Music/.缓存/a.mp3")
        val found = list(folder)!!
        assertEquals(listOf("Music/猫 - 夜曲.flac", "Music/现场/2026/晴天.mp3"), found.map { it.place })
        assertTrue(found.all { it.root == folder.uri && it.stamp == "1000:7" })
        assertTrue("旁边的歌词跟着歌", "%E5%A4%9C%E6%9B%B2.lrc" in found[0].lyric)
        assertEquals("", found[1].lyric)

        val song = runBlocking { finder.read(found[0]) }!!
        assertEquals("f4565e7f8c4ef5bd3123413ded998454", song.hash)
        assertEquals("夜曲" to "猫", song.title to song.artist)
        assertEquals(1000L, song.media.size)
        assertEquals("FLAC", song.media.format)
    }

    @Test fun `a folder without permission is not the same as an empty one`() {
        assertNull(list(folder))
        File(disk, "Music").mkdirs()
        assertEquals(emptyList<FoundMedia>(), list(folder))
    }

    @Test fun `a file that disappeared is skipped`() = runBlocking {
        write("Music/a.mp3")
        val found = list(folder)!!.single()
        File(disk, "Music/a.mp3").delete()
        assertNull(finder.read(found))
        assertNull(finder.find(found.uri))
        val saved = write("下载.mp3")
        assertEquals("下载.mp3", finder.find(Uri.fromFile(saved).toString())?.name)
        assertNull(finder.find(Uri.fromFile(File(disk, "没有.mp3")).toString()))
    }

    private fun row(name: String, duration: Long? = 200_000, vararg extra: Pair<String, Any?>) = mapOf<String, Any?>(
        "_display_name" to name, "_size" to 1000L, "date_modified" to 5L, "relative_path" to "Music/", "duration" to duration
    ) + extra

    @Test fun `the whole phone is searched with the permissions that were given`() {
        write("library.bin")
        FakeMediaStore.music = listOf(
            row("歌.mp3"), row("提示音.ogg", 3_000), row("铃声.mp3", 60_000, "is_ringtone" to 1), row("不知道多长.flac", null), row("录音.amr")
        )
        FakeMediaStore.videos = listOf(row("猫.mp4", 3_000))
        val everything = LocalFolder(LocalFolder.DISK)
        assertNull("什么都没允许", list(everything))
        shadowOf(app).grantPermissions(Manifest.permission.READ_MEDIA_AUDIO)
        assertEquals(listOf("歌.mp3", "不知道多长.flac"), list(everything)!!.map { it.name })
        shadowOf(app).grantPermissions(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
        val found = list(everything)!!
        assertEquals("短视频也收", listOf("歌.mp3", "不知道多长.flac", "猫.mp4"), found.map { it.name })
        assertEquals("content://media/external/video/media/1", found.last().uri)
        assertEquals("Music/猫.mp4", found.last().place)
        assertNotNull(runBlocking { finder.read(found.last()) })
    }

    @Test fun `each system version is asked for the right permissions`() {
        val old = listOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        val location = Manifest.permission.ACCESS_MEDIA_LOCATION
        val media = listOf(Manifest.permission.READ_MEDIA_AUDIO, Manifest.permission.READ_MEDIA_VIDEO)
        assertEquals(old, MediaAccess.permissions(24))
        assertEquals(old, MediaAccess.permissions(28))
        assertEquals(old + location, MediaAccess.permissions(29))
        assertEquals(old + location, MediaAccess.permissions(32))
        assertEquals(media + location, MediaAccess.permissions(33))
        assertEquals(media + Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED + location, MediaAccess.permissions(34))
    }

    @Test fun `partial access to videos is told apart`() {
        assertFalse(MediaAccess.of(app).any)
        shadowOf(app).grantPermissions(Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
        assertEquals(MediaAccess(audio = false, video = false, someVideos = true), MediaAccess.of(app))
        shadowOf(app).grantPermissions(Manifest.permission.READ_MEDIA_VIDEO, Manifest.permission.READ_MEDIA_AUDIO)
        assertEquals(MediaAccess(audio = true, video = true), MediaAccess.of(app))
        assertFalse("安卓 12 及以下看的是另一个权限", MediaAccess.of(app, 32).any)
        shadowOf(app).grantPermissions(Manifest.permission.READ_EXTERNAL_STORAGE)
        assertEquals(MediaAccess(audio = true, video = true), MediaAccess.of(app, 32))
    }

    /** 没有位置权限时要求原文件会直接失败，所以给了才要。 */
    @Test fun `the untouched file is requested only when allowed`() {
        val video = "content://media/external/video/media/1"
        assertEquals(video, DeviceMedia.original(app, video).toString())
        shadowOf(app).grantPermissions(Manifest.permission.ACCESS_MEDIA_LOCATION)
        assertEquals("$video?requireOriginal=1", DeviceMedia.original(app, video).toString())
        assertEquals(folder.uri, DeviceMedia.original(app, folder.uri).toString())
    }
}
