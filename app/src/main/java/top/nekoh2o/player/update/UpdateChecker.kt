package top.nekoh2o.player.update

import android.os.Build
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import java.io.IOException
import java.util.concurrent.TimeUnit
import top.nekoh2o.player.data.net.withModernRoots

/**
 * 从哪里取更新：GitHub 直连，或「前缀 + 完整 GitHub 地址」形式的镜像站。
 * 镜像在国内通常比直连快，但它们经常失效，所以内置几个并允许自定义。
 */
data class UpdateSource(val id: String, val label: String, val prefix: String) {
    val isDirect: Boolean get() = prefix.isEmpty()
    fun wrap(url: String): String = if (prefix.isEmpty()) url else prefix + url
}

/** GitHub Releases 上的一个正式版本。 */
data class ReleaseInfo(
    /** 去掉前缀 v 的版本号，如 1.5.3。 */
    val version: String,
    val title: String,
    /** 更新说明（Markdown 原文）。 */
    val notes: String,
    /** Release 页面（GitHub 原地址），找不到 APK 时让用户自己去下。 */
    val pageUrl: String,
    /** ISO-8601，如 2026-12-13T07:04:52Z；走镜像备用方式时拿不到，为空。 */
    val publishedAt: String,
    /** APK 的 GitHub 原地址；下载时再按所选来源套镜像。 */
    val apkUrl: String,
    val apkSize: Long,
    /** APK 的 SHA-256（小写十六进制）；接口没给时为空。 */
    val apkSha256: String = "",
    /** 这次检查成功用的来源，默认下载也走它。 */
    val source: UpdateSource = UpdateChecker.DIRECT
) {
    fun downloadUrl(via: UpdateSource = source): String = via.wrap(apkUrl.ifEmpty { pageUrl })
}

/**
 * 检查新版本：读 GitHub 上最新的正式 Release（草稿和预发布不算）。
 *
 * 每个来源先请求 Releases 接口；镜像不代理接口时（如 ghfast.top 返回 403），
 * 改为读「最新版本」页的跳转得到 tag，再从仓库原始文件取这一版的 docs/RELEASE_<tag>.md。
 * 只读公开接口、不带任何凭据。
 */
class UpdateChecker(
    private val client: OkHttpClient = defaultClient(),
    private val repoUrl: String = REPO_URL,
    private val apiUrl: String = LATEST_API,
    private val rawBase: String = RAW_BASE,
    /** 安卓 4.4 要用单独编译的安装包。 */
    private val kitkat: Boolean = Build.VERSION.SDK_INT in 1..20
) {
    @Serializable
    private data class Asset(
        val name: String = "",
        @SerialName("browser_download_url") val url: String = "",
        val size: Long = 0,
        val digest: String? = null
    )

    @Serializable
    private data class Release(
        @SerialName("tag_name") val tag: String = "",
        val name: String? = null,
        val body: String? = null,
        @SerialName("html_url") val htmlUrl: String = "",
        @SerialName("published_at") val publishedAt: String? = null,
        val draft: Boolean = false,
        val prerelease: Boolean = false,
        val assets: List<Asset> = emptyList()
    )

    /** 按顺序尝试各来源，第一个成功的为准；全部失败时抛出最后一个错误。 */
    suspend fun latest(sources: List<UpdateSource>): ReleaseInfo {
        require(sources.isNotEmpty())
        var last: Exception? = null
        for (source in sources) {
            try {
                return latest(source)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                last = e
            }
        }
        throw last!!
    }

    suspend fun latest(source: UpdateSource = DIRECT): ReleaseInfo = withContext(Dispatchers.IO) {
        try {
            parse(get(source.wrap(apiUrl), json = true), kitkat).copy(source = source)
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            if (source.isDirect) throw e
            viaRedirect(source)
        }
    }

    /** 镜像不代理接口时的备用方式：tag 从「最新版本」页的跳转里读，说明从仓库原始文件取。 */
    private fun viaRedirect(source: UpdateSource): ReleaseInfo {
        val noRedirect = client.newBuilder().followRedirects(false).followSslRedirects(false).build()
        val request = Request.Builder().url(source.wrap("$repoUrl/releases/latest")).header("User-Agent", UA).build()
        val tag = noRedirect.newCall(request).execute().use { response ->
            tagFrom(response.header("Location").orEmpty()) ?: tagFrom(response.request.url.toString())
        } ?: throw IOException("镜像没有返回版本号")
        val version = tag.removePrefix("v").removePrefix("V")
        val notes = runCatching { get(source.wrap("$rawBase/$tag/docs/RELEASE_$tag.md"), json = false) }
            .getOrDefault("")
        return ReleaseInfo(
            version = version,
            title = "NekoPlayer $version",
            notes = notes.trim(),
            pageUrl = "$repoUrl/releases/tag/$tag",
            publishedAt = "",
            apkUrl = if (kitkat) kitkatApk(tag) else "$repoUrl/releases/download/$tag/NekoPlayer-$tag.apk",
            apkSize = 0,
            source = source
        )
    }

    private fun get(url: String, json: Boolean): String {
        val request = Request.Builder().url(url).header("User-Agent", UA).apply {
            if (json) header("Accept", "application/vnd.github+json")
        }.build()
        return client.newCall(request).execute().use { response ->
            val body = response.body?.string().orEmpty()
            if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
            body
        }
    }

    companion object {
        const val REPO_URL = "https://github.com/H2Omeow/NekoPlayer"
        const val RELEASES_URL = "$REPO_URL/releases"
        const val LATEST_API = "https://api.github.com/repos/H2Omeow/NekoPlayer/releases/latest"
        const val RAW_BASE = "https://raw.githubusercontent.com/H2Omeow/NekoPlayer"
        private const val UA = "NekoPlayer-Android"

        val DIRECT = UpdateSource("github", "GitHub", "")

        /** 2026-12 实测可用：gh-proxy 能代理接口，ghfast 只能下载和读原始文件。 */
        val MIRRORS = listOf(
            UpdateSource("gh-proxy", "gh-proxy.com", "https://gh-proxy.com/"),
            UpdateSource("ghfast", "ghfast.top", "https://ghfast.top/"),
            UpdateSource("gh-proxy-org", "gh-proxy.org", "https://gh-proxy.org/")
        )

        private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }
        private val TAG_IN_URL = Regex("/releases/tag/([^/?#]+)")

        private fun defaultClient() = OkHttpClient.Builder().withModernRoots()
            .connectTimeout(8, TimeUnit.SECONDS)
            .readTimeout(10, TimeUnit.SECONDS)
            .callTimeout(12, TimeUnit.SECONDS)
            .build()

        internal fun tagFrom(url: String): String? =
            TAG_IN_URL.find(url)?.groupValues?.get(1)?.takeIf { it.isNotBlank() }

        /** 自定义镜像前缀：必须是 http(s) 地址，补上结尾的 /；不合法返回 null。 */
        fun normalizePrefix(input: String): String? {
            val t = input.trim()
            if (!t.startsWith("https://", ignoreCase = true) && !t.startsWith("http://", ignoreCase = true)) return null
            if (t.length <= "https://".length || t.any { it.isWhitespace() }) return null
            return if (t.endsWith("/")) t else "$t/"
        }

        /**
         * 安卓 4.4 专用的安装包单独放在一个预发布里：2.0.0 及更早的版本会装最新发布里的第一个 .apk，
         * 放在一起，所有人都可能装上它。
         */
        private fun kitkatApk(tag: String) = "$REPO_URL/releases/download/android4.4-$tag/NekoPlayer-$tag$KITKAT_SUFFIX"
        private const val KITKAT_SUFFIX = "-android4.4.apk"

        internal fun parse(body: String, kitkat: Boolean = false): ReleaseInfo {
            val r = json.decodeFromString<Release>(body)
            val version = r.tag.trim().removePrefix("v").removePrefix("V")
            if (version.isEmpty() || r.draft || r.prerelease) throw IOException("没有可用的正式版本")
            val apk = if (kitkat) Asset(url = kitkatApk(r.tag.trim())) else r.assets.firstOrNull {
                it.name.endsWith(".apk", ignoreCase = true) && it.url.isNotEmpty() && !it.name.endsWith(KITKAT_SUFFIX, ignoreCase = true)
            }
            return ReleaseInfo(
                version = version,
                title = r.name?.takeIf { it.isNotBlank() } ?: "NekoPlayer $version",
                notes = r.body.orEmpty().trim(),
                pageUrl = r.htmlUrl.ifEmpty { RELEASES_URL },
                publishedAt = r.publishedAt.orEmpty(),
                apkUrl = apk?.url.orEmpty(),
                apkSize = apk?.size ?: 0,
                apkSha256 = apk?.digest.orEmpty().removePrefix("sha256:").lowercase()
                    .takeIf { it.matches(SHA256) }.orEmpty()
            )
        }

        private val SHA256 = Regex("[0-9a-f]{64}")
        private val PRE_SUFFIX = Regex("^(pre|alpha|beta|rc|dev|preview)")

        /**
         * 比较版本号（与桌面端规则一致）：数字逐段比较，1.10.0 > 1.9.9，1.5 == 1.5.0；
         * 本项目的 `-fix`、`-fix.2` 是正式版之后的修复版（1.4.9-fix > 1.4.9），
         * `-pre`/`-beta`/`-rc` 等是之前的预览版；同类后缀按末尾序号比较（没有序号算 1）。
         */
        fun compareVersions(a: String, b: String): Int {
            data class Parsed(val core: List<Int>, val kind: Int, val serial: Int)

            fun parse(v: String): Parsed {
                val t = v.trim().removePrefix("v").removePrefix("V")
                val dash = t.indexOf('-')
                val core = (if (dash < 0) t else t.substring(0, dash)).split('.').map { seg ->
                    seg.takeWhile { it.isDigit() }.toIntOrNull() ?: 0
                }
                val suffix = if (dash < 0) "" else t.substring(dash + 1).lowercase()
                if (suffix.isEmpty()) return Parsed(core, 0, 0)
                val serial = Regex("(\\d+)$").find(suffix)?.value?.toIntOrNull() ?: 1
                return Parsed(core, if (PRE_SUFFIX.containsMatchIn(suffix)) -1 else 1, serial)
            }

            val x = parse(a)
            val y = parse(b)
            for (i in 0 until maxOf(x.core.size, y.core.size)) {
                val c = x.core.getOrElse(i) { 0 }.compareTo(y.core.getOrElse(i) { 0 })
                if (c != 0) return c
            }
            if (x.kind != y.kind) return x.kind.compareTo(y.kind)
            return x.serial.compareTo(y.serial)
        }

        fun isNewer(latest: String, current: String): Boolean = compareVersions(latest, current) > 0
    }
}
