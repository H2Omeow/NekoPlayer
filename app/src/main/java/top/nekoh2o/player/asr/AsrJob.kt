package top.nekoh2o.player.asr

import android.app.ActivityManager
import android.content.Context
import android.net.Uri
import android.os.Bundle
import android.os.Message
import androidx.annotation.RequiresApi
import java.io.File
import java.io.IOException
import java.util.concurrent.TimeUnit
import okhttp3.OkHttpClient
import okhttp3.Request
import top.nekoh2o.player.data.net.withModernRoots

/** 识别要用的文件，都是绝对路径。[folder] 是标准版的，[big] 是选了大模型时那个模型的文件夹。 */
internal data class AsrFiles(val libraries: List<String>, val folder: String, val model: AsrModel = AsrModel.SENSE, val big: String = "")

/**
 * 要识别哪段声音、用什么识别、结果放哪。交给另一个进程去做，所以都要能装进 [Bundle]。
 * 用哪些文件由主进程定好：识别进程不带热更新，自己去看清单可能和下载时的不一样。
 */
internal data class AsrRequest(
    val title: String, val address: String, val headers: Map<String, String>, val target: String, val files: AsrFiles
) {
    fun toBundle() = Bundle().apply {
        putString("title", title)
        putString("address", address)
        putStringArray("names", headers.keys.toTypedArray())
        putStringArray("values", headers.values.toTypedArray())
        putString("target", target)
        putStringArray("libraries", files.libraries.toTypedArray())
        putString("folder", files.folder)
        putString("model", files.model.id)
        putString("big", files.big)
    }

    companion object {
        fun of(bundle: Bundle) = AsrRequest(
            bundle.getString("title").orEmpty(), bundle.getString("address").orEmpty(),
            bundle.getStringArray("names").orEmpty().zip(bundle.getStringArray("values").orEmpty()).toMap(),
            bundle.getString("target").orEmpty(),
            AsrFiles(
                bundle.getStringArray("libraries").orEmpty().toList(), bundle.getString("folder").orEmpty(),
                AsrModel.of(bundle.getString("model")) ?: AsrModel.SENSE, bundle.getString("big").orEmpty()
            )
        )
    }
}

/** 识别的结局。[BAD_SOUND] 是在线的没取到，[BAD_FILE] 是手机上的文件打不开。 */
internal enum class AsrOutcome { DONE, NO_SPEECH, NO_MEMORY, UNSUPPORTED, BAD_SOUND, BAD_FILE, FAILED, CANCELLED }

internal data class AsrResult(val outcome: AsrOutcome, /** 给诊断日志看的。 */ val detail: String = "") {
    fun into(message: Message) = message.apply {
        arg1 = outcome.ordinal
        data = Bundle().apply { putString("detail", detail) }
    }

    companion object {
        fun of(message: Message) = AsrResult(
            AsrOutcome.entries.getOrElse(message.arg1) { AsrOutcome.FAILED }, message.data.getString("detail").orEmpty()
        )
    }
}

/** 做一次识别：取声音、解码、认字、存成 LRC。在识别进程里跑，会占住当前线程。 */
@RequiresApi(21)
internal class AsrJob(private val context: Context, private val request: AsrRequest, private val progress: (Float) -> Unit) {
    @Volatile
    private var stopped = false

    @Volatile
    private var call: okhttp3.Call? = null

    fun stop() {
        stopped = true
        call?.cancel()
    }

    fun run(): AsrResult {
        val sound = File(context.cacheDir, "asr-sound.tmp")
        val uri = Uri.parse(request.address)
        val online = uri.scheme == "http" || uri.scheme == "https"
        return try {
            if (online) download(sound)
            val from = if (online) 0.1f else 0f
            if (stopped) AsrResult(AsrOutcome.CANCELLED) else recognize(if (online) Uri.fromFile(sound) else uri) { progress(from + it * (1 - from)) }
        } catch (e: LinkageError) {
            // 系统缺东西、处理器不对，识别库加载不了；ExceptionInInitializerError 也是它的一种
            AsrResult(AsrOutcome.UNSUPPORTED, "识别库加载失败：$e")
        } catch (e: OutOfMemoryError) {
            AsrResult(AsrOutcome.NO_MEMORY, e.toString())
        } catch (e: Exception) {
            when {
                stopped -> AsrResult(AsrOutcome.CANCELLED)
                e is IOException -> AsrResult(if (online) AsrOutcome.BAD_SOUND else AsrOutcome.BAD_FILE, e.toString())
                else -> AsrResult(AsrOutcome.FAILED, e.toString())
            }
        } finally {
            sound.delete()
        }
    }

    private fun recognize(uri: Uri, step: (Float) -> Unit): AsrResult {
        val files = request.files
        val model = files.model
        if (!enoughMemory(context, model.memory)) return AsrResult(AsrOutcome.NO_MEMORY, "可用内存不够")
        val big = model != AsrModel.SENSE
        val first = listen(AsrModel.SENSE, files.folder, uri) { step(if (big) it * FIRST else it) } ?: return AsrResult(AsrOutcome.CANCELLED)
        var lines = AsrText.lines(first)
        // 没有人声的，大模型反而会编出话来
        if (AsrText.tooFew(lines)) return AsrResult(AsrOutcome.NO_SPEECH)
        if (big) {
            // 标准版占过的那些不一定马上还给系统，但接着就能用上
            if (!enoughMemory(context, model.memory - AsrModel.SENSE.memory)) return AsrResult(AsrOutcome.NO_MEMORY, "第二遍前可用内存不够")
            val better = listen(model, files.big, uri) { step(FIRST + it * (1 - FIRST)) } ?: return AsrResult(AsrOutcome.CANCELLED)
            val heard = AsrBorrow.heard(first)
            lines = AsrText.lines(better.map { AsrBorrow.times(it, heard) })
            if (AsrText.tooFew(lines)) return AsrResult(AsrOutcome.NO_SPEECH)
        }
        return try {
            save(AsrText.toLrc(lines))
            AsrResult(AsrOutcome.DONE)
        } catch (e: IOException) {
            AsrResult(AsrOutcome.FAILED, "结果保存失败：$e")
        }
    }

    /** 用一个模型从头听到尾，听完就放掉它占的内存。停下了是 null。 */
    private fun listen(model: AsrModel, folder: String, uri: Uri, step: (Float) -> Unit): List<AsrSegment>? {
        val files = request.files
        return AsrEngine(model, File(folder), File(files.folder, "silero_vad.onnx"), files.libraries.map(::File)).use { engine ->
            SoundDecoder.decode(context, uri, { stopped }) { sound, at ->
                engine.accept(sound)
                at?.let(step)
            }
            if (stopped) return null
            engine.finish()
            engine.segments
        }
    }

    private fun save(text: String) {
        val target = File(request.target)
        target.parentFile?.mkdirs()
        val part = File(target.path + ".part")
        part.writeText(text)
        if (!part.renameTo(target)) throw IOException("改不了名")
    }

    private fun download(target: File) {
        val client = OkHttpClient.Builder().withModernRoots()
            .connectTimeout(15, TimeUnit.SECONDS).readTimeout(20, TimeUnit.SECONDS).build()
        val http = Request.Builder().url(request.address).apply { request.headers.forEach { (name, value) -> header(name, value) } }.build()
        client.newCall(http).also { call = it }.execute().use { response ->
            if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
            val body = response.body ?: throw IOException("空响应")
            val total = body.contentLength()
            var received = 0L
            target.outputStream().use { output ->
                val buffer = ByteArray(64 * 1024)
                val input = body.byteStream()
                while (!stopped) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    output.write(buffer, 0, count)
                    received += count
                    if (total > 0) progress(0.1f * received / total)
                }
            }
        }
    }

    companion object {
        /** 用大模型时，标准版先听的那一遍占进度的几成。 */
        private const val FIRST = 0.15f

        /** 还腾得出 [megabytes] 这么多内存吗。 */
        fun enoughMemory(context: Context, megabytes: Long): Boolean {
            val info = ActivityManager.MemoryInfo()
            (context.getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager).getMemoryInfo(info)
            return !info.lowMemory && info.availMem - info.threshold >= megabytes * 1024 * 1024
        }
    }
}
