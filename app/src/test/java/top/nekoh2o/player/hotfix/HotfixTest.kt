package top.nekoh2o.player.hotfix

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
import top.nekoh2o.player.update.ApkFacts
import top.nekoh2o.player.update.ReleaseInfo
import top.nekoh2o.player.update.UpdateInstaller
import top.nekoh2o.player.update.UpdateSource
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.security.MessageDigest
import java.util.zip.GZIPOutputStream
import java.util.zip.ZipEntry
import java.util.zip.ZipOutputStream

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = android.app.Application::class)
class HotfixTest {
    private val context: Context get() = RuntimeEnvironment.getApplication()
    private val folder by lazy { File(context.cacheDir, "hotfix-test-${System.nanoTime()}") }
    private val store by lazy { HotfixStore(folder) }
    private val server = MockWebServer()
    private val answers = HashMap<String, MockResponse>()
    private val requested = mutableListOf<String>()
    private val realInspect = UpdateInstaller.inspect
    private val realInstalled = UpdateInstaller.installed
    private val realReleases = HotfixDownload.releases
    private val realClient = HotfixDownload.client
    private var facts = ApkFacts("top.nekoh2o.player", 52, setOf("ours"), "3.0.0-fix")

    private val direct = UpdateSource("github", "GitHub", "")
    private val mirror get() = UpdateSource("m", "镜像", server.url("/mirror?").toString())
    private val target get() = store.patch("3.0.0-fix")

    @Before
    fun setUp() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val path = request.path!!
                synchronized(requested) { requested += path }
                val key = (if (path.startsWith("/mirror")) "mirror:" else "") + path.substringAfterLast('/')
                return answers[key]?.clone() ?: MockResponse().setResponseCode(404)
            }
        }
        server.start()
        HotfixDownload.client = OkHttpClient()
        HotfixDownload.releases = server.url("/releases").toString()
        UpdateInstaller.inspect = { _, _ -> facts }
        UpdateInstaller.installed = { ApkFacts("top.nekoh2o.player", 51, setOf("ours"), "3.0.0") }
    }

    @After
    fun tearDown() {
        server.shutdown()
        HotfixDownload.client = realClient
        HotfixDownload.releases = realReleases
        UpdateInstaller.inspect = realInspect
        UpdateInstaller.installed = realInstalled
        folder.deleteRecursively()
    }

    private fun zip(from: String?) = ByteArrayOutputStream().also { out ->
        ZipOutputStream(out).use { zip ->
            zip.putNextEntry(ZipEntry("classes.dex")); zip.write(ByteArray(300_000) { (it % 97).toByte() })
            if (from != null) { zip.putNextEntry(ZipEntry("hotfix-from")); zip.write(from.toByteArray()) }
        }
    }.toByteArray()

    private fun gzip(bytes: ByteArray) = ByteArrayOutputStream().also { out -> GZIPOutputStream(out).use { it.write(bytes) } }.toByteArray()
    private fun sha(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes).joinToString("") { "%02x".format(it) }

    private fun publish(patch: ByteArray, prefix: String = "", sha: String = sha(patch), from: String = "\"3.0.0\"") {
        answers["${prefix}hotfix.json"] = MockResponse().setBody(
            """{"version":"3.0.0-fix","android":{"from":[$from],"name":"x","size":${patch.size},"sha256":"$sha"},"linux-x64":{"from":["3.0.0"]}}"""
        )
        answers["${prefix}NekoPlayer-v3.0.0-fix-android.patch"] = MockResponse().setBody(Buffer().write(patch))
    }

    private fun fetch(vararg sources: UpdateSource) = runBlocking {
        val release = ReleaseInfo("3.0.0-fix", "", "", "", "", "", 0, source = sources.firstOrNull() ?: direct)
        HotfixDownload.fetch(context, release, sources.toList().ifEmpty { listOf(direct) }, "3.0.0", target)
    }

    @Test
    fun patchIsUnpackedCheckedAndReadOnly() {
        val content = zip("3.0.0\n")
        publish(gzip(content))
        fetch()
        assertArrayEquals(content, target.readBytes())
        assertFalse(target.canWrite() && System.getProperty("user.name") != "root")
        assertEquals(listOf("patch.apk"), target.parentFile!!.list()!!.toList())
        // 再来一次能换掉只读的旧文件
        fetch()
        assertArrayEquals(content, target.readBytes())
    }

    @Test
    fun anotherSourceIsTriedWhenTheFirstOneFails() {
        publish(gzip(zip("3.0.0")).copyOf(1000), sha = "0".repeat(64))
        publish(gzip(zip("3.0.0")), prefix = "mirror:")
        fetch(direct, mirror)
        assertTrue(target.isFile)
        assertTrue(requested.last().startsWith("/mirror"))
    }

    @Test
    fun onlyOurOwnPatchForThisVersionIsUsed() {
        fun refused(reason: String) {
            assertThrows(reason, IOException::class.java) { fetch() }
            assertFalse(reason, target.exists() || File(target.path + ".part").exists())
        }
        val ours = facts
        publish(gzip(zip("3.0.0")))
        facts = ours.copy(certificates = setOf("theirs")); refused("别人签的名")
        facts = ours.copy(certificates = emptySet()); refused("读不出签名")
        facts = ours.copy(versionName = "3.0.0-fix.9"); refused("版本不对")
        facts = ours.copy(packageName = "com.other"); refused("不是这个软件")
        facts = ours
        publish(gzip(zip("2.9.0"))); refused("说明说能用，补丁里写的不能")
        publish(gzip(zip(null))); refused("补丁里没写")
        publish(gzip(zip("3.0.0")), sha = "0".repeat(64)); refused("哈希不对")
        publish(gzip(zip("3.0.0")) + byteArrayOf(1, 2, 3), sha = sha(gzip(zip("3.0.0")))); refused("后面多了东西")
        publish(gzip(zip("3.0.0")), from = "\"2.9.0\""); refused("不能从装着的版本打")
        answers.clear(); refused("没有补丁")
    }

    @Test
    fun fixesBelongToTheSameVersion() {
        assertTrue(Hotfix.isFixOf("3.0.0-fix", "3.0.0"))
        assertTrue(Hotfix.isFixOf("3.0.0-fix.2", "3.0.0-fix"))
        assertFalse(Hotfix.isFixOf("3.0.1-fix", "3.0.0"))
        assertFalse(Hotfix.isFixOf("3.0.1", "3.0.0"))
        assertFalse(Hotfix.isFixOf("3.0.0-pre", "3.0.0"))
        assertFalse(Hotfix.isFixOf("3.0.0-fix/../../x", "3.0.0"))
    }

    @Test
    fun brokenPatchIsDroppedAfterTwoFailedStarts() {
        assertNull(HotfixBoot.choose(store, "3.0.0"))
        target.parentFile!!.mkdirs(); target.writeText("x")
        store.write(HotfixRecord(version = "3.0.0-fix", base = "3.0.0"))
        // 装的不是它对应的版本
        assertNull(HotfixBoot.choose(store, "3.0.1"))
        repeat(5) { assertEquals("辅助进程不算次数", "3.0.0-fix", HotfixBoot.choose(store, "3.0.0", count = false)) }
        assertEquals("3.0.0-fix", HotfixBoot.choose(store, "3.0.0"))
        assertEquals("3.0.0-fix", HotfixBoot.choose(store, "3.0.0"))
        assertNull(HotfixBoot.choose(store, "3.0.0"))
        assertEquals(HotfixRecord(bad = setOf("3.0.0-fix"), rolledBack = "3.0.0-fix"), store.read())
        // 正常启动过就重新数
        store.write(HotfixRecord(version = "3.0.0-fix.2", base = "3.0.0", tries = 1, bad = setOf("3.0.0-fix")))
        store.patch("3.0.0-fix.2").apply { parentFile!!.mkdirs(); writeText("x") }
        store.update { it.copy(tries = 0) }
        repeat(2) { assertEquals("3.0.0-fix.2", HotfixBoot.choose(store, "3.0.0")) }
        assertNull(HotfixBoot.choose(store, "3.0.0"))
        assertEquals(setOf("3.0.0-fix", "3.0.0-fix.2"), store.read().bad)
    }

    @Test
    fun recordSurvivesGarbageAndMissingFiles() {
        assertEquals(HotfixRecord(), store.read())
        folder.mkdirs()
        File(folder, "state").writeText("version=../../x\nbase=3.0.0\ntries=abc\nbad=3.0.0-fix ../y\n\u0000\n")
        assertEquals(HotfixRecord(base = "3.0.0", bad = setOf("3.0.0-fix")), store.read())
        // 有记录但补丁文件没了
        store.write(HotfixRecord(version = "3.0.0-fix", base = "3.0.0"))
        assertNull(HotfixBoot.choose(store, "3.0.0"))
        store.patch("3.0.0-fix").apply { parentFile!!.mkdirs(); writeText("x") }
        store.patch("3.0.0-fix.2").apply { parentFile!!.mkdirs(); writeText("x") }
        store.clean(setOf("", "3.0.0-fix.2"))
        assertEquals(setOf("state", "3.0.0-fix.2"), folder.list()!!.toSet())
    }
}
