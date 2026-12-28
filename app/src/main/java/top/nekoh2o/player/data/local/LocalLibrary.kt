package top.nekoh2o.player.data.local

import java.io.File
import java.util.concurrent.atomic.AtomicInteger
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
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
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.diagnostics.AppLog

/** 一个扫描位置：用户选的文件夹，或者 [DISK]。 */
@Serializable
data class LocalFolder(
    val uri: String,
    val name: String = "",
    /** 系统给的文件夹编号，用来看一个文件夹是不是在另一个里面。 */
    val id: String = ""
) {
    val isDisk: Boolean get() = uri == DISK

    fun contains(other: LocalFolder): Boolean = id.isNotEmpty() && other.id != id &&
        other.id.startsWith(if (id.endsWith(":")) id else "$id/")

    companion object {
        const val DISK = "disk"
    }
}

/** 扫描到的一个文件。 */
@Serializable
data class LocalFile(
    val uri: String,
    val stamp: String,
    val root: String = "",
    val place: String = "",
    val lyric: String = "",
    val hash: String,
    val title: String,
    val artist: String = "",
    val media: LocalMedia
) {
    val song: Song by lazy(LazyThreadSafetyMode.PUBLICATION) { localSong(hash, title, artist, media) }
}

/** 扫描到哪了：先找文件，再读有变化的。 */
data class ScanProgress(
    val found: Int = 0,
    val done: Int = 0,
    /** 要读多少个；还在找文件时是 null。 */
    val total: Int? = null
)

data class ScanResult(
    val added: Int = 0,
    val removed: Int = 0,
    /** 打不开的扫描位置。 */
    val unreadable: List<LocalFolder> = emptyList()
)

data class LocalLibraryState(
    val loaded: Boolean = false,
    val folders: List<LocalFolder> = emptyList(),
    val wholeDisk: Boolean = false,
    val music: List<LocalFile> = emptyList(),
    val videos: List<LocalFile> = emptyList(),
    val progress: ScanProgress? = null
) {
    val hasSources: Boolean get() = wholeDisk || folders.isNotEmpty()
    val scanning: Boolean get() = progress != null
}

@Serializable
private data class SavedLibrary(
    val folders: List<LocalFolder> = emptyList(),
    val wholeDisk: Boolean = false,
    val renamed: Map<String, String> = emptyMap(),
    val asked: Set<String> = emptySet(),
    val files: List<LocalFile> = emptyList()
)

/** 这台手机上的音乐和视频。文件都留在原来的位置，这里只记它们在哪、是什么。 */
class LocalLibrary(
    private val finder: MediaFinder,
    private val index: File,
    private val scope: CoroutineScope
) {
    private val json = Json { ignoreUnknownKeys = true }
    private val _state = MutableStateFlow(LocalLibraryState())
    val state: StateFlow<LocalLibraryState> = _state.asStateFlow()

    private val lock = Any()
    private var folders = emptyList<LocalFolder>()
    private var wholeDisk = false
    private val files = LinkedHashMap<String, LocalFile>()

    /** 文件改了标签以后标识会变，歌单里记的还是旧的：旧标识对应的新标识。 */
    private var renamed = emptyMap<String, String>()

    /** 已经问过要不要扫描的歌，不反复问。 */
    private var asked = emptySet<String>()

    @Volatile private var known = emptyMap<String, LocalFile>()

    private val loading = scope.async {
        runCatching { if (index.exists()) json.decodeFromString<SavedLibrary>(index.readText()) else null }
            // 只是一份索引，重新扫描就有
            .onFailure { AppLog.warn("local", "本地媒体索引读不出来：${it.javaClass.simpleName}") }
            .getOrNull()?.let { saved ->
                synchronized(lock) {
                    folders = saved.folders
                    wholeDisk = saved.wholeDisk
                    renamed = saved.renamed
                    asked = saved.asked
                    saved.files.forEach { files[it.uri] = it }
                }
            }
        publish(loaded = true)
    }

    /** 等记录读完。 */
    suspend fun ready() = loading.await()

    private fun publish(loaded: Boolean = _state.value.loaded) = synchronized(lock) {
        val unique = LinkedHashMap<String, LocalFile>()
        // 同一个文件扫到几次时，留旁边有歌词的那份
        files.values.forEach { file ->
            val kept = unique[file.hash]
            if (kept == null || kept.lyric.isEmpty() && file.lyric.isNotEmpty()) unique[file.hash] = file
        }
        known = unique
        val (videos, music) = unique.values.sortedBy { it.title.lowercase() }.partition { it.media.isVideo }
        _state.update {
            it.copy(loaded = loaded, folders = folders, wholeDisk = wholeDisk, music = music, videos = videos)
        }
    }

    /** 标识是 [hash] 的文件；这台手机上没有就是 null。 */
    fun fileOf(hash: String): LocalFile? {
        val now = known
        var wanted = hash
        repeat(8) {
            now[wanted]?.let { return it }
            wanted = renamed[wanted] ?: return null
        }
        return null
    }

    fun fileOf(song: Song): LocalFile? = if (song.isLocal) fileOf(song.hash) else null

    /** 播放时发现文件没了，从列表里拿掉。 */
    fun forget(file: LocalFile) {
        synchronized(lock) { files.remove(file.uri) } ?: return
        publish()
        save()
    }

    // ---- 扫描 ----

    suspend fun addFolder(folder: LocalFolder): ScanResult? {
        ready()
        synchronized(lock) {
            if (folders.none { it.uri == folder.uri || it.contains(folder) }) {
                folders = folders.filterNot(folder::contains) + folder
            }
        }
        publish()
        return scan()
    }

    suspend fun addWholeDisk(): ScanResult? {
        ready()
        synchronized(lock) { wholeDisk = true }
        publish()
        return scan()
    }

    /** 不再扫描这个位置；里面的文件从列表里拿掉，不动文件本身。 */
    fun remove(folder: LocalFolder) {
        synchronized(lock) {
            if (folder.isDisk) wholeDisk = false else folders = folders.filterNot { it.uri == folder.uri }
            files.values.removeAll { it.root == folder.uri }
        }
        publish()
        save()
    }

    private val run = AtomicInteger()
    private var job: Job? = null

    /** 扫描所有选过的地方，只读新的和改过的。取消了是 null，已经读好的留着。 */
    suspend fun scan(): ScanResult? {
        ready()
        val work = synchronized(lock) {
            if (_state.value.scanning || !wholeDisk && folders.isEmpty()) return null
            val id = run.incrementAndGet()
            show(id, ScanProgress())
            scope.async(start = CoroutineStart.LAZY) { scanAll(id) }.also { job = it }
        }
        return try {
            work.await()
        } catch (e: CancellationException) {
            // 是用户点了取消，还是等结果的界面没了
            currentCoroutineContext().ensureActive()
            null
        }
    }

    fun cancel() {
        run.incrementAndGet()
        job?.cancel()
        _state.update { it.copy(progress = null) }
        save()
    }

    private fun show(id: Int, progress: ScanProgress) {
        if (id == run.get()) _state.update { it.copy(progress = progress) }
    }

    private suspend fun scanAll(id: Int): ScanResult {
        try {
            val roots = synchronized(lock) { listOfNotNull(LocalFolder(LocalFolder.DISK).takeIf { wholeDisk }) + folders }
            val found = LinkedHashMap<String, FoundMedia>()
            val unreadable = ArrayList<LocalFolder>()
            for (root in roots) {
                val before = found.size
                val list = finder.list(root) { show(id, ScanProgress(found = before + it)) }
                if (list == null) unreadable += root else list.forEach { found[it.uri] = it }
            }
            val opened = roots.map { it.uri }.toSet() - unreadable.map { it.uri }.toSet()
            val saved = synchronized(lock) { files.values.toList() }
            val gone = saved.filter { file ->
                file.uri !in found && (file.root in opened || file.root.isEmpty() && finder.find(file.uri) == null)
            }
            synchronized(lock) { gone.forEach { files.remove(it.uri) } }
            val before = synchronized(lock) { files.size }
            val stamps = saved.associate { it.uri to it.stamp }
            // 歌词可以后来才放到旁边，歌本身没变也要记上
            synchronized(lock) {
                for (entry in files) {
                    val lyric = found[entry.key]?.lyric ?: continue
                    if (lyric != entry.value.lyric) entry.setValue(entry.value.copy(lyric = lyric))
                }
            }
            readAll(found.values.filter { stamps[it.uri] != it.stamp }, id, found.size)
            return ScanResult(
                added = (synchronized(lock) { files.size } - before).coerceAtLeast(0),
                removed = gone.size,
                unreadable = unreadable
            )
        } finally {
            publish()
            if (id == run.get()) _state.update { it.copy(progress = null) }
            save()
        }
    }

    private suspend fun readAll(fresh: List<FoundMedia>, id: Int, found: Int) = coroutineScope {
        val next = AtomicInteger()
        val done = AtomicInteger()
        var shown = 0L
        var saved = System.nanoTime()
        fun tell() {
            show(id, ScanProgress(found, done.get(), fresh.size))
            publish()
        }
        if (fresh.isNotEmpty()) tell()
        repeat(READERS) {
            launch {
                while (true) {
                    val file = fresh.getOrNull(next.getAndIncrement()) ?: break
                    ensureActive()
                    finder.read(file)?.let(::remember)
                    done.incrementAndGet()
                    val now = System.nanoTime()
                    // 几千个文件时不用每个都刷新一遍界面；软件可能在后台被系统关掉，隔一会儿存一次
                    synchronized(next) {
                        if (now - shown > 250_000_000L) { shown = now; true } else false
                    }.let { if (it) tell() }
                    synchronized(next) {
                        if (now - saved > 15_000_000_000L) { saved = now; true } else false
                    }.let { if (it) save() }
                }
            }
        }
    }

    private fun remember(file: LocalFile) = synchronized(lock) {
        val old = files[file.uri]
        // 同一个文件换了位置，传过云存储的记录还在
        val cloudId = known[file.hash]?.media?.cloudId.orEmpty()
        files[file.uri] = if (cloudId.isEmpty()) file else file.copy(media = file.media.copy(cloudId = cloudId))
        if (old != null && old.hash != file.hash) renamed = renamed + (old.hash to file.hash) - file.hash
    }

    /** 单独读一个文件（从云存储下载的），不影响正在进行的扫描。 */
    suspend fun identify(uri: String): LocalFile? {
        ready()
        val found = finder.find(uri) ?: return null
        synchronized(lock) { files[uri]?.takeIf { it.stamp == found.stamp } }?.let { return it }
        val file = finder.read(found) ?: return null
        remember(file)
        publish()
        save()
        return file
    }

    /** 标识是 [hash] 的文件传到了自己的云存储。 */
    fun setCloudId(hash: String, cloudId: String) {
        synchronized(lock) {
            for (entry in files) {
                val file = entry.value
                if (file.hash == hash) entry.setValue(file.copy(media = file.media.copy(cloudId = cloudId)))
            }
        }
        publish()
        save()
    }

    /** [songs] 里还没问过要不要扫描的；问过以后不再重复问。 */
    fun takeUnasked(songs: List<Song>): List<Song> {
        val fresh = synchronized(lock) {
            songs.filter { it.hash !in asked }.also { fresh -> asked = asked + fresh.map { it.hash } }
        }
        if (fresh.isNotEmpty()) save()
        return fresh
    }

    // ---- 保存 ----

    private val writing = Mutex()

    private fun save(): Job = scope.launch {
        writing.withLock {
            val saved = synchronized(lock) { SavedLibrary(folders, wholeDisk, renamed, asked, files.values.toList()) }
            runCatching {
                // 先写到旁边再换过去：写到一半被关掉时，原来的记录还在
                val next = File(index.path + ".tmp")
                next.writeText(json.encodeToString(saved))
                if (!next.renameTo(index)) throw java.io.IOException("rename failed")
            }.onFailure { AppLog.warn("local", "本地媒体索引没存上：${it.javaClass.simpleName}") }
        }
    }

    private companion object {
        const val READERS = 3
    }
}
