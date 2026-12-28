package top.nekoh2o.player.data.cache

import top.nekoh2o.player.data.plugins.isBuiltinSong
import top.nekoh2o.player.data.plugins.pluginQuality
import top.nekoh2o.player.data.plugins.qualityKey
import android.content.Context
import androidx.media3.common.C
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DataSource
import androidx.media3.datasource.cache.CacheDataSource
import androidx.media3.datasource.cache.Cache
import androidx.media3.datasource.cache.CacheEvictor
import androidx.media3.datasource.cache.CacheSpan
import androidx.media3.datasource.cache.ContentMetadata
import androidx.media3.datasource.cache.ContentMetadataMutations
import androidx.media3.datasource.cache.SimpleCache
import androidx.media3.database.StandaloneDatabaseProvider
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import top.nekoh2o.player.data.model.Song

@OptIn(UnstableApi::class)
object MusicCache {

    private const val SONG = "custom_song"
    private val json = Json { ignoreUnknownKeys = true }

    @Volatile
    private var instance: SimpleCache? = null

    /** 每存下一段就叫一次。留多少、先删哪首由存储管理定，缓存自己不删。 */
    @Volatile
    var onAdded: () -> Unit = {}

    private object Keeper : CacheEvictor {
        override fun requiresCacheSpanTouches() = false
        override fun onCacheInitialized() {}
        override fun onStartFile(cache: Cache, key: String, position: Long, length: Long) {}
        override fun onSpanAdded(cache: Cache, span: CacheSpan) = onAdded()
        override fun onSpanRemoved(cache: Cache, span: CacheSpan) {}
        override fun onSpanTouched(cache: Cache, oldSpan: CacheSpan, newSpan: CacheSpan) {}
    }

    /** 缓存里的一首歌，同一首的不同音质分开算。 */
    class Entry(val key: String, val size: Long, val complete: Boolean, val saved: Long, val song: Song?) {
        val base: String get() = key.substringBefore(":quality:")
        val quality: String get() = key.substringAfter(":quality:", "")
    }

    @Synchronized
    fun init(context: Context) {
        if (instance != null) return

        val appContext = context.applicationContext
        val cacheDirectory = File(appContext.cacheDir, "music")
        instance = runCatching {
            SimpleCache(cacheDirectory, Keeper, StandaloneDatabaseProvider(appContext))
        }.getOrElse { error ->
            // 上一次进程异常退出可能留下损坏的缓存数据库，清空后重试一次；
            // 仍失败时退化为无缓存播放，不能让整个应用启动失败。
            android.util.Log.e("MusicCache", "缓存初始化失败，清理缓存目录后重试", error)
            runCatching { cacheDirectory.deleteRecursively() }
            runCatching {
                SimpleCache(cacheDirectory, Keeper, StandaloneDatabaseProvider(appContext))
            }.onFailure {
                android.util.Log.e("MusicCache", "缓存仍不可用，本次启动不启用缓存", it)
            }.getOrNull()
        }
    }

    fun dataSourceFactory(
        upstreamFactory: DataSource.Factory
    ): DataSource.Factory {
        val cache = instance ?: return upstreamFactory

        return CacheDataSource.Factory()
            .setCache(cache)
            .setUpstreamDataSourceFactory(upstreamFactory)
            .setFlags(CacheDataSource.FLAG_IGNORE_CACHE_ON_ERROR)
    }

    fun entries(): List<Entry> {
        val cache = instance ?: return emptyList()
        return cachedKeys().mapNotNull { key ->
            val spans = cache.getCachedSpans(key).ifEmpty { return@mapNotNull null }
            val song = cache.getContentMetadata(key).get(SONG, null as String?)
                ?.let { runCatching { json.decodeFromString<Song>(it) }.getOrNull() }
            Entry(key, spans.sumOf { it.length }, isFullyCached(key), spans.maxOf { it.lastTouchTimestamp }, song)
        }
    }

    /** 放一首歌时最近一次用的是哪份缓存：歌 → 带音质的键。 */
    private val opened = ConcurrentHashMap<String, String>()

    fun openedKey(song: Song): String? = opened[cacheKeyForSong(song)]

    /** 开始读写一份缓存时记下是哪首歌，列表里才有名字和封面。 */
    fun opened(key: String, song: Song) {
        opened[cacheKeyForSong(song)] = key
        val cache = instance ?: return
        if (song.nm.isBlank()) return
        runCatching {
            val text = json.encodeToString(song)
            if (cache.getContentMetadata(key).get(SONG, null as String?) == text) return
            cache.applyContentMetadataMutations(key, ContentMetadataMutations().set(SONG, text))
        }.onFailure { android.util.Log.w("MusicCache", "歌曲信息没记下来", it) }
    }

    fun cachedKeys(): Set<String> = instance?.keys?.toSet() ?: emptySet()

    /**
     * 判断缓存条目是否已经完整写入。仅检查 keys 会把分片缓存误报为可离线播放，
     * 因此还需要比较缓存记录的内容长度和已缓存字节数。
     */
    fun isFullyCached(key: String): Boolean {
        val cache = instance ?: return false
        val length = ContentMetadata.getContentLength(cache.getContentMetadata(key))
        return length != C.LENGTH_UNSET.toLong() &&
            length > 0L &&
            cache.isCached(key, 0L, length)
    }

    fun cacheKeyForSong(songId: Long): String = songId.toString()
    fun cacheKeyForSong(song: Song): String =
        if (song.source == "netease") cacheKeyForSong(song.id) else song.source + ":" + song.hash.ifEmpty { song.id.toString() }

    /** Prefer the requested cached format, otherwise the highest complete local format. */
    fun offlineKey(song: Song, preferred: String): String? {
        val base = cacheKeyForSong(song)
        val prefix = base + ":quality:"
        val mapped = top.nekoh2o.player.data.repo.SongQualityRepository.preferredFor(song.source, preferred)
        val quality = top.nekoh2o.player.data.repo.SongQualityRepository
        val gateway = isBuiltinSong(song)
        return cachedKeys().filter { it.startsWith(prefix) && isFullyCached(it) }
            .sortedWith(compareByDescending<String> {
                val id = it.removePrefix(prefix)
                // 内置音源的歌可能是按官方的音质名存的
                id == mapped || gateway && qualityKey(id) == qualityKey(preferred) ||
                    id.startsWith("cit-") && qualityKey(id.removePrefix("cit-")) == qualityKey(preferred)
            }.thenByDescending {
                val id = it.removePrefix(prefix)
                if (id.startsWith("cit-")) pluginQuality(id.removePrefix("cit-")).rank
                else if (song.source == "kugou" || gateway && id !in quality.ncLevels) quality.kgLabels[id]?.second ?: -1
                else quality.ncLevels.indexOf(id)
            }).firstOrNull() ?: base.takeIf { isFullyCached(it) }
    }

    @Synchronized
    fun remove(key: String) {
        val cache = instance ?: return
        runCatching {
            cache.removeResource(key)
        }
    }
}
