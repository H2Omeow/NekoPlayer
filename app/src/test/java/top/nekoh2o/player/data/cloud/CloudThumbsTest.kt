package top.nekoh2o.player.data.cloud

import android.app.Application
import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode

/** 拼一个只有资源的 Windows 程序。桌面端的测试里是同一个拼法。 */
internal fun fakeProgram(icons: List<Pair<Int, ByteArray>>, plus: Boolean = false): ByteArray {
    val base = 0x1000
    val directories = 16 + 8 * 2
    // 根目录、两类各一层名字、每个图标和图标组各一层语言、数据项、数据
    val out = ByteBuffer.allocate(64 * 1024 + icons.sumOf { it.second.size }).order(ByteOrder.LITTLE_ENDIAN)
    fun directory(at: Int, rows: List<Pair<Int, Int>>) {
        out.putShort(at + 14, rows.size.toShort())
        rows.forEachIndexed { i, (id, target) -> out.putInt(at + 16 + i * 8, id); out.putInt(at + 20 + i * 8, target) }
    }
    val dir = 0x80000000.toInt()
    val names = directories
    val group = names + 16 + icons.size * 8
    val langs = group + 24
    val entries = langs + (icons.size + 1) * 24
    var data = entries + (icons.size + 1) * 16
    directory(0, listOf(3 to (names or dir), 14 to (group or dir)))
    directory(names, icons.indices.map { it + 1 to ((langs + it * 24) or dir) })
    directory(group, listOf(1 to ((langs + icons.size * 24) or dir)))
    val table = ByteBuffer.allocate(6 + icons.size * 14).order(ByteOrder.LITTLE_ENDIAN).putShort(0).putShort(1).putShort(icons.size.toShort())
    icons.forEachIndexed { i, (size, bytes) ->
        table.put((size and 0xFF).toByte()).put((size and 0xFF).toByte()).putShort(0).putShort(1).putShort(32).putInt(bytes.size).putShort((i + 1).toShort())
    }
    (icons.map { it.second } + table.array()).forEachIndexed { i, bytes ->
        directory(langs + i * 24, listOf(1033 to entries + i * 16))
        out.putInt(entries + i * 16, base + data).putInt(entries + i * 16 + 4, bytes.size)
        bytes.forEachIndexed { n, value -> out.put(data + n, value) }
        data += bytes.size
    }
    val optional = if (plus) 240 else 224
    val start = 0x200
    val file = ByteBuffer.allocate(start + data).order(ByteOrder.LITTLE_ENDIAN)
    file.putShort(0, 0x5A4D).putInt(0x3C, 64).putInt(64, 0x4550).putShort(70, 1).putShort(84, optional.toShort())
    file.putShort(88, if (plus) 0x20B else 0x10B).putInt(88 + (if (plus) 112 else 96) + 16, base)
    val section = 88 + optional
    file.putInt(section + 8, data).putInt(section + 12, base).putInt(section + 16, data).putInt(section + 20, start)
    file.position(start)
    file.put(out.array(), 0, data)
    return file.array()
}

/** 上半红、下半绿、左上角透明的老式图标。 */
internal fun oldIcon(size: Int, bits: Int): ByteArray {
    val stride = (size * bits + 31) / 32 * 4
    val mask = (size + 31) / 32 * 4
    val palette = if (bits <= 8) 1 shl bits else 0
    val out = ByteBuffer.allocate(40 + palette * 4 + (stride + mask) * size).order(ByteOrder.LITTLE_ENDIAN)
    out.putInt(40).putInt(size).putInt(size * 2).putShort(1).putShort(bits.toShort())
    if (palette > 0) out.putInt(40, 0x0000FF00).putInt(44, 0x00FF0000)
    for (y in 0 until size) for (x in 0 until size) {
        val red = y < size / 2
        val at = 40 + palette * 4 + (size - 1 - y) * stride
        when (bits) {
            32 -> out.putInt(at + x * 4, if (red) 0x00FF0000 else 0x0000FF00)
            24 -> out.put(at + x * 3 + 1, if (red) 0 else -1).put(at + x * 3 + 2, if (red) -1 else 0)
            else -> if (red) (at + x * bits / 8).let { out.put(it, (out.get(it).toInt() or (1 shl (8 - bits - x * bits % 8))).toByte()) }
        }
    }
    out.put(40 + palette * 4 + stride * size + (size - 1) * mask, 0x80.toByte())
    return out.array()
}

@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [34], manifest = Config.NONE, application = Application::class)
class CloudThumbsTest {
    @get:Rule val folder = TemporaryFolder()
    private val context get() = RuntimeEnvironment.getApplication()

    private fun image(width: Int, height: Int, color: Int, format: Bitmap.CompressFormat = Bitmap.CompressFormat.PNG): ByteArray {
        val bitmap = Bitmap.createBitmap(width, height, Bitmap.Config.ARGB_8888).apply { eraseColor(color) }
        return ByteArrayOutputStream().also { bitmap.compress(format, 90, it) }.toByteArray()
    }

    private fun make(name: String, bytes: ByteArray): Bitmap? {
        val file = File(folder.root, name).apply { writeBytes(bytes) }
        val made = runBlocking { CloudThumbs.make(context, Uri.fromFile(file), name) } ?: return null
        assertTrue(made.size <= CloudThumbs.MAX_BYTES)
        return CloudThumbs.decode(made)!!.also { assertTrue(maxOf(it.width, it.height) <= 256) }
    }

    @Test fun programIconsComeFromTheBiggestOne() {
        for (plus in listOf(false, true)) {
            val exe = fakeProgram(listOf(16 to oldIcon(16, 32), 0 to image(256, 256, Color.BLUE), 32 to oldIcon(32, 32)), plus)
            val icon = make("a.exe", exe)!!
            assertEquals(256, icon.width)
            assertTrue(Color.blue(icon.getPixel(128, 128)) > 200)
        }
    }

    @Test fun oldIconsOfEveryDepthAreDrawnWithTheirMask() {
        for (bits in listOf(1, 4, 8, 24, 32)) {
            val icon = PeIcon.decode(oldIcon(32, bits))!!
            assertEquals("$bits", 0, icon.argb[0])
            assertEquals("$bits", 0xFFFF0000.toInt(), icon.argb[5])
            assertEquals("$bits", 0xFF00FF00.toInt(), icon.argb[32 * 31 + 31])
        }
    }

    @Test fun brokenProgramsHaveNoIconButNeverCrash() {
        val exe = fakeProgram(listOf(32 to oldIcon(32, 32)))
        val random = java.util.Random(3)
        repeat(400) {
            val bad = exe.copyOf(if (it % 2 == 0) exe.size else random.nextInt(exe.size))
            repeat(12) { if (bad.isNotEmpty()) bad[random.nextInt(minOf(bad.size, 1200))] = random.nextInt(256).toByte() }
            runCatching { PeIcon.read(FileBytes(bad)) }.onFailure { error -> assertTrue("$error", error is Exception) }
        }
        assertNull(make("b.exe", ByteArray(0)))
        assertNull(make("c.exe", "MZ 不是程序".toByteArray()))
        // 目录指回自己，不能转圈
        val loop = exe.copyOf().also { ByteBuffer.wrap(it).order(ByteOrder.LITTLE_ENDIAN).putInt(0x200 + 20, 0x80000000.toInt()) }
        runCatching { PeIcon.read(FileBytes(loop)) }
    }

    @Test fun officeFilesUseTheirOwnPicture() {
        fun zip(vararg files: Pair<String, ByteArray>) = ByteArrayOutputStream().also { out ->
            ZipOutputStream(out).use { zip -> files.forEach { (name, bytes) -> zip.putNextEntry(ZipEntry(name)); zip.write(bytes); zip.closeEntry() } }
        }.toByteArray()
        val picture = image(400, 300, Color.GREEN, Bitmap.CompressFormat.JPEG)
        val shown = make("报告.pptx", zip("ppt/slides/1.xml" to ByteArray(3000), "docProps/thumbnail.jpeg" to picture))!!
        assertEquals(256 to 192, shown.width to shown.height)
        assertNull(make("空.docx", zip("word/document.xml" to ByteArray(10))))
        assertNull(make("坏.xlsx", zip("docProps/thumbnail.jpeg" to picture).copyOf(500)))
        // 目录里写的大小是假的，解开以后很大：到上限就停
        assertNull(ZipPeek(FileBytes(zip("a" to ByteArray(200_000)))).read("a", 100_000))
        assertArrayEquals(ByteArray(5), ZipPeek(FileBytes(zip("a" to ByteArray(5)))).read("a", 100_000))
    }

    @Test fun picturesShrinkAndKeepTheirShape() {
        val wide = make("a.png", image(1600, 900, Color.RED))!!
        assertEquals(256 to 144, wide.width to wide.height)
        assertNull(make("b.png", "坏的".toByteArray()))
    }

    @Test fun seeThroughPicturesStaySeeThrough() {
        assertEquals(0, Color.alpha(make("a.png", image(300, 300, Color.TRANSPARENT))!!.getPixel(9, 9)))
    }

    @Test fun textIsReadInItsOwnEncoding() {
        assertEquals("你好", CloudThumbs.readableText("你好".toByteArray(charset("GB18030"))))
        assertEquals("你好", CloudThumbs.readableText("\uFEFF你好".toByteArray()))
        assertEquals("你好", CloudThumbs.readableText(byteArrayOf(-1, -2) + "你好".toByteArray(Charsets.UTF_16LE)))
        // 正好把一个字截成两半
        assertEquals("你", CloudThumbs.readableText("你好".toByteArray().copyOf(5)))
        assertNull(CloudThumbs.readableText(byteArrayOf(0, 1, 2, 3)))
        assertNull(CloudThumbs.readableText(" \n ".toByteArray()))
        assertNotNull(make("说明.md", "# 标题\n\n第一行\n第二行".toByteArray()))
        assertNull(make("a.txt", ByteArray(0)))
    }

    @Test fun blackFramesAreRecognised() {
        fun plain(color: Int) = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888).apply { eraseColor(color) }
        assertTrue(CloudThumbs.dark(plain(Color.rgb(9, 9, 9))))
        assertFalse(CloudThumbs.dark(plain(Color.rgb(90, 9, 9))))
    }

    @Test fun filesWithNothingToShowGiveNothing() {
        for (name in listOf("a.zip", "a.torrent", "没有扩展名", "a.apk", "a.mp3", "a.mp4")) assertNull(name, make(name, ByteArray(40) { 1 }))
    }

    @Test fun oldFilesAreFilledOnlyFromFilesAlreadyOnThePhone() = runBlocking {
        val server = MockWebServer().apply { start() }
        val live = CloudApi.base
        CloudApi.base = server.url("").toString().trimEnd('/')
        try {
            var answer = """{"code":0,"data":{"thumb":"/cloud/thumb/x"}}"""
            server.dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest) = MockResponse().setBody(answer)
            }
            val file = File(folder.root, "旧.txt").apply { writeText("内容") }
            fun cloud(id: String, size: Long = file.length()) = CloudFile(id, "旧.txt", size, "custom", 1)
            fun task(id: String) = CloudTransfer(1, "旧.txt", file.length(), false, fileId = id, uri = Uri.fromFile(file).toString(), phase = TransferPhase.DONE)
            val files = listOf(cloud("t1"), cloud("没下载过"), cloud("t2").copy(thumb = "有了"), cloud("t3").copy(savedFrom = "public"), cloud("t4", 999))
            val tasks = listOf(task("t1"), task("t2"), task("t3"), task("t4"))
            assertEquals(1, CloudThumbs.fill(context, files, tasks))
            assertEquals("/files/t1/thumb", server.takeRequest().path)
            assertEquals("试过的不再试", 0, CloudThumbs.fill(context, files, tasks))
            assertEquals(1, server.requestCount)
            // 老服务器没有这个接口
            answer = "<html>"
            assertFalse(CloudThumbs.send(context, Uri.fromFile(file), "旧.txt", "t9"))
        } finally {
            CloudApi.base = live
            server.shutdown()
        }
    }

    @Test fun kindsFollowTheExtensionThenTheCategory() {
        assertEquals(
            listOf(FileKind.APK, FileKind.PROGRAM, FileKind.ARCHIVE, FileKind.TORRENT, FileKind.FONT, FileKind.SLIDES, FileKind.VIDEO, FileKind.OTHER, FileKind.OTHER),
            listOf("a.APK", "b.exe", "c.7z", "d.torrent", "e.ttf", "f.pptx").map { FileKind.of(it) } + FileKind.of("没有", "video") + FileKind.of("g.未知") + FileKind.of("zip")
        )
    }

    @Test fun onlyOurOwnThumbnailAddressesAreUsed() {
        assertEquals(CloudApi.base + "/cloud/thumb/abcdefghijklmnopqrstuvwx", cloudThumbUrl("/cloud/thumb/abcdefghijklmnopqrstuvwx"))
        for (bad in listOf("", "https://x.com/a.png", "/cloud/thumb/../../x", "//x.com/cloud/thumb/abcdefghijklmnopqrst")) assertEquals("", cloudThumbUrl(bad))
    }
}
