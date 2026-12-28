package top.nekoh2o.player.hotfix

import android.content.Context
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.runInterruptible
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.Request
import top.nekoh2o.player.data.net.withModernRoots
import top.nekoh2o.player.update.ReleaseInfo
import top.nekoh2o.player.update.UpdateChecker
import top.nekoh2o.player.update.UpdateInstaller
import top.nekoh2o.player.update.UpdateSource
import java.io.File
import java.io.FilterInputStream
import java.io.IOException
import java.io.InputStream
import java.security.MessageDigest
import java.util.concurrent.TimeUnit
import java.util.zip.GZIPInputStream
import java.util.zip.ZipFile
import kotlin.coroutines.coroutineContext

/**
 * 下载补丁并核对。补丁会当成软件自己的代码来跑，所以必须带安装包的签名，来源可以不可信。
 */
internal object HotfixDownload {
    /** 随发布一起放的说明：这次哪些平台能打补丁、从哪些版本能打。 */
    private const val INDEX = "hotfix.json"
    private const val MAX_DOWNLOAD = 60L * 1024 * 1024
    private const val MAX_PATCH = 200L * 1024 * 1024

    /** 补丁里（签过名的部分）写着能从哪些版本打，和说明里的一样；说明可能是镜像站改过的。 */
    private const val BASES = "hotfix-from"

    @Serializable
    internal data class Entry(val from: List<String> = emptyList(), val size: Long = 0, val sha256: String = "")

    private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }

    internal var client: OkHttpClient = OkHttpClient.Builder().withModernRoots()
        .connectTimeout(10, TimeUnit.SECONDS)
        .readTimeout(20, TimeUnit.SECONDS)
        .build()
    internal var releases = "${UpdateChecker.REPO_URL}/releases/download"

    internal fun parse(text: String, version: String, installed: String): Entry? {
        @Serializable
        data class Index(val version: String = "", val android: Entry? = null)
        val index = json.decodeFromString<Index>(text)
        return index.android?.takeIf { index.version == version && installed in it.from && it.size in 1..MAX_DOWNLOAD }
    }

    suspend fun fetch(context: Context, release: ReleaseInfo, sources: List<UpdateSource>, installed: String, target: File) {
        val version = release.version
        val base = "$releases/v$version"
        var last: Exception? = null
        for (source in UpdateInstaller.order(release.source, sources)) {
            val partial = File(target.path + ".part")
            try {
                val index = runInterruptible(Dispatchers.IO) {
                    open(source.wrap("$base/$INDEX")) { it.readBounded(64 * 1024) }
                }
                val entry = parse(index, version, installed) ?: throw NotForUs()
                runInterruptible(Dispatchers.IO) {
                    target.parentFile?.mkdirs()
                    partial.delete()
                    val digest = open(source.wrap("$base/NekoPlayer-v$version-android.patch")) { unpack(it, partial) }
                    if (digest != entry.sha256.lowercase()) throw IOException("补丁不完整")
                    verify(context, partial, version, installed)
                    // 安卓 14 起，能改的文件不让当代码用
                    if (!partial.setReadOnly()) throw IOException("补丁不能设成只读")
                    target.delete()
                    if (!partial.renameTo(target)) throw IOException("补丁保存失败")
                }
                return
            } catch (e: CancellationException) {
                partial.delete()
                throw e
            } catch (e: NotForUs) {
                partial.delete()
                throw e
            } catch (e: Exception) {
                partial.delete()
                coroutineContext.ensureActive()
                last = e
            }
        }
        throw last ?: IOException("没有可用的来源")
    }

    private class NotForUs : IOException("这个版本不能从装着的版本打补丁")

    private fun <T> open(url: String, read: (InputStream) -> T): T =
        client.newCall(Request.Builder().url(url).header("User-Agent", "NekoPlayer-Android").build()).execute().use { response ->
            if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
            read(response.body?.byteStream() ?: throw IOException("空响应"))
        }

    private fun InputStream.readBounded(limit: Int): String {
        val bytes = Limited(this, limit.toLong()).readBytes()
        return bytes.toString(Charsets.UTF_8)
    }

    /** 边下载边解压，返回下载内容（解压前）的 SHA-256。 */
    private fun unpack(input: InputStream, target: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        val counted = object : FilterInputStream(Limited(input, MAX_DOWNLOAD)) {
            override fun read(): Int = super.read().also { if (it >= 0) digest.update(it.toByte()) }
            override fun read(b: ByteArray, off: Int, len: Int): Int =
                super.read(b, off, len).also { if (it > 0) digest.update(b, off, it) }
        }
        target.outputStream().use { output -> Limited(GZIPInputStream(counted, 64 * 1024), MAX_PATCH).copyTo(output, 64 * 1024) }
        // 压缩数据后面不该再有东西，有的话也要算进去，这样哈希就对不上
        val rest = ByteArray(8 * 1024)
        while (counted.read(rest) >= 0) Unit
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun verify(context: Context, file: File, version: String, installed: String) {
        val patch = UpdateInstaller.inspect(context, file) ?: throw IOException("不是有效的补丁")
        val current = UpdateInstaller.installed(context) ?: throw IOException("读不出软件自己的签名")
        if (patch.packageName != current.packageName || patch.versionName != version) throw IOException("不是这个版本的补丁")
        // 和下载安装包不同，这里没有系统安装器再核对一遍：读不出签名就不能用
        if (patch.certificates.intersect(current.certificates).isEmpty()) throw IOException("补丁的签名不对")
        val from = ZipFile(file).use { zip ->
            zip.getInputStream(zip.getEntry(BASES) ?: throw IOException("补丁里没写能给哪些版本用")).readBounded(4096)
        }
        if (installed !in from.lines()) throw NotForUs()
    }

    private class Limited(input: InputStream, private var left: Long) : FilterInputStream(input) {
        private fun took(count: Int): Int {
            if (count > 0) left -= count
            if (left < 0) throw IOException("内容过大")
            return count
        }

        override fun read(): Int = super.read().also { if (it >= 0) took(1) }
        override fun read(b: ByteArray, off: Int, len: Int): Int = took(super.read(b, off, len))
    }
}
