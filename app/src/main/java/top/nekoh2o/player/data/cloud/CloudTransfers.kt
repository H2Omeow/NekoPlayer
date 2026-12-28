package top.nekoh2o.player.data.cloud

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.io.RandomAccessFile
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import top.nekoh2o.player.data.repo.DeviceDownloads
import top.nekoh2o.player.data.repo.PlainException
import top.nekoh2o.player.data.storage.StorageCenter
import top.nekoh2o.player.data.store.SettingsStore
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.i18n.NekoI18n.tr

/** QUOTA：下载额度用完，等用户预支、用重置卡或到点后自己点继续。 */
enum class TransferPhase { QUEUED, RUNNING, PAUSED, QUOTA, FAILED, DONE }

@Serializable
data class CloudTransfer(
    val id: Long,
    val name: String,
    val size: Long,
    val upload: Boolean,
    /** 上传的要传完才有。 */
    val fileId: String? = null,
    val shareToken: String? = null,
    val publicId: String? = null,
    /** 上传时是源文件，下载完成后是存好的文件。 */
    val uri: String = "",
    val phase: TransferPhase = TransferPhase.QUEUED,
    val transferred: Long = 0,
    val speed: Long = 0,
    val error: String? = null,
    val resetAt: Long = 0
) {
    val active: Boolean get() = phase == TransferPhase.RUNNING || phase == TransferPhase.QUEUED
    val progress: Float get() = if (size > 0) (transferred.toFloat() / size).coerceIn(0f, 1f) else 0f
}

/** 传输要用到的服务器接口，测试里换成假的。 */
interface CloudRemote {
    suspend fun chunk(fileId: String?, shareToken: String?, publicId: String?, offset: Long): CloudChunk
    fun fetch(chunk: CloudChunk, onBytes: (ByteArray, Int) -> Unit)
    suspend fun uploadUrl(name: String, size: Long, category: String): Pair<String, String>
    suspend fun complete(fileId: String): String
    suspend fun createMultipart(name: String, size: Long, category: String): CloudApi.Multipart
    suspend fun partUrl(fileId: String, index: Int): String
    fun putBytes(url: String, bytes: ByteArray): String
    suspend fun completeMultipart(fileId: String, etags: List<String>): String
    suspend fun abortMultipart(fileId: String)
}

private object LiveRemote : CloudRemote {
    override suspend fun chunk(fileId: String?, shareToken: String?, publicId: String?, offset: Long) =
        CloudApi.chunk(fileId, shareToken, publicId, offset)
    override fun fetch(chunk: CloudChunk, onBytes: (ByteArray, Int) -> Unit) = CloudApi.fetch(chunk, onBytes)
    override suspend fun uploadUrl(name: String, size: Long, category: String) = CloudApi.uploadUrl(name, size, category)
    override suspend fun complete(fileId: String) = CloudApi.complete(fileId)
    override suspend fun createMultipart(name: String, size: Long, category: String) = CloudApi.createMultipart(name, size, category)
    override suspend fun partUrl(fileId: String, index: Int) = CloudApi.partUrl(fileId, index)
    override fun putBytes(url: String, bytes: ByteArray) = CloudApi.putBytes(url, bytes)
    override suspend fun completeMultipart(fileId: String, etags: List<String>) = CloudApi.completeMultipart(fileId, etags)
    override suspend fun abortMultipart(fileId: String) = CloudApi.abortMultipart(fileId)
}

/** 云存储的上传下载队列。离开页面后继续传，下载记录在软件重启后还在。 */
class CloudTransfers(
    private val remote: CloudRemote,
    /** 放没下完的文件和任务记录。 */
    private val folder: File,
    private val open: (uri: String) -> InputStream,
    /** 把下好的文件交给系统的下载文件夹，返回它的地址。 */
    private val keep: (name: String, file: File) -> String,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
    /** 上传完以后顺手做的事，比如交缩略图；做成了返回 true。成不成都不影响上传。 */
    private val after: suspend (task: CloudTransfer) -> Boolean = { false }
) {
    private class Session(val info: CloudApi.Multipart, val etags: MutableList<String> = mutableListOf())

    private val json = Json { ignoreUnknownKeys = true }
    private val records = File(folder, "tasks.json")
    private val _tasks = MutableStateFlow(restore())
    val tasks: StateFlow<List<CloudTransfer>> = _tasks.asStateFlow()

    /** 每传完一个加一，页面据此刷新文件列表和额度。 */
    private val _completed = MutableStateFlow(0)
    val completed: StateFlow<Int> = _completed.asStateFlow()

    private val jobs = ConcurrentHashMap<Long, Job>()
    private val sessions = ConcurrentHashMap<Long, Session>()

    /** 传完后拿文件编号接着做的事，做完才算传完。 */
    private val follow = ConcurrentHashMap<Long, suspend (String) -> Unit>()

    /** 文件已经传好、只剩 [follow] 没做完的；重试时不用再传一遍。 */
    private val uploaded = ConcurrentHashMap<Long, String>()
    private val uploads = Mutex()
    private val downloads = Mutex()
    private var nextId = System.currentTimeMillis()

    /** 没下完的临时文件。 */
    internal fun partial(id: Long) = File(folder, "$id.part")

    private fun restore(): List<CloudTransfer> {
        folder.mkdirs()
        val saved = runCatching { json.decodeFromString<List<CloudTransfer>>(records.readText()) }.getOrDefault(emptyList())
        return saved.map {
            if (it.phase == TransferPhase.DONE) it
            else it.copy(phase = TransferPhase.PAUSED, transferred = partial(it.id).length(), speed = 0, error = null)
        }
    }

    @Synchronized
    private fun persist() {
        // 先写到旁边再换过去：写到一半被杀掉时，原来的记录还在
        runCatching {
            val next = File(folder, "tasks.json.tmp")
            next.writeText(json.encodeToString(_tasks.value.filter { !it.upload }))
            next.renameTo(records)
        }
    }

    private fun change(id: Long, block: (CloudTransfer) -> CloudTransfer) =
        _tasks.update { list -> list.map { if (it.id == id) block(it) else it } }

    private fun find(id: Long) = _tasks.value.firstOrNull { it.id == id }

    @Synchronized
    private fun add(task: CloudTransfer, then: (suspend (String) -> Unit)? = null): Long {
        val created = task.copy(id = nextId++)
        if (then != null) follow[created.id] = then
        _tasks.update { listOf(created) + it }
        persist()
        start(created.id)
        return created.id
    }

    fun download(name: String, size: Long, fileId: String? = null, shareToken: String? = null, publicId: String? = null) {
        val same = _tasks.value.firstOrNull {
            !it.upload && it.phase != TransferPhase.DONE &&
                it.fileId == fileId && it.shareToken == shareToken && it.publicId == publicId
        }
        if (same != null) resume(same)
        else add(CloudTransfer(0, name, size, upload = false, fileId = fileId, shareToken = shareToken, publicId = publicId))
    }

    /** 返回任务编号。[then] 拿到的是文件在云存储里的编号。 */
    fun upload(uri: String, name: String, size: Long, then: (suspend (String) -> Unit)? = null): Long =
        add(CloudTransfer(0, name, size, upload = true, uri = uri), then)

    fun pause(task: CloudTransfer) {
        if (find(task.id)?.active != true) return
        change(task.id) { it.copy(phase = TransferPhase.PAUSED, speed = 0) }
        jobs.remove(task.id)?.cancel()
        persist()
    }

    fun resume(task: CloudTransfer) {
        val now = find(task.id) ?: return
        if (now.active || now.phase == TransferPhase.DONE) return
        change(task.id) { it.copy(phase = TransferPhase.QUEUED, error = null) }
        start(task.id)
    }

    /** 预支或用卡之后，把因为额度停下的任务一起接着下。 */
    fun resumeQuota() = _tasks.value.filter { it.phase == TransferPhase.QUOTA }.forEach(::resume)

    /** 取消未完成的任务并删掉半成品；已完成的只移除记录，文件留着。 */
    fun remove(task: CloudTransfer) {
        _tasks.update { list -> list.filterNot { it.id == task.id } }
        persist()
        val job = jobs.remove(task.id)
        job?.cancel()
        scope.launch {
            job?.join()
            partial(task.id).delete()
            ticks.remove(task.id)
            follow.remove(task.id)
            uploaded.remove(task.id)
            sessions.remove(task.id)?.let { session -> runCatching { remote.abortMultipart(session.info.fileId) } }
        }
    }

    fun clearDone() {
        _tasks.update { list -> list.filter { it.phase != TransferPhase.DONE } }
        persist()
    }

    private fun start(id: Long) {
        jobs[id] = scope.launch {
            val task = find(id) ?: return@launch
            // 上传和下载各排一队，同一队一次传一个；暂停后马上继续时，也在这里等旧的那次收尾
            (if (task.upload) uploads else downloads).withLock {
                change(id) { it.copy(phase = TransferPhase.RUNNING) }
                try {
                    val done = if (task.upload) {
                        val file = uploaded[id] ?: upload(task).also { uploaded[id] = it }
                        follow[id]?.invoke(file)
                        follow.remove(id)
                        uploaded.remove(id)
                        task.copy(fileId = file)
                    } else task.copy(uri = download(task))
                    change(id) {
                        it.copy(phase = TransferPhase.DONE, transferred = it.size, speed = 0, uri = done.uri, fileId = done.fileId)
                    }
                    _completed.update { it + 1 }
                    if (task.upload) finish(done)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    // 正好在出错的同时被暂停或取消，听用户的
                    kotlin.coroutines.coroutineContext.ensureActive()
                    val quota = e is CloudApi.CloudException && e.quotaReason.isNotEmpty()
                    if (!quota) AppLog.warn("cloud", "传输失败", e)
                    change(id) {
                        it.copy(
                            phase = if (quota) TransferPhase.QUOTA else TransferPhase.FAILED,
                            speed = 0,
                            error = reason(e, task.upload),
                            resetAt = (e as? CloudApi.CloudException)?.resetAt ?: 0
                        )
                    }
                }
                persist()
            }
        }
    }

    /** 不占着上传的队伍，下一个文件照常传。 */
    private fun finish(task: CloudTransfer) = scope.launch {
        try {
            if (after(task)) _completed.update { it + 1 }
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            AppLog.warn("cloud", "上传后的收尾没做完", e)
        }
    }

    private fun reason(e: Exception, upload: Boolean): String = when (e) {
        is CloudApi.CloudException -> tr(e.message)
        is PlainException -> e.message.orEmpty()
        is java.io.FileNotFoundException, is SecurityException ->
            if (upload) tr("无法读取文件，它可能被移动或删除了") else tr("无法写入文件，请检查保存位置和剩余空间")
        else -> tr("连接中断，请重试")
    }

    /** 每个任务上次刷新进度的时间和字节数，用来算速度。 */
    private val ticks = ConcurrentHashMap<Long, Pair<Long, Long>>()

    private fun moved(id: Long, bytes: Long, force: Boolean = false) {
        val now = System.nanoTime() / 1_000_000
        val (at, before) = ticks[id] ?: (0L to 0L)
        val elapsed = now - at
        if (!force && elapsed < 250) return
        val speed = if (elapsed in 1..5000 && bytes > before) (bytes - before) * 1000 / elapsed else 0
        ticks[id] = now to bytes
        change(id) {
            it.copy(transferred = bytes, speed = if (speed == 0L) it.speed else if (it.speed == 0L) speed else (it.speed * 7 + speed * 3) / 10)
        }
    }

    /** 网络不稳时同一步最多试三次。 */
    private suspend fun <T> retrying(block: suspend () -> T): T {
        var attempt = 1
        while (true) {
            try {
                return block()
            } catch (e: IOException) {
                if (e is java.io.FileNotFoundException || attempt >= 3) throw e
            }
            delay(1000L * attempt++)
        }
    }

    private suspend fun download(task: CloudTransfer): String {
        val partial = partial(task.id)
        val context = kotlin.coroutines.coroutineContext
        RandomAccessFile(partial, "rw").use { out ->
            if (out.length() > task.size) out.setLength(0)
            var offset = out.length()
            while (offset < task.size) {
                context.ensureActive()
                val end = retrying {
                    try {
                        val chunk = remote.chunk(task.fileId, task.shareToken, task.publicId, offset)
                        out.seek(offset)
                        var position = chunk.start
                        remote.fetch(chunk) { bytes, n ->
                            context.ensureActive()
                            out.write(bytes, 0, n)
                            position += n
                            moved(task.id, position)
                        }
                        chunk.end + 1
                    } catch (e: Exception) {
                        // 退回这一段的开头：服务器 10 分钟内重发同一段不会再扣额度
                        out.setLength(offset)
                        change(task.id) { it.copy(transferred = offset) }
                        throw e
                    }
                }
                offset = end
            }
        }
        context.ensureActive()
        val uri = keep(task.name, partial)
        partial.delete()
        return uri
    }

    /** 传完返回云存储里的文件编号。 */
    private suspend fun upload(task: CloudTransfer): String {
        val context = kotlin.coroutines.coroutineContext
        val category = cloudCategoryOf(task.name)
        if (task.size <= SINGLE_LIMIT) {
            val bytes = open(task.uri).use { it.readBytes() }
            val (fileId, url) = remote.uploadUrl(task.name, bytes.size.toLong(), category)
            retrying { remote.putBytes(url, bytes) }
            context.ensureActive()
            return remote.complete(fileId)
        }
        val session = sessions.getOrPut(task.id) { Session(remote.createMultipart(task.name, task.size, category)) }
        val info = session.info
        try {
            open(task.uri).use { input ->
                skip(input, session.etags.size.toLong() * info.partSize)
                val buffer = ByteArray(info.partSize)
                while (session.etags.size < info.partCount) {
                    context.ensureActive()
                    val index = session.etags.size
                    val wanted = minOf(info.partSize.toLong(), task.size - index.toLong() * info.partSize).toInt()
                    var read = 0
                    while (read < wanted) {
                        val n = input.read(buffer, read, wanted - read)
                        if (n < 0) throw java.io.FileNotFoundException("source is shorter than expected")
                        read += n
                    }
                    val part = if (read == buffer.size) buffer else buffer.copyOf(read)
                    session.etags += retrying { remote.putBytes(remote.partUrl(info.fileId, index + 1), part) }
                    moved(task.id, index.toLong() * info.partSize + read, force = true)
                }
            }
            context.ensureActive()
            return remote.completeMultipart(info.fileId, session.etags).also { sessions.remove(task.id) }
        } catch (e: CloudApi.CloudException) {
            // 会话在服务器上过期了，或文件被拒绝：下次从头传
            if (e.code == 404 || e.code == 400) sessions.remove(task.id)
            throw e
        }
    }

    private fun skip(input: InputStream, count: Long) {
        var left = count
        while (left > 0) {
            val n = input.skip(left)
            if (n > 0) left -= n else if (input.read() >= 0) left-- else throw java.io.FileNotFoundException("source is shorter than expected")
        }
    }

    companion object {
        private const val SINGLE_LIMIT = 5L * 1024 * 1024

        @Volatile private var shared: CloudTransfers? = null

        /** 用过才有。 */
        internal val started: CloudTransfers? get() = shared

        /** 全应用一份，离开页面也接着传。 */
        fun get(context: Context): CloudTransfers = shared ?: synchronized(this) {
            shared ?: context.applicationContext.let { app ->
                CloudTransfers(
                    remote = LiveRemote,
                    folder = File(app.filesDir, "cloud-transfers"),
                    open = { app.contentResolver.openInputStream(Uri.parse(it)) ?: throw java.io.FileNotFoundException(it) },
                    keep = { name, file ->
                        DeviceDownloads.save(app, SettingsStore(app).load().downloadDirUri, safeName(name), mimeOf(name)) { out ->
                            file.inputStream().use { it.copyTo(out) }
                        }.also { StorageCenter.saved(it) }.uri.toString()
                    },
                    after = { CloudThumbs.send(app, Uri.parse(it.uri), it.name, it.fileId.orEmpty()) }
                )
            }.also { shared = it }
        }

        internal fun safeName(name: String): String {
            val clean = name.replace(Regex("[\\x00-\\x1f<>:\"/\\\\|?*]+"), "_").trim().trimStart('.')
            // 一个名字最多 255 字节，中文一个字占 3 个；扩展名要留着
            val extension = clean.substringAfterLast('.', "").takeIf { it.length in 1..10 }?.let { ".$it" }.orEmpty()
            var stem = clean.removeSuffix(extension)
            while (stem.toByteArray().size > 200) stem = stem.substring(0, stem.offsetByCodePoints(stem.length, -1))
            return stem.ifEmpty { "file" } + extension
        }

        fun mimeOf(name: String): String =
            MimeTypeMap.getSingleton().getMimeTypeFromExtension(name.substringAfterLast('.', "").lowercase())
                ?: "application/octet-stream"

        /** 选中的文件叫什么、多大；有的来源不给大小，只能读一遍。 */
        fun describe(context: Context, uri: Uri): Pair<String, Long> {
            var name = uri.lastPathSegment ?: "file"
            var size = -1L
            context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameAt = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sizeAt = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (nameAt >= 0) name = cursor.getString(nameAt) ?: name
                    if (sizeAt >= 0 && !cursor.isNull(sizeAt)) size = cursor.getLong(sizeAt)
                }
            }
            if (size <= 0) {
                size = context.contentResolver.openInputStream(uri)?.use { input ->
                    val buffer = ByteArray(1 shl 16)
                    generateSequence { input.read(buffer).takeIf { it >= 0 } }.fold(0L) { sum, n -> sum + n }
                } ?: throw java.io.FileNotFoundException(uri.toString())
            }
            return name to size
        }
    }
}
