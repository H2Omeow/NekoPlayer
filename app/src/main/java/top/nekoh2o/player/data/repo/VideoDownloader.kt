package top.nekoh2o.player.data.repo

import android.content.Context
import java.io.File
import java.io.IOException
import java.io.OutputStream
import java.util.concurrent.TimeUnit
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import okhttp3.OkHttpClient
import okhttp3.Request
import top.nekoh2o.player.data.bilibili.DanmakuAss
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.bilibili.Mp4Merge
import top.nekoh2o.player.data.bilibili.PlaySource
import top.nekoh2o.player.data.bilibili.SubtitleSrt
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.storage.StorageCenter
import top.nekoh2o.player.data.net.withModernRoots
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.lyric.SubtitleCue

/** 下载视频时要哪几样；[merge] 只有画面和声音都要时才有意义。 */
data class VideoDownloadChoice(
    val video: Boolean = true,
    val audio: Boolean = true,
    val danmaku: Boolean = false,
    val merge: Boolean = true,
    /** B 站给的字幕；视频没有字幕就跳过。 */
    val subtitles: Boolean = true
) {
    val empty: Boolean get() = !video && !audio && !danmaku && !subtitles
    val merging: Boolean get() = video && audio && merge

    companion object {
        private fun prefs(context: Context) = context.getSharedPreferences("video_download", Context.MODE_PRIVATE)

        /** 用户记为默认的选择。 */
        fun loadDefault(context: Context): VideoDownloadChoice = prefs(context).run {
            VideoDownloadChoice(getBoolean("video", true), getBoolean("audio", true), getBoolean("danmaku", false), getBoolean("merge", true), getBoolean("subtitles", true))
        }
    }

    fun saveAsDefault(context: Context) = prefs(context).edit()
        .putBoolean("video", video).putBoolean("audio", audio).putBoolean("danmaku", danmaku).putBoolean("merge", merge)
        .putBoolean("subtitles", subtitles).apply()
}

data class VideoDownloadRequest(
    val bvid: String,
    val aid: Long,
    val cid: Long,
    /** 多 P 视频带上分 P 名。 */
    val title: String,
    val durationSec: Int,
    val quality: Int,
    val choice: VideoDownloadChoice,
    /** 用户选的下载文件夹；空的就放进系统的「下载/NekoPlayer」。 */
    val folder: String = ""
)

enum class VideoDownloadPhase { QUEUED, DOWNLOADING, MERGING, DONE, FAILED }

data class VideoDownloadTask(
    val id: Long,
    val request: VideoDownloadRequest,
    val phase: VideoDownloadPhase = VideoDownloadPhase.QUEUED,
    /** 实际下到的清晰度，可能比想要的低。 */
    val qualityLabel: String = "",
    val received: Long = 0,
    val total: Long = 0,
    /** 失败的原因；视频下好了、只差字幕时也写在这里。 */
    val error: String? = null,
    /** 存好的文件名。 */
    val files: List<String> = emptyList()
) {
    val active: Boolean get() = phase != VideoDownloadPhase.DONE && phase != VideoDownloadPhase.FAILED
}

/** 存文件的地方，测试里换成普通文件夹。 */
fun interface VideoDownloadTarget {
    /** 建一个新文件并写进去，写到一半出错时不留下它；返回实际的文件名。 */
    fun save(name: String, mime: String, write: (OutputStream) -> Unit): String
}

/** 一次下载一个 B 站视频。记录只在这次打开软件期间保留，失败后重试会接着下。 */
class VideoDownloader(
    private val cache: File,
    private val http: OkHttpClient,
    private val playUrl: suspend (bvid: String, cid: Long, quality: Int) -> PlaySource,
    private val danmaku: suspend (cid: Long, aid: Long, durationSec: Int) -> List<DanmakuItem>,
    private val target: (folder: String) -> VideoDownloadTarget,
    /** 要存的字幕：文件名最后那一段和内容。 */
    private val subtitles: suspend (bvid: String, aid: Long, cid: Long) -> List<Pair<String, List<SubtitleCue>>> = { _, _, _ -> emptyList() },
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
) {
    private val _tasks = MutableStateFlow<List<VideoDownloadTask>>(emptyList())
    val tasks: StateFlow<List<VideoDownloadTask>> = _tasks.asStateFlow()
    private val jobs = java.util.concurrent.ConcurrentHashMap<Long, Job>()
    private val turn = Mutex()
    private var nextId = System.currentTimeMillis()

    init {
        // 上次没下完的临时文件已经没有记录能接上了
        scope.launch { cache.listFiles()?.filter { it.lastModified() < System.currentTimeMillis() - DAY_MS }?.forEach { it.deleteRecursively() } }
    }

    @Synchronized
    fun add(request: VideoDownloadRequest) {
        val task = VideoDownloadTask(nextId++, request)
        _tasks.update { it + task }
        start(task)
    }

    fun retry(task: VideoDownloadTask) {
        if (task.phase != VideoDownloadPhase.FAILED) return
        change(task.id) { it.copy(phase = VideoDownloadPhase.QUEUED, error = null) }
        start(task)
    }

    /** 取消或移除记录；已经存好的文件留着。 */
    fun remove(task: VideoDownloadTask) {
        _tasks.update { list -> list.filterNot { it.id == task.id } }
        val job = jobs.remove(task.id)
        job?.cancel()
        scope.launch { job?.join(); folder(task.id).deleteRecursively() }
    }

    /** 没下完的临时文件放在哪。 */
    internal fun folder(id: Long) = File(cache, id.toString())

    private fun change(id: Long, block: (VideoDownloadTask) -> VideoDownloadTask) =
        _tasks.update { list -> list.map { if (it.id == id) block(it) else it } }

    private fun start(task: VideoDownloadTask) {
        jobs[task.id] = scope.launch {
            turn.withLock {
                try {
                    run(task)
                    change(task.id) { it.copy(phase = VideoDownloadPhase.DONE) }
                    folder(task.id).deleteRecursively()
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    AppLog.warn("download", "视频下载失败", e)
                    change(task.id) { it.copy(phase = VideoDownloadPhase.FAILED, error = reason(e)) }
                }
            }
        }
    }

    private fun reason(e: Exception): String = when (e) {
        is Mp4Merge.FormatException -> tr("画面和声音没能合并，可以关掉「合并成一个文件」再下载。")
        is BiliException, is PlainException -> e.message.orEmpty()
        else -> tr("下载失败，请检查网络和存储空间后重试，会接着下。")
    }

    private suspend fun run(task: VideoDownloadTask) {
        val (bvid, aid, cid, title, durationSec, quality, choice, place) = task.request
        change(task.id) { it.copy(phase = VideoDownloadPhase.DOWNLOADING, received = 0, total = 0, files = emptyList(), error = null) }
        folder(task.id).mkdirs()
        val name = fileName(title, bvid)
        val out = target(place)
        fun keep(suffix: String, extension: String, mime: String, write: (OutputStream) -> Unit) {
            val saved = out.save("$name$suffix.$extension", mime, write)
            change(task.id) { it.copy(files = it.files + saved) }
        }
        fun keep(file: File, suffix: String, extension: String, mime: String) =
            keep(suffix, extension, mime) { stream -> file.inputStream().use { it.copyTo(stream) } }

        if (choice.video || choice.audio) {
            val source = playUrl(bvid, cid, quality)
            change(task.id) { it.copy(qualityLabel = source.qualityLabel) }
            val urls = listOf(source.url, source.backupUrl)
            val audioUrls = listOf(source.audioUrl, source.audioBackupUrl)
            if (source.codecId == 0) {
                // 整个视频只有一个文件，声音已经在里面
                keep(fetch(task.id, "video-${source.quality}", urls), "", "mp4", "video/mp4")
            } else {
                val video = if (choice.video) fetch(task.id, "video-${source.quality}", urls) else null
                val audio = if (choice.audio && source.audioUrl.isNotEmpty()) fetch(task.id, "audio", audioUrls) else null
                if (video == null && audio == null) throw PlainException(tr("这个视频没有声音"))
                if (video != null && audio != null && choice.merge) {
                    change(task.id) { it.copy(phase = VideoDownloadPhase.MERGING) }
                    val job = kotlin.coroutines.coroutineContext
                    keep("", "mp4", "video/mp4") { stream -> Mp4Merge.merge(video, audio, stream) { job.ensureActive() } }
                } else {
                    // 分开存时都叫同一个名字会分不清
                    if (video != null) keep(video, if (audio != null) tr("（无声）") else "", "mp4", "video/mp4")
                    if (audio != null) keep(audio, "", "m4a", "audio/mp4")
                }
            }
        }
        if (choice.danmaku) {
            val text = DanmakuAss.write(danmaku(cid, aid, durationSec), title)
            keep("", "ass", "application/octet-stream") { it.write(text.toByteArray()) }
        }
        if (choice.subtitles) {
            // 没有字幕是常事，不算失败；没取到也不连累已经存好的视频，说一声就行
            val only = !choice.video && !choice.audio && !choice.danmaku
            val found = attempt { subtitles(bvid, aid, cid) }.getOrElse { failure ->
                if (only) throw failure
                AppLog.warn("download", "字幕下载失败", failure)
                change(task.id) { it.copy(error = tr("字幕没有下载成功，可以播放时在字幕菜单里保存")) }
                emptyList()
            }
            if (only && found.isEmpty()) throw PlainException(tr("这个视频没有字幕"))
            for ((suffix, cues) in found) keep("", suffix, SubtitleSrt.MIME) { it.write(SubtitleSrt.write(cues).toByteArray()) }
        }
    }

    /** 下到临时文件，断了能接着下；主地址不通时换备用地址。 */
    private suspend fun fetch(id: Long, kind: String, urls: List<String>): File {
        val done = File(folder(id), kind)
        if (done.exists()) return done
        val partial = File(folder(id), "$kind.part")
        var failure: IOException? = null
        for (url in urls.filter { it.isNotEmpty() }.distinct()) {
            try {
                download(id, url, partial)
                if (!partial.renameTo(done)) throw IOException("rename failed")
                return done
            } catch (e: IOException) {
                failure = e
            }
        }
        throw failure ?: PlainException(tr("下载地址无效。"))
    }

    private suspend fun download(id: Long, url: String, partial: File) {
        val context = kotlin.coroutines.coroutineContext
        var offset = partial.length()
        val request = Request.Builder().url(url)
            .header("Referer", "https://www.bilibili.com/")
            .header("User-Agent", USER_AGENT)
            .header("Accept-Encoding", "identity")
            .apply { if (offset > 0) header("Range", "bytes=$offset-") }
            .build()
        http.newCall(request).execute().use { response ->
            // 已经下完了，只差改名
            if (response.code == 416 && offset > 0 && response.header("Content-Range")?.substringAfter('/') == "$offset") return
            if (!response.isSuccessful) throw IOException("HTTP ${response.code}")
            val body = response.body ?: throw IOException("empty body")
            val resumed = response.code == 206 && response.header("Content-Range")?.startsWith("bytes $offset-") == true
            if (!resumed) offset = 0
            val total = body.contentLength().let { if (it >= 0) it + offset else 0 }
            var received = offset
            var shown = 0L
            java.io.FileOutputStream(partial, resumed).use { output ->
                body.byteStream().use { input ->
                    val buffer = ByteArray(1 shl 16)
                    while (true) {
                        context.ensureActive()
                        val n = input.read(buffer)
                        if (n < 0) break
                        output.write(buffer, 0, n)
                        received += n
                        val now = System.nanoTime()
                        if (now - shown > 200_000_000L) {
                            shown = now
                            change(id) { it.copy(received = received, total = total) }
                        }
                    }
                }
            }
            if (received == 0L || total > 0 && received != total) throw IOException("incomplete download")
            change(id) { it.copy(received = received, total = total) }
        }
    }

    companion object {
        private const val DAY_MS = 24 * 3600 * 1000L
        private const val USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36"

        @Volatile private var shared: VideoDownloader? = null

        /** 用过才有。 */
        internal val started: VideoDownloader? get() = shared

        /** 全应用一份，离开播放页也接着下。 */
        fun get(context: Context): VideoDownloader = shared ?: synchronized(this) {
            shared ?: context.applicationContext.let { app ->
                val repo = VideoRepository()
                VideoDownloader(
                    cache = File(app.cacheDir, "video-download"),
                    // 视频放在 B 站的 CDN 上，不带本站的登录信息
                    http = OkHttpClient.Builder().withModernRoots().connectTimeout(15, TimeUnit.SECONDS).readTimeout(30, TimeUnit.SECONDS).build(),
                    playUrl = { bvid, cid, quality -> repo.play(bvid, cid, quality) },
                    danmaku = { cid, aid, seconds -> repo.danmaku(cid, aid, seconds) },
                    target = { folder -> deviceTarget(app, folder) },
                    subtitles = { bvid, aid, cid ->
                        SubtitleSrt.pick(repo.subtitles(bvid, aid, cid)).map { SubtitleSrt.suffix(it) to repo.subtitleCues(it) }
                    }
                )
            }.also { shared = it }
        }

        /** 「标题 [BV号]」，去掉文件名里不能用的字符，也不会长到存不下。 */
        internal fun fileName(title: String, bvid: String): String {
            var name = title.replace(Regex("[\\x00-\\x1f<>:\"/\\\\|?*]+"), "_").trim()
            // 一个名字最多 255 字节，中文一个字占 3 个
            while (name.toByteArray().size > 180) name = name.substring(0, name.offsetByCodePoints(name.length, -1))
            name = name.trimStart('.').trim()
            return if (name.isEmpty()) bvid else "$name [$bvid]"
        }

        /** 存到「下载/NekoPlayer」：系统的影片文件夹不收字幕，而字幕和视频要放在一起播放器才会自动加载。 */
        private fun deviceTarget(context: Context, folder: String) = VideoDownloadTarget { name, mime, write ->
            DeviceDownloads.save(context, folder, name, mime, write).also { StorageCenter.saved(it) }.name
        }
    }
}
