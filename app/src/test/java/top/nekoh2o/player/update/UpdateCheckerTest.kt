package top.nekoh2o.player.update

import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test
import top.nekoh2o.player.ui.screens.plainReleaseNotes
import java.io.IOException

/** 检查更新：版本比较、GitHub 接口解析、自动检查的节流和忽略版本。不联网。 */
class UpdateCheckerTest {

    private val release = """
        {
          "tag_name": "v1.5.3",
          "name": "NekoPlayer 1.5.3",
          "body": "# NekoPlayer v1.5.3\r\n\r\n## 修复\r\n\r\n- **视频**：不再破音\r\n- 支持 `1080P`\r\n",
          "html_url": "https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.5.3",
          "published_at": "2026-12-20T08:00:00Z",
          "draft": false,
          "prerelease": false,
          "assets": [
            {"name": "NekoPlayer-v1.5.3-windows-x64-setup.exe", "browser_download_url": "https://dl/win.exe", "size": 64000000},
            {"name": "NekoPlayer-v1.5.3.apk", "browser_download_url": "https://dl/app.apk", "size": 31500000},
            {"name": "SHA256SUMS", "browser_download_url": "https://dl/sums", "size": 900}
          ]
        }
    """.trimIndent()

    @Test
    fun comparesVersionsNumerically() {
        assertTrue(UpdateChecker.isNewer("1.5.3", "1.5.2"))
        assertTrue(UpdateChecker.isNewer("1.10.0", "1.9.9"))
        assertTrue(UpdateChecker.isNewer("v2.0", "1.99.99"))
        assertFalse(UpdateChecker.isNewer("1.5.2", "1.5.2"))
        assertFalse(UpdateChecker.isNewer("1.5", "1.5.0"))
        assertFalse(UpdateChecker.isNewer("1.5.2", "1.5.2-debug"))
        assertFalse(UpdateChecker.isNewer("1.5.1", "1.5.2"))
        // 本项目的后缀：-fix 是正式版之后的修复版，-pre 是之前的预览版
        assertTrue(UpdateChecker.isNewer("1.2.4-fix", "1.2.4"))
        assertTrue(UpdateChecker.isNewer("1.2.4-fix.2", "1.2.4-fix"))
        assertTrue(UpdateChecker.isNewer("1.2.0", "1.2.0-pre.3"))
        assertTrue(UpdateChecker.isNewer("1.2.0-pre.3", "1.2.0-pre.2"))
        assertFalse(UpdateChecker.isNewer("1.2.0-pre", "1.2.0"))
    }

    @Test
    fun parsesLatestReleaseAndPicksApk() {
        val r = UpdateChecker.parse(release)
        assertEquals("1.5.3", r.version)
        assertEquals("https://dl/app.apk", r.apkUrl)
        assertEquals(31_500_000L, r.apkSize)
        assertEquals("2026-12-20T08:00:00Z", r.publishedAt)
        assertEquals("https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.5.3", r.pageUrl)
    }

    /** 4.4 的安装包在单独的预发布里；以后万一放到一起，别的手机也不能拿错。 */
    @Test
    fun kitkatHasItsOwnPackage() {
        val apks = listOf(
            """{"name": "NekoPlayer-v1.5.3-android4.4.apk", "browser_download_url": "https://dl/kitkat.apk"}""",
            """{"name": "NekoPlayer-v1.5.3.apk", "browser_download_url": "https://dl/app.apk"}"""
        )
        for (assets in listOf(apks, apks.reversed())) {
            val body = """{"tag_name":"v1.5.3","assets":[${assets.joinToString()}]}"""
            assertEquals("https://dl/app.apk", UpdateChecker.parse(body).apkUrl)
        }
        val update = UpdateChecker.parse(release, kitkat = true)
        assertEquals("${UpdateChecker.REPO_URL}/releases/download/android4.4-v1.5.3/NekoPlayer-v1.5.3-android4.4.apk", update.apkUrl)
        assertEquals(0L, update.apkSize)
        assertEquals("", update.apkSha256)
    }

    @Test
    fun missingApkFallsBackToPage() {
        val r = UpdateChecker.parse("""{"tag_name":"v1.6.0","html_url":"https://page","assets":[]}""")
        assertEquals("", r.apkUrl)
        assertEquals("https://page", r.pageUrl)
        assertEquals("NekoPlayer 1.6.0", r.title)
    }

    @Test
    fun prereleaseIsRejected() {
        try {
            UpdateChecker.parse("""{"tag_name":"v1.6.0-beta","prerelease":true}""")
            fail("预发布版本不应提示更新")
        } catch (_: IOException) {
        }
    }

    @Test
    fun fetchesFromServerWithoutCredentials() = runBlocking {
        val server = MockWebServer()
        server.enqueue(MockResponse().setBody(release))
        server.start()
        try {
            val r = UpdateChecker(apiUrl = server.url("/latest").toString()).latest()
            assertEquals("1.5.3", r.version)
            val request = server.takeRequest()
            assertEquals(null, request.getHeader("Authorization"))
            assertEquals("application/vnd.github+json", request.getHeader("Accept"))
        } finally {
            server.shutdown()
        }
    }

    @Test
    fun httpErrorIsReported() = runBlocking {
        val server = MockWebServer()
        server.enqueue(MockResponse().setResponseCode(403).setBody("""{"message":"API rate limit exceeded"}"""))
        server.start()
        try {
            UpdateChecker(apiUrl = server.url("/latest").toString()).latest()
            fail("HTTP 403 应当抛出")
        } catch (e: IOException) {
            assertEquals("HTTP 403", e.message)
        } finally {
            server.shutdown()
        }
    }

    // ==================== 镜像 ====================

    private fun mirrorServer(apiStatus: Int): MockWebServer {
        val server = MockWebServer()
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse = when (request.path) {
                "/https://api.github.com/repos/H2Omeow/NekoPlayer/releases/latest" ->
                    if (apiStatus == 200) MockResponse().setBody(release) else MockResponse().setResponseCode(apiStatus)
                "/https://github.com/H2Omeow/NekoPlayer/releases/latest" ->
                    MockResponse().setResponseCode(302)
                        .setHeader("Location", "/https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.5.3")
                "/https://raw.githubusercontent.com/H2Omeow/NekoPlayer/v1.5.3/docs/RELEASE_v1.5.3.md" ->
                    MockResponse().setBody("# NekoPlayer v1.5.3\n\n- 镜像里的说明\n")
                else -> MockResponse().setResponseCode(404)
            }
        }
        server.start()
        return server
    }

    @Test
    fun mirrorThatProxiesTheApiIsUsedDirectly() = runBlocking {
        val server = mirrorServer(apiStatus = 200)
        try {
            val mirror = UpdateSource("m", "mirror", server.url("/").toString())
            val r = UpdateChecker().latest(mirror)
            assertEquals("1.5.3", r.version)
            assertEquals("2026-12-20T08:00:00Z", r.publishedAt)
            assertEquals(mirror, r.source)
            assertEquals(server.url("/").toString() + "https://dl/app.apk", r.downloadUrl())
            assertEquals("https://dl/app.apk", r.downloadUrl(UpdateChecker.DIRECT))
        } finally {
            server.shutdown()
        }
    }

    @Test
    fun mirrorWithoutApiFallsBackToRedirectAndRawNotes() = runBlocking {
        // 如 ghfast.top：接口 403，但「最新版本」页 302 到 tag，原始文件能读
        val server = mirrorServer(apiStatus = 403)
        try {
            val prefix = server.url("/").toString()
            val r = UpdateChecker().latest(UpdateSource("m", "mirror", prefix))
            assertEquals("1.5.3", r.version)
            assertEquals("", r.publishedAt)
            assertEquals("# NekoPlayer v1.5.3\n\n- 镜像里的说明", r.notes)
            assertEquals(
                prefix + "https://github.com/H2Omeow/NekoPlayer/releases/download/v1.5.3/NekoPlayer-v1.5.3.apk",
                r.downloadUrl()
            )
        } finally {
            server.shutdown()
        }
    }

    @Test
    fun autoModeTriesSourcesInOrder() = runBlocking {
        // 第一个来源什么都返回 503（接口和备用方式都失败），应当接着试下一个
        val broken = MockWebServer().apply {
            dispatcher = object : Dispatcher() {
                override fun dispatch(request: RecordedRequest) = MockResponse().setResponseCode(503)
            }
            start()
        }
        val mirror = mirrorServer(apiStatus = 200)
        try {
            val viaMirror = UpdateSource("m", "mirror", mirror.url("/").toString())
            val r = UpdateChecker().latest(listOf(UpdateSource("broken", "broken", broken.url("/").toString()), viaMirror))
            assertEquals(viaMirror, r.source)
            try {
                UpdateChecker(apiUrl = broken.url("/api").toString()).latest(listOf(UpdateChecker.DIRECT))
                fail("直连 503 应当抛出")
            } catch (e: IOException) {
                assertEquals("HTTP 503", e.message)
            }
        } finally {
            broken.shutdown()
            mirror.shutdown()
        }
    }

    @Test
    fun customMirrorPrefixIsValidated() {
        assertEquals("https://example.com/", UpdateChecker.normalizePrefix(" https://example.com "))
        assertEquals("https://example.com/gh/", UpdateChecker.normalizePrefix("https://example.com/gh/"))
        assertEquals(null, UpdateChecker.normalizePrefix("example.com"))
        assertEquals(null, UpdateChecker.normalizePrefix("https://"))
        assertEquals(null, UpdateChecker.normalizePrefix("https://exa mple.com"))
    }

    @Test
    fun tagIsReadFromRedirect() {
        assertEquals("v1.5.3", UpdateChecker.tagFrom("/https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.5.3"))
        assertEquals("v1.5.3", UpdateChecker.tagFrom("https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.5.3?x=1"))
        assertEquals(null, UpdateChecker.tagFrom("https://github.com/H2Omeow/NekoPlayer/releases/latest"))
    }

    @Test
    fun sourceSettingDecidesWhatToTry() {
        val auto = UpdateManager.sourcesFor(UpdateManager.SourceSetting())
        assertEquals(listOf("github", "gh-proxy", "ghfast", "gh-proxy-org"), auto.map { it.id })
        // 自动只试内置来源；填过的自定义镜像出现在下载源菜单里
        val withCustom = UpdateManager.SourceSetting(customPrefix = "https://my.mirror/")
        assertEquals(auto, UpdateManager.sourcesFor(withCustom))
        assertEquals("https://my.mirror/", UpdateManager.allSources(withCustom).last().prefix)
        assertEquals(listOf("ghfast"), UpdateManager.sourcesFor(UpdateManager.SourceSetting("ghfast")).map { it.id })
        assertEquals(
            listOf("custom"),
            UpdateManager.sourcesFor(UpdateManager.SourceSetting(UpdateManager.SOURCE_CUSTOM, "https://my.mirror/")).map { it.id }
        )
        // 选了自定义却没填地址，或设置里是已下架的镜像：退回自动
        assertEquals(auto, UpdateManager.sourcesFor(UpdateManager.SourceSetting(UpdateManager.SOURCE_CUSTOM)))
        assertEquals(auto, UpdateManager.sourcesFor(UpdateManager.SourceSetting("removed-mirror")))
    }

    @Test
    fun autoCheckRunsEveryTimeTheAppIsOpened() {
        val minute = 60_000L
        assertTrue(UpdateManager.shouldAutoCheck(true, newlyOpened = true, elapsedMs = null))
        assertTrue(UpdateManager.shouldAutoCheck(true, newlyOpened = true, elapsedMs = minute))
        // 只是切出去又切回来：隔得久才再查
        assertFalse(UpdateManager.shouldAutoCheck(true, newlyOpened = false, elapsedMs = minute))
        assertTrue(UpdateManager.shouldAutoCheck(true, newlyOpened = false, elapsedMs = 90 * minute))
        assertFalse(UpdateManager.shouldAutoCheck(false, newlyOpened = true, elapsedMs = null))
    }

    @Test
    fun ignoredVersionDoesNotPromptButNewerOneDoes() {
        assertTrue(UpdateManager.shouldPrompt("1.5.3", "1.5.2", null))
        assertFalse(UpdateManager.shouldPrompt("1.5.3", "1.5.2", "1.5.3"))
        assertTrue(UpdateManager.shouldPrompt("1.5.4", "1.5.2", "1.5.3"))
        assertFalse(UpdateManager.shouldPrompt("1.5.2", "1.5.2", null))
    }

    @Test
    fun releaseNotesBecomeReadablePlainText() {
        val notes = plainReleaseNotes(UpdateChecker.parse(release).notes)
        assertEquals("修复\n\n• 视频：不再破音\n• 支持 1080P", notes)
    }
}
