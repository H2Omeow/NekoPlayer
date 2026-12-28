package top.nekoh2o.player.extension

import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPOutputStream
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okhttp3.mockwebserver.SocketPolicy
import okio.Buffer
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import top.nekoh2o.player.asr.AsrModel
import top.nekoh2o.player.update.UpdateSource

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class ExtensionTest {
    @get:Rule
    val temporary = TemporaryFolder()

    private val server = MockWebServer()
    private val model = kotlin.random.Random(1).nextBytes(300_000)
    private val library = ByteArray(200_000) { (it / 100).toByte() }
    /** 路径 → 内容；没有的返回 404。 */
    private val served = HashMap<String, ByteArray>()
    private val asked = java.util.Collections.synchronizedList(ArrayList<String>())
    /** 这些路径第一次只给一半就断开。 */
    private val broken = java.util.Collections.synchronizedSet(HashSet<String>())
    /** 接着给时状态码也写 200，魔搭的小文件就是这样。 */
    private var plainOk = false
    /** 坏镜像给的网页，默认写明长度。 */
    private var page: () -> MockResponse = { MockResponse().setBody(PAGE) }
    private val dir by lazy { File(temporary.root, "extensions/asr-1") }

    @Before
    fun setUp() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val range = request.getHeader("Range")
                asked += request.path + (range?.let { " $it" } ?: "")
                if (request.path!!.startsWith("/bad/")) return page()
                val all = served[request.path] ?: return MockResponse().setResponseCode(404)
                val from = range?.removePrefix("bytes=")?.removeSuffix("-")?.toInt() ?: 0
                val body = Buffer().write(all, from, all.size - from)
                val response = MockResponse().setBody(body).setResponseCode(if (range == null || plainOk) 200 else 206)
                if (range != null) response.setHeader("Content-Range", "bytes $from-${all.size - 1}/${all.size}")
                if (broken.remove(request.path)) response.setSocketPolicy(SocketPolicy.DISCONNECT_DURING_RESPONSE_BODY)
                return response
            }
        }
        server.start()
        served["/ms/model.onnx"] = model
        served["/gh/model.onnx.gz"] = gz(model)
        served["/gh/x-lib.so.gz"] = gz(library)
    }

    @After
    fun tearDown() = server.shutdown()

    private fun gz(bytes: ByteArray) = ByteArrayOutputStream().also { out -> GZIPOutputStream(out).use { it.write(bytes) } }.toByteArray()
    private fun sha(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }
    private fun file(name: String, asset: String, bytes: ByteArray, url: String = "") =
        ExtensionFile(name, bytes.size.toLong(), sha(bytes), asset, gz(bytes).size.toLong(), sha(gz(bytes)), url)

    private val files by lazy {
        listOf(file("lib.so", "x-lib.so.gz", library), file("model.onnx", "model.onnx.gz", model, server.url("/ms/model.onnx").toString()))
    }

    private fun download(vararg mirrors: String = arrayOf("")) = ExtensionDownload(
        dir, server.url("/gh/").toString(), files, OkHttpClient.Builder().readTimeout(3, TimeUnit.SECONDS).build(),
        { mirrors.map { UpdateSource("m$it", it, it) } }, retryDelayMs = 1
    )

    private fun extension(metered: () -> Boolean = { false }, space: Long = 10L shl 30, blocked: String? = null) = Extension(
        { "名字" }, dir, blocked, download(), CoroutineScope(SupervisorJob() + Dispatchers.IO), metered, { space }
    )

    private fun Extension.await(match: (ExtensionState) -> Boolean) = runBlocking { withTimeout(20_000) { state.first(match) } }

    private fun assertComplete() {
        assertArrayEquals(model, File(dir, "model.onnx").readBytes())
        assertArrayEquals(library, File(dir, "lib.so").readBytes())
        assertEquals("下到一半的文件不留着", setOf("model.onnx", "lib.so"), dir.list()!!.toSet())
    }

    @Test
    fun `model comes from modelscope and libraries from the release`() = runBlocking {
        val download = download()
        assertFalse(download.installed())
        download.run {}
        assertTrue(download.installed())
        assertEquals(download.total, download.received())
        assertEquals(listOf("/gh/x-lib.so.gz", "/ms/model.onnx"), asked.toList())
        assertFalse("识别库要设成只读", File(dir, "lib.so").canWrite())
        assertComplete()
        asked.clear()
        download().run {}
        assertTrue("下好的不再下", asked.isEmpty())
    }

    @Test
    fun `a broken connection resumes where it stopped`() = runBlocking {
        broken += "/ms/model.onnx"
        download().run {}
        assertEquals(3, asked.size)
        assertTrue(asked.toString(), asked[2].startsWith("/ms/model.onnx bytes="))
        assertComplete()
    }

    @Test
    fun `a source that resumes with status 200 still resumes`() = runBlocking {
        plainOk = true
        served.remove("/gh/model.onnx.gz")
        broken += "/ms/model.onnx"
        download().run {}
        assertEquals(3, asked.size)
        assertComplete()
    }

    @Test
    fun `an unreachable or wrong first source falls back to the release`() = runBlocking {
        served["/ms/model.onnx"] = ByteArray(model.size)
        download().run {}
        assertEquals("/gh/model.onnx.gz", asked.last())
        assertComplete()
        dir.deleteRecursively()
        served.remove("/ms/model.onnx")
        download().run {}
        assertComplete()
    }

    @Test
    fun `a web page from a bad mirror does not spoil the next source`() {
        val bad = server.url("/bad/").toString()
        val pages = listOf(
            { MockResponse().setBody(PAGE) },
            { MockResponse().setChunkedBody(PAGE, 100) },
            // 网页给到一半断开
            { MockResponse().setChunkedBody(PAGE, 100).setSocketPolicy(SocketPolicy.DISCONNECT_DURING_RESPONSE_BODY) }
        )
        served.remove("/ms/model.onnx")
        for (next in pages) {
            page = next
            asked.clear()
            runBlocking { download(bad, "").run {} }
            assertComplete()
            assertEquals("好的来源只下一遍，而且从头下", listOf("/gh/x-lib.so.gz", "/gh/model.onnx.gz"), asked.filter { it.startsWith("/gh/") })
            dir.deleteRecursively()
        }
    }

    @Test
    fun `a web page with a length leaves the finished part alone`() = runBlocking {
        served.remove("/ms/model.onnx")
        dir.mkdirs()
        File(dir, "model.onnx.gz.part").writeBytes(gz(model).copyOf(100_000))
        download(server.url("/bad/").toString(), "").run {}
        assertTrue(asked.toString(), asked.contains("/gh/model.onnx.gz bytes=100000-"))
        assertComplete()
    }

    @Test
    fun `mirrors that change the files are skipped and nothing bad is kept`() {
        served["/gh/x-lib.so.gz"] = gz(ByteArray(library.size)).copyOf(gz(library).size)
        try {
            runBlocking { download().run {} }
            fail("哈希不对不能算成功")
        } catch (_: java.io.IOException) {}
        assertFalse(File(dir, "lib.so").exists())
        assertEquals(0L, download().received())
    }

    @Test
    fun `state is rebuilt from the folder after a restart`() {
        assertEquals(ExtensionState.Missing, extension().state.value)
        dir.mkdirs()
        File(dir, "model.onnx.part").writeBytes(model.copyOf(100_000))
        assertEquals(ExtensionState.Paused(100_000, download().total), extension().state.value)
        val again = extension()
        again.start(false)
        again.await { it == ExtensionState.Ready }
        assertTrue("接着下的", asked.contains("/ms/model.onnx bytes=100000-"))
        assertEquals(ExtensionState.Ready, extension().state.value)
        again.delete()
        again.await { it == ExtensionState.Missing }
        runBlocking { withTimeout(5_000) { while (dir.exists()) kotlinx.coroutines.delay(10) } }
    }

    @Test
    fun `mobile data stops the download until allowed`() {
        val mobile = extension(metered = { true })
        mobile.start(false)
        val stopped = mobile.await { it is ExtensionState.Paused } as ExtensionState.Paused
        assertTrue(stopped.reason.isNotEmpty())
        mobile.start(true)
        mobile.await { it == ExtensionState.Ready }
        assertComplete()
    }

    @Test
    fun `failures full storage and unsupported devices are explained`() {
        served.clear()
        val offline = extension()
        offline.start(false)
        assertTrue((offline.await { it is ExtensionState.Paused } as ExtensionState.Paused).reason.isNotEmpty())
        val full = extension(space = 100L shl 20)
        full.start(false)
        assertTrue((full.state.value as ExtensionState.Paused).reason.contains("200 MB"))
        val old = extension(blocked = "太旧")
        old.start(false)
        assertEquals(ExtensionState.Unsupported("太旧"), old.state.value)
    }

    @Test
    fun `files may sit in a folder inside`() = runBlocking {
        served["/gh/x-words.gz"] = gz(library)
        val download = ExtensionDownload(
            dir, server.url("/gh/").toString(), listOf(file("tokenizer/words", "x-words.gz", library)), OkHttpClient(), { listOf(UpdateSource("m", "", "")) }, 1
        )
        download.run {}
        assertTrue(download.installed())
        assertArrayEquals(library, File(dir, "tokenizer/words").readBytes())
        assertEquals(listOf("tokenizer"), dir.list()!!.toList())
    }

    @Test
    fun `downloading several together needs room for all of them`() {
        val each = extension(space = 300L shl 20)
        assertEquals(200_000_000L, each.need)
        each.start(false, need = 400_000_000)
        assertTrue((each.state.value as ExtensionState.Paused).reason.contains("400 MB"))
        each.start(false)
        each.await { it == ExtensionState.Ready }
        assertEquals(0L, each.need)
        assertEquals("1.0 GB", extensionSize(1_010_000_000))
        assertEquals("250 MB", extensionSize(251_000_000))
    }

    @Test
    fun `big models are only for 64 bit devices and need the standard one`() {
        assertEquals(listOf(true, true, false, false), listOf("arm64-v8a", "x86_64", "armeabi-v7a", "x86").map(AsrSupport::big))
        val ready = ExtensionState.Ready
        assertEquals(emptyList<AsrModel>(), Extensions.ready(mapOf(AsrModel.SENSE to ExtensionState.Missing, AsrModel.NANO to ready)))
        assertEquals(listOf(AsrModel.SENSE, AsrModel.QWEN), Extensions.ready(mapOf(AsrModel.SENSE to ready, AsrModel.NANO to ExtensionState.Missing, AsrModel.QWEN to ready)))
    }

    @Test
    fun `which devices are supported`() {
        for (abi in listOf("arm64-v8a", "armeabi-v7a", "x86_64")) for (sdk in 21..35) assertNull("$abi $sdk", AsrSupport.blocked(sdk, abi))
        for (sdk in 21..23) assertNotNull("x86 的库在 $sdk 上加载不了", AsrSupport.blocked(sdk, "x86"))
        assertNull(AsrSupport.blocked(24, "x86"))
        assertNotNull(AsrSupport.blocked(19, "armeabi-v7a"))
        assertNotNull(AsrSupport.blocked(34, "riscv64"))
        assertNotNull(AsrSupport.blocked(34, ""))
    }

    @Test
    fun `the bundled manifest matches the shared one and covers every android build`() {
        val root = generateSequence(File("").absoluteFile) { it.parentFile }.first { File(it, "tools/extensions/asr-1.json").isFile }
        val shared = File(root, "tools/extensions/asr-1.json").readText()
        assertEquals(shared, File(root, "app/src/main/assets/${AsrManifest.ASSET}").readText())
        val manifest = AsrManifest.parse(shared)
        for (abi in listOf("arm64-v8a", "armeabi-v7a", "x86", "x86_64")) assertEquals("libsherpa-onnx-jni.so", manifest.libs["android-$abi"]!!.last().name)
        assertEquals("libonnxruntime.so", manifest.libs["android-x86"]!!.first().name)
        assertTrue(manifest.model.all { it.url.startsWith("https://modelscope.cn/") })
        assertEquals(setOf("nano", "qwen"), manifest.more.keys)
        for ((id, files) in manifest.more) {
            assertNotNull(AsrModel.of(id))
            assertTrue(files.all { it.url.startsWith("https://modelscope.cn/") && it.asset.startsWith("$id-") })
        }
    }

    private companion object {
        val PAGE = "<html>出错了</html>".repeat(200)
    }
}
