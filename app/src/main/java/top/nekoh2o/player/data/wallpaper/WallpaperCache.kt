package top.nekoh2o.player.data.wallpaper

import android.content.Context
import java.io.File
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.encodeToString
import top.nekoh2o.player.data.store.StoredJson
import top.nekoh2o.player.diagnostics.AppLog

/** 存一段文字的地方，测试里换成内存。 */
interface WallpaperStore {
    fun read(): String?
    fun write(text: String)
}

internal class PreferencesWallpaperStore(context: Context, private val key: String) : WallpaperStore {
    private val prefs = context.applicationContext.getSharedPreferences("wallpapers", Context.MODE_PRIVATE)
    override fun read(): String? = prefs.getString(key, null)
    override fun write(text: String) = prefs.edit().putString(key, text).apply()
}

/** 本机存着的一张壁纸。 */
data class CachedWallpaper(
    val wallpaper: Wallpaper,
    val path: String,
    /** 视频不能放的时候显示的那一帧。 */
    val poster: String?,
    val bytes: Long,
    /** 上次用它是什么时候，毫秒。 */
    val usedAt: Long,
    /** 用户说过要留着，清空和自动清理都不删。 */
    val kept: Boolean = false,
    /** 现在横屏或竖屏正用着它。 */
    val inUse: Boolean = false
) {
    val id: String get() = wallpaper.id
    val name: String get() = wallpaper.title

    /** 只有本机这一份，删了就找不回来。 */
    val onlyCopy: Boolean get() = wallpaper.source == WallpaperSource.LOCAL && !wallpaper.inCloud

    /** 静止时显示的图。 */
    val still: String? get() = if (wallpaper.video) poster else path
}

/**
 * 壁纸在本机的文件。随机到的、从云端下的放缓存目录，从本机加的放数据目录（系统清缓存时不会丢）。
 *
 * 存储管理页用这四个：[list]、[remove]、[clear]、[setKept]。
 */
class WallpaperCache(
    private val store: WallpaperStore,
    cacheRoot: File,
    dataRoot: File,
    /** 下载来的壁纸最多占这么多，超过就从最久没用的开始删。默认不限，由存储管理按用户的规则删。 */
    private val maxBytes: Long = Long.MAX_VALUE,
    private val now: () -> Long = System::currentTimeMillis
) {
    @Serializable
    private data class Row(val wallpaper: Wallpaper, val usedAt: Long = 0, val kept: Boolean = false)

    private val downloads = File(cacheRoot, "wallpapers")
    private val thumbs = File(downloads, "thumbs")
    private val own = File(dataRoot, "wallpapers")
    private val lock = Mutex()
    private val entries = LinkedHashMap<String, CachedWallpaper>()
    private var loaded = false
    private var inUse = emptySet<String>()
    private val _items = MutableStateFlow<List<CachedWallpaper>>(emptyList())

    /** 每一张和它的大小，最近用过的在前。 */
    val items: StateFlow<List<CachedWallpaper>> = _items.asStateFlow()

    private suspend fun <T> locked(block: () -> T): T = withContext(Dispatchers.IO) {
        lock.withLock {
            if (!loaded) {
                loaded = true
                restore()
            }
            block()
        }
    }

    suspend fun load() = locked { }

    private fun restore() {
        thumbs.mkdirs()
        own.mkdirs()
        // 清单坏了：下载过的重新下就好，用户自己加的文件还在目录里，不去动它
        val rows = runCatching { StoredJson.decodeFromString<List<Row>>(store.read() ?: "[]") }.getOrDefault(emptyList())
        for (row in rows) {
            val wallpaper = row.wallpaper.checked() ?: continue
            val file = pictureFile(wallpaper)
            if (file.length() == 0L) continue
            entries[wallpaper.id] = CachedWallpaper(
                wallpaper, file.path, posterFile(wallpaper).takeIf { wallpaper.video && it.exists() }?.path,
                file.length(), row.usedAt, row.kept
            )
        }
        sweep()
        _items.value = sorted()
    }

    /** 下到一半的、清单里没有的下载文件，用不上了。 */
    private fun sweep() {
        val known = entries.values.flatMap { listOfNotNull(it.path, it.poster) }.toSet()
        downloads.listFiles()?.forEach { if (it.isFile && it.path !in known && OURS.matches(it.name)) it.delete() }
        own.listFiles()?.forEach { if (it.name.endsWith(".part")) it.delete() }
    }

    private fun sorted() = entries.values.sortedByDescending { it.usedAt }

    private fun base(wallpaper: Wallpaper) = File(if (wallpaper.source == WallpaperSource.LOCAL) own else downloads, wallpaper.id).path
    private fun pictureFile(wallpaper: Wallpaper) = File(base(wallpaper) + if (wallpaper.video) ".video" else ".image")
    private fun posterFile(wallpaper: Wallpaper) = File(base(wallpaper) + ".poster")
    private fun thumbFile(wallpaper: Wallpaper) =
        if (wallpaper.source == WallpaperSource.LOCAL) File(base(wallpaper) + ".thumb") else File(thumbs, "${wallpaper.id}.jpg")

    // ---------- 给存储管理页 ----------

    suspend fun list(): List<CachedWallpaper> = locked { _items.value }

    /** 下载来的一共占多少，不算用户自己从本机加的。 */
    val downloadedBytes: Long get() = _items.value.filter { it.wallpaper.source != WallpaperSource.LOCAL }.sumOf { it.bytes }

    /** 删一张。正在用的也能删，壁纸会换成别的或变回纯色。 */
    suspend fun remove(id: String): Boolean = locked {
        val entry = entries[id] ?: return@locked false
        delete(entry)
        changed()
        true
    }

    /** 清空，返回空出多少字节。留着的、正在用的、只有本机这一份的不删。 */
    suspend fun clear(): Long = locked {
        var freed = 0L
        for (entry in entries.values.toList()) {
            if (entry.kept || entry.inUse || entry.onlyCopy) continue
            delete(entry)
            freed += entry.bytes
        }
        thumbs.listFiles()?.forEach { file ->
            val size = file.length()
            if (file.isFile && file.delete()) freed += size
        }
        changed()
        freed
    }

    /** 标记要不要留着。 */
    suspend fun setKept(id: String, kept: Boolean) = locked {
        val entry = entries[id]
        if (entry != null && entry.kept != kept) {
            entries[id] = entry.copy(kept = kept)
            changed()
        }
    }

    // ---------- 给壁纸库 ----------

    operator fun get(id: String?): CachedWallpaper? = _items.value.firstOrNull { it.id == id }
    fun has(id: String?): Boolean = get(id) != null

    /** 用户自己加的放在这里；复制进来时也先写在这里，同一个分区改名就行。 */
    val ownFolder: File get() = own

    /** 没下完的先写在这里。 */
    fun partFile(wallpaper: Wallpaper) = File(base(wallpaper) + ".part")

    /** 收下写好的文件；[from] 会被移走。 */
    suspend fun put(wallpaper: Wallpaper, from: File, poster: ByteArray? = null, thumb: ByteArray? = null): CachedWallpaper = locked {
        val entry = accept(wallpaper, from, poster, thumb)
        trim(entry.id)
        changed()
        entry
    }

    private fun accept(wallpaper: Wallpaper, from: File, poster: ByteArray?, thumb: ByteArray?): CachedWallpaper {
        val file = pictureFile(wallpaper)
        if (!from.renameTo(file)) {
            // 别的分区不能直接改名；先复制成别的名字，断电也不会留下半张
            val part = partFile(wallpaper)
            if (part != from) from.copyTo(part, overwrite = true)
            if (!part.renameTo(file)) throw IOException("can't store ${file.name}")
            from.delete()
        }
        if (poster != null) posterFile(wallpaper).writeBytes(poster)
        if (thumb != null) thumbFile(wallpaper).writeBytes(thumb)
        val bytes = file.length()
        return CachedWallpaper(
            wallpaper.copy(size = bytes), file.path, poster?.let { posterFile(wallpaper).path }, bytes, now(),
            kept = entries[wallpaper.id]?.kept ?: false, inUse = wallpaper.id in inUse
        ).also { entries[wallpaper.id] = it }
    }

    /** 云端那份没了，本机这份就成了唯一一份，挪到不会被系统清掉的地方。 */
    suspend fun adopt(id: String): Wallpaper? = locked {
        val entry = entries[id] ?: return@locked null
        val local = entry.wallpaper.copy(source = WallpaperSource.LOCAL, cloudId = "", fileId = "", shared = false, thumb = "")
        val moved = if (entry.wallpaper.source == WallpaperSource.LOCAL) {
            local.also { entries[id] = entry.copy(wallpaper = it) }
        } else {
            val small = thumbFile(entry.wallpaper)
            accept(local, File(entry.path), entry.poster?.let { File(it).readBytes() }, small.takeIf { it.exists() }?.readBytes()).wallpaper
                .also { entry.poster?.let { old -> File(old).delete() } }
        }
        changed()
        moved
    }

    /** 云端编号之类变了，文件不动。 */
    suspend fun describe(wallpaper: Wallpaper) = locked {
        val entry = entries[wallpaper.id]
        if (entry != null && entry.wallpaper.source == wallpaper.source && entry.wallpaper != wallpaper) {
            entries[wallpaper.id] = entry.copy(wallpaper = wallpaper)
            changed()
        }
    }

    /** 现在横屏、竖屏用的是哪几张。 */
    suspend fun use(ids: Set<String>) = locked {
        if (ids != inUse) {
            inUse = ids
            for (entry in entries.values.toList()) {
                val used = entry.id in ids
                if (used != entry.inUse) entries[entry.id] = entry.copy(inUse = used, usedAt = if (used) now() else entry.usedAt)
            }
            changed()
        }
    }

    private val thumbLocks = ConcurrentHashMap<String, Mutex>()
    private val thumbSlots = Semaphore(6)

    /** 小图，看过一次就留在本机。拿不到时是 null，下次再试。 */
    suspend fun thumb(wallpaper: Wallpaper, fetch: suspend (path: String, target: File) -> Unit): File? {
        load()
        return withContext(Dispatchers.IO) {
            val file = thumbFile(wallpaper)
            thumbLocks.getOrPut(wallpaper.id) { Mutex() }.withLock {
                if (file.exists()) return@withLock file
                if (wallpaper.thumb.isEmpty()) return@withLock get(wallpaper.id)?.still?.let(::File)
                val part = File(file.path + ".part")
                try {
                    thumbSlots.withPermit { fetch(wallpaper.thumb, part) }
                    file.takeIf { part.renameTo(it) }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    null
                }
            }
        }
    }

    /** 下载来的超过上限时，从最久没用的开始删。 */
    private fun trim(except: String) {
        val downloaded = entries.values.filter { it.wallpaper.source != WallpaperSource.LOCAL }.sortedBy { it.usedAt }
        var total = downloaded.sumOf { it.bytes }
        for (entry in downloaded) {
            if (total <= maxBytes) return
            if (entry.kept || entry.inUse || entry.id == except) continue
            delete(entry)
            total -= entry.bytes
        }
    }

    private fun delete(entry: CachedWallpaper) {
        File(entry.path).delete()
        entry.poster?.let { File(it).delete() }
        if (entry.wallpaper.source == WallpaperSource.LOCAL) thumbFile(entry.wallpaper).delete()
        entries.remove(entry.id)
    }

    private fun changed() {
        _items.value = sorted()
        runCatching { store.write(StoredJson.encodeToString(entries.values.map { Row(it.wallpaper, it.usedAt, it.kept) })) }
            .onFailure { AppLog.warn("wallpaper", "壁纸清单没存上", it) }
    }

    private companion object {
        /** 下载文件夹里自己起的名字；别的文件不碰。 */
        val OURS = Regex("(site|cloud|local)-[A-Za-z0-9_-]+\\.(image|video|poster|part)")
    }
}
