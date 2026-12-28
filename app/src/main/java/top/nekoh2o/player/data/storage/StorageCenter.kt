package top.nekoh2o.player.data.storage

import android.content.Context
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.cache.MusicCache
import top.nekoh2o.player.data.cloud.CloudTransfers
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.DeviceDownloads
import top.nekoh2o.player.data.repo.DownloadIndex
import top.nekoh2o.player.data.repo.VideoDownloader
import top.nekoh2o.player.data.wallpaper.WallpaperCache
import top.nekoh2o.player.data.wallpaper.WallpaperLibrary

/** 退出登录要连界面上的状态一起清，所以由界面来做。 */
interface StorageAccounts {
    fun name(id: String): String
    suspend fun signOut(id: String)
}

/** 全应用一份的存储管理，和它要知道的几件事：在放哪首歌、背景是哪张图。 */
object StorageCenter {
    @Volatile
    lateinit var keeper: StorageKeeper
        private set

    /** 播放器里的这首，暂停着也算。 */
    @Volatile
    var current: Song? = null
        private set

    @Volatile
    var accounts: StorageAccounts? = null

    private var lastUse: Pair<StorageKind, String>? = null

    fun start(context: Context, scope: CoroutineScope) {
        val app = context.applicationContext
        val book = StorageBook(app.getSharedPreferences("storage", Context.MODE_PRIVATE))
        val videos = { VideoDownloader.get(app) }
        val cloud = { CloudTransfers.get(app) }
        val wallpapers = WallpaperLibrary.get(app).cache
        lastUse = null
        keeper = StorageKeeper(
            book,
            listOf(
                MusicShelf { current },
                WallpaperShelf(wallpapers, scope),
                DownloadShelf(app, book, videos, cloud) { current },
                OtherShelf(app, videos, cloud),
                AccountShelf { accounts },
                AppShelf(app)
            ),
            scope
        )
        MusicCache.onAdded = { keeper.added(StorageKind.MUSIC) }
        keeper.schedule()
        scope.launch { follow(wallpapers) }
    }

    fun added(kind: StorageKind) = keeper.added(kind)

    /** 播放器换了歌、开始或停下时都来说一声；[audible] 是真的在出声。 */
    @Synchronized
    fun played(song: Song?, audible: Boolean) {
        if (current?.let(MusicCache::cacheKeyForSong) != song?.let(MusicCache::cacheKeyForSong)) {
            current = song
            keeper.changed(StorageKind.MUSIC)
            keeper.changed(StorageKind.DOWNLOAD)
        }
        if (song == null || !audible) return
        val use = if (DownloadIndex.isDownloaded(song)) StorageKind.DOWNLOAD to DownloadShelf.songId(song)
        else StorageKind.MUSIC to (MusicCache.openedKey(song) ?: return)
        if (use == lastUse) return
        lastUse = use
        keeper.touch(use.first, use.second)
    }

    /** 壁纸多了、换了背景，都从缓存里看得出来。 */
    private suspend fun follow(cache: WallpaperCache) {
        var count = 0
        var shown = emptySet<String>()
        cache.items.collect { items ->
            val now = items.filter { it.inUse }.map { it.id }.toSet()
            (now - shown).forEach { keeper.touch(StorageKind.WALLPAPER, it) }
            if (items.size > count) keeper.added(StorageKind.WALLPAPER) else keeper.changed(StorageKind.WALLPAPER)
            shown = now
            count = items.size
        }
    }

    /** 视频和云端文件存到了用户的文件夹里。 */
    internal fun saved(saved: DeviceDownloads.Saved) {
        keeper.book.addSaved(saved.uri.toString(), saved.name)
        keeper.added(StorageKind.DOWNLOAD)
    }
}
