package top.nekoh2o.player.extension

import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.security.MessageDigest
import java.util.zip.GZIPInputStream
import kotlin.coroutines.coroutineContext
import kotlin.math.ceil
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.OkHttpClient
import okhttp3.Request
import top.nekoh2o.player.update.UpdateSource

/**
 * 把一个扩展的文件下到 [dir]。下到一半的留着，下次接着下；每个文件核对过哈希才改成正式的名字，
 * 所以名字对、大小对的就是好的。
 */
internal class ExtensionDownload(
    private val dir: File,
    private val release: String,
    private val files: List<ExtensionFile>,
    private val client: OkHttpClient,
    private val sources: () -> List<UpdateSource>,
    private val retryDelayMs: Long = 1_000
) {
    val total: Long = files.sumOf { it.weight }

    /** 下载前至少要空出多少字节：解压时最大的那个要同时放着两份，再留一点余地。桌面端是同样的算法。 */
    val room: Long = ceil((files.sumOf { it.size } + files.maxOf { it.gzSize }) / 1e8 + 1).toLong() * 100_000_000

    @Volatile
    private var call: Call? = null

    fun installed(): Boolean = files.all { File(dir, it.name).length() == it.size }

    /** 已经下了多少，按 [ExtensionFile.weight] 折算。 */
    fun received(): Long = files.sumOf { file ->
        if (File(dir, file.name).length() == file.size) file.weight
        else maxOf(
            raw(file).length() * file.weight / file.size,
            packed(file).length() * file.weight / file.gzSize
        ).coerceAtMost(file.weight)
    }

    /** 正在读网络的线程要靠断开请求才会立刻停下。 */
    fun interrupt() { call?.cancel() }

    /** [step] 每收到一点就调用一次，在里面抛异常可以停下。 */
    suspend fun run(step: () -> Unit) = withContext(Dispatchers.IO) {
        if (!dir.isDirectory && !dir.mkdirs()) throw IOException("建不了文件夹")
        for (file in files) if (File(dir, file.name).length() != file.size) fetch(file, step)
    }

    private suspend fun fetch(file: ExtensionFile, step: () -> Unit) {
        raw(file).parentFile?.mkdirs()
        var last: IOException? = null
        suspend fun attempt(action: suspend () -> Unit): Boolean = try {
            action()
            true
        } catch (e: Stop) {
            throw e
        } catch (e: IOException) {
            coroutineContext.ensureActive()
            last = e
            false
        }
        if (file.url.isNotEmpty() && attempt {
                stream(file.url, raw(file), file.size, step)
                accept(file)
            }) return
        for (source in sources()) if (attempt {
                stream(source.wrap(release + file.asset), packed(file), file.gzSize, step)
                unpack(file)
                accept(file)
            }) return
        throw last ?: IOException("没有可用的来源")
    }

    private fun raw(file: ExtensionFile) = File(dir, file.name + ".part")
    private fun packed(file: ExtensionFile) = File(dir, file.asset + ".part")

    /** 核对原文件，对了才换成正式的名字；不对就删掉。 */
    private fun accept(file: ExtensionFile) {
        val part = raw(file)
        if (part.length() != file.size || sha256(part) != file.sha256) {
            part.delete()
            throw IOException("${file.name} 核对不上")
        }
        // 安卓 14 起，能改的文件不让当代码加载
        if (file.name.endsWith(".so") && !part.setReadOnly()) throw IOException("${file.name} 不能设成只读")
        val target = File(dir, file.name)
        target.delete()
        if (!part.renameTo(target)) throw IOException("${file.name} 保存失败")
        packed(file).delete()
    }

    private fun unpack(file: ExtensionFile) {
        val source = packed(file)
        // 先核对再解压：镜像给的可能是别的东西
        if (sha256(source) != file.gzSha256) {
            source.delete()
            throw IOException("${file.asset} 核对不上")
        }
        GZIPInputStream(source.inputStream().buffered(BUFFER), BUFFER).use { input ->
            raw(file).outputStream().use { input.copyTo(it, BUFFER) }
        }
    }

    /** 下到 [part] 够 [size] 为止。断了接着下，连着两次什么都没收到才放弃。 */
    private suspend fun stream(url: String, part: File, size: Long, step: () -> Unit) {
        var idle = 0
        while (part.length() < size) {
            coroutineContext.ensureActive()
            val before = part.length()
            try {
                request(url, part, size, step)
            } catch (e: Stop) {
                throw e
            } catch (e: IOException) {
                coroutineContext.ensureActive()
                if (e is Refused) throw e
                idle = if (part.length() > before) 0 else idle + 1
                if (idle >= 2) throw e
                delay(retryDelayMs)
            }
        }
    }

    private fun request(url: String, part: File, size: Long, step: () -> Unit) {
        val have = part.length()
        val request = Request.Builder().url(url).header("User-Agent", "NekoPlayer-Android")
            // 自动解压会让大小和续传都对不上
            .header("Accept-Encoding", "identity")
            .apply { if (have > 0) header("Range", "bytes=$have-") }.build()
        val call = client.newCall(request).also { this.call = it }
        try {
            call.execute().use { response ->
                if (response.code == 416) part.delete()
                if (!response.isSuccessful) throw Refused("HTTP ${response.code}")
                // 魔搭对小文件会从断点接着给，也写明了位置，状态码却是 200
                val resumed = response.header("Content-Range").orEmpty().startsWith("bytes $have-")
                if (response.code == 206 && !resumed) throw Refused("续传的位置不对")
                val body = response.body ?: throw IOException("空响应")
                val input = body.byteStream()
                var length = if (resumed) have else 0
                val declared = body.contentLength()
                // 镜像出错时给的可能是一张网页：写明了长度的，动文件之前就能认出来
                if (declared >= 0 && length + declared != size) throw Refused("大小不对：${length + declared} / $size")
                // 从头给又不写长度的，没给完就说不准是不是这个文件，留着会让后面的来源接错
                var doubtful = !resumed && declared < 0
                try {
                    FileOutputStream(part, resumed).use { output ->
                        val buffer = ByteArray(BUFFER)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            if (length + count > size) {
                                doubtful = true
                                throw Refused("内容过大")
                            }
                            output.write(buffer, 0, count)
                            length += count
                            step()
                        }
                    }
                    if (length < size) {
                        val message = "下载不完整：$length / $size"
                        throw if (doubtful) Refused(message) else IOException(message)
                    }
                } finally {
                    if (doubtful && length < size) part.delete()
                }
            }
        } finally {
            this.call = null
        }
    }

    /** 这个来源不给，再试也一样，直接换下一个。 */
    private class Refused(message: String) : IOException(message)

    /** 不是来源的问题，要整个停下来。 */
    class Stop(message: String) : IOException(message)

    companion object {
        private const val BUFFER = 64 * 1024

        internal fun sha256(file: File): String {
            val digest = MessageDigest.getInstance("SHA-256")
            file.inputStream().use { input ->
                val buffer = ByteArray(BUFFER)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    digest.update(buffer, 0, count)
                }
            }
            return digest.digest().joinToString("") { "%02x".format(it) }
        }
    }
}
