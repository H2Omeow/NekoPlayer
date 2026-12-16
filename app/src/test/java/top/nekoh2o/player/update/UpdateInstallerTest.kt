package top.nekoh2o.player.update

import android.content.Context
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import okio.Buffer
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import java.io.IOException
import java.security.MessageDigest

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = android.app.Application::class)
class UpdateInstallerTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()
    private val server = MockWebServer()
    private val apk = ByteArray(700_000) { (it % 251).toByte() }
    private val sha = MessageDigest.getInstance("SHA-256").digest(apk).joinToString("") { "%02x".format(it) }
    private val requested = mutableListOf<String>()
    private var bodies: (String) -> MockResponse = { MockResponse().setBody(Buffer().write(apk)) }
    private var facts = ApkFacts("top.nekoh2o.player", 44, setOf("ours"))

    private val direct = UpdateSource("github", "GitHub", "")
    private val mirror get() = UpdateSource("m", "镜像", server.url("/mirror/").toString())

    private fun release(sha256: String = sha, size: Long = apk.size.toLong()) = ReleaseInfo(
        version = "1.7.0", title = "", notes = "", pageUrl = "", publishedAt = "",
        apkUrl = server.url("/direct/app.apk").toString(), apkSize = size, apkSha256 = sha256
    )

    @Before
    fun setUp() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = if (request.path!!.startsWith("/mirror/")) "mirror" else "direct"
                synchronized(requested) { requested += path }
                return bodies(path)
            }
        }
        server.start()
        UpdateInstaller.client = OkHttpClient()
        UpdateInstaller.inspect = { _, _ -> facts }
        UpdateInstaller.installed = { ApkFacts("top.nekoh2o.player", 43, setOf("ours")) }
    }

    @After
    fun tearDown() {
        UpdateInstaller.reset()
        server.shutdown()
    }

    private fun fetch(release: ReleaseInfo = release(), vararg sources: UpdateSource) =
        runBlocking { UpdateInstaller.fetch(context, release, sources.toList().ifEmpty { listOf(direct) }) }

    private fun leftovers() = UpdateInstaller.fileFor(context, "1.7.0").parentFile!!.list().orEmpty().toList()

    @Test
    fun downloadsVerifiesAndReusesThePackage() {
        val file = fetch()
        assertArrayEquals(apk, file.readBytes())
        assertEquals(listOf("NekoPlayer-1.7.0.apk"), leftovers())
        // 装到一半被打断后再来：直接用下载好的，不再请求
        assertEquals(file, fetch())
        assertEquals(listOf("direct"), requested)
    }

    @Test
    fun fallsBackToTheNextSource() {
        bodies = { if (it == "direct") MockResponse().setResponseCode(502) else MockResponse().setBody(Buffer().write(apk)) }
        assertArrayEquals(apk, fetch(release(), direct, mirror).readBytes())
        assertEquals(listOf("direct", "mirror"), requested)
    }

    @Test
    fun tamperedPackageIsRejectedAndDeleted() {
        bodies = { MockResponse().setBody(Buffer().write(apk.copyOf().also { it[5] = 99 })) }
        val error = assertThrows(IOException::class.java) { fetch(release(), direct, mirror) }
        assertTrue(error.message!!.contains("校验"))
        assertEquals(emptyList<String>(), leftovers())
    }

    @Test
    fun truncatedDownloadIsNotInstalled() {
        bodies = { MockResponse().setBody(Buffer().write(apk, 0, 1000)) }
        assertThrows(IOException::class.java) { fetch(release(sha256 = "")) }
        assertEquals(emptyList<String>(), leftovers())
    }

    @Test
    fun packageMustBeOursNewerAndSignedByTheSameKey() {
        for (bad in listOf(
            ApkFacts("com.evil.app", 44, setOf("ours")),
            ApkFacts("top.nekoh2o.player", 43, setOf("ours")),
            ApkFacts("top.nekoh2o.player", 44, setOf("theirs"))
        )) {
            facts = bad
            assertThrows(IOException::class.java) { fetch(release(sha256 = "")) }
            assertEquals(emptyList<String>(), leftovers())
        }
        // 系统读不出证书时放行，由系统安装器核对
        facts = ApkFacts("top.nekoh2o.player", 44, emptySet())
        assertTrue(fetch(release(sha256 = "")).isFile)
    }

    @Test
    fun cleanUpRemovesInstalledVersionsAndPartialFiles() {
        val file = fetch()
        java.io.File(file.path + ".part").writeText("x")
        UpdateInstaller.cleanUp(context, "1.6.0")
        assertEquals(listOf(file.name), leftovers())
        UpdateInstaller.cleanUp(context, "1.7.0")
        assertFalse(file.exists())
        assertNull(UpdateInstaller.reusable(context, release()))
    }

    @Test
    fun chosenSourceGoesFirstWithoutDuplicates() {
        assertEquals(listOf("m", "github"), UpdateInstaller.order(mirror, listOf(direct, mirror)).map { it.id })
    }

    @Test
    fun digestIsReadFromTheReleaseApi() {
        val body = """{"tag_name":"v1.7.0","html_url":"h","assets":[{"name":"NekoPlayer-v1.7.0.apk","browser_download_url":"https://dl/a.apk","size":5,"digest":"sha256:$sha"}]}"""
        assertEquals(sha, UpdateChecker.parse(body).apkSha256)
        assertEquals("", UpdateChecker.parse(body.replace("sha256:$sha", "md5:abc")).apkSha256)
    }
}
