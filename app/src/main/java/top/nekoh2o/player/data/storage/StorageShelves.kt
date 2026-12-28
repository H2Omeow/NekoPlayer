package top.nekoh2o.player.data.storage

import android.app.usage.StorageStatsManager
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Process
import android.os.storage.StorageManager
import coil.annotation.ExperimentalCoilApi
import coil.imageLoader
import java.io.File
import java.io.IOException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import top.nekoh2o.player.PlayerApp
import top.nekoh2o.player.data.bilibili.BiliSession
import top.nekoh2o.player.data.cache.MusicCache
import top.nekoh2o.player.data.cloud.CloudTransfer
import top.nekoh2o.player.data.cloud.CloudTransfers
import top.nekoh2o.player.data.cloud.TransferPhase
import top.nekoh2o.player.data.model.DownloadedSong
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.net.CookieStore
import top.nekoh2o.player.data.repo.DeviceFiles
import top.nekoh2o.player.data.repo.DownloadIndex
import top.nekoh2o.player.data.repo.SongQualityRepository
import top.nekoh2o.player.data.repo.VideoDownloadPhase
import top.nekoh2o.player.data.repo.VideoDownloadTask
import top.nekoh2o.player.data.repo.VideoDownloader
import top.nekoh2o.player.data.wallpaper.WallpaperCache
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.diagnostics.CrashLog
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.update.InstallState
import top.nekoh2o.player.update.UpdateInstaller

private fun files(root: File?): List<File> = root?.walkTopDown()?.filter { it.isFile }?.toList().orEmpty()

private fun sameSong(first: Song?, second: Song) =
    first != null && MusicCache.cacheKeyForSong(first) == MusicCache.cacheKeyForSong(second)

private fun songDetail(vararg parts: String) = parts.filter { it.isNotBlank() }.joinToString(" · ")

/** 逐个删，删不掉的留到最后一起报。 */
private inline fun <T> each(items: Iterable<T>, work: (T) -> Unit) {
    var failure: Exception? = null
    for (item in items) {
        try {
            work(item)
        } catch (e: Exception) {
            failure = e
        }
    }
    failure?.let { throw it }
}

class MusicShelf(private val current: () -> Song?) : StorageShelf {
    override val kind = StorageKind.MUSIC

    private fun playing(base: String) = current()?.let(MusicCache::cacheKeyForSong) == base

    override suspend fun list(): List<StorageItem> {
        val entries = MusicCache.entries()
        // 旧版本存下的没有记歌名，到收藏、歌单和播放记录里找
        val known = if (entries.all { it.song != null }) emptyMap() else knownSongs().associateBy(MusicCache::cacheKeyForSong)
        return entries.map { entry ->
            val song = entry.song ?: known[entry.base]
            StorageItem(
                kind = kind,
                id = entry.key,
                title = song?.nm ?: tr("未知歌曲"),
                detail = songDetail(
                    song?.ar.orEmpty(),
                    if (entry.quality.isEmpty()) "" else SongQualityRepository.labelOf(entry.quality),
                    if (entry.complete) "" else tr("没存完")
                ),
                size = entry.size,
                used = entry.saved,
                inUse = playing(entry.base),
                image = song?.pc,
                song = song,
                source = entry
            )
        }
    }

    private fun knownSongs(): List<Song> = runCatching {
        val local = PlayerApp.instance.localStore
        DownloadIndex.all().map { it.song } + local.playlists.flatMap { it.songs.toList() } + local.favorites.toList() + local.history.toList()
    }.getOrDefault(emptyList())

    override suspend fun remove(items: List<StorageItem>) = items.forEach { item ->
        // 列出来以后可能又开始放了
        if (!playing((item.source as MusicCache.Entry).base)) MusicCache.remove(item.id)
    }
}

/** 壁纸库存在本机的，「保留」也记在它那边。 */
class WallpaperShelf(private val cache: WallpaperCache, private val scope: CoroutineScope) : StorageShelf {
    override val kind = StorageKind.WALLPAPER

    override suspend fun list(): List<StorageItem> = cache.list().map {
        StorageItem(
            kind = kind,
            id = it.id,
            title = it.name,
            size = it.bytes,
            used = it.usedAt,
            kept = it.kept,
            inUse = it.inUse,
            onlyCopy = it.onlyCopy,
            path = it.still
        )
    }

    override suspend fun remove(items: List<StorageItem>) = items.forEach { if (cache[it.id]?.inUse != true) cache.remove(it.id) }

    override fun keep(item: StorageItem, kept: Boolean): Boolean {
        scope.launch { cache.setKept(item.id, kept) }
        return true
    }
}

/** 下载的歌、B 站视频、云存储里存到手机的文件。 */
class DownloadShelf(
    private val context: Context,
    private val book: StorageBook,
    private val videos: () -> VideoDownloader,
    private val cloud: () -> CloudTransfers,
    private val current: () -> Song?
) : StorageShelf {
    override val kind = StorageKind.DOWNLOAD

    companion object {
        fun songId(song: Song) = "song:${song.source}:${song.id}"
        fun fileId(uri: String) = "file:$uri"
    }

    private fun songs() = DownloadIndex.all().mapNotNull { entry ->
        // 存储卡没插上、文件被别的软件删了，都不算占地方
        val size = runCatching { DeviceFiles.size(context, entry.audioUri) }.getOrNull() ?: return@mapNotNull null
        val lyrics = entry.lrcPath?.let { runCatching { DeviceFiles.size(context, it) }.getOrNull() } ?: 0
        StorageItem(
            kind = kind,
            id = songId(entry.song),
            title = entry.song.nm,
            detail = songDetail(entry.song.ar, SongQualityRepository.labelOf(entry.quality)),
            size = size + lyrics,
            used = entry.downloadedAt,
            inUse = sameSong(current(), entry.song),
            image = entry.song.pc,
            path = entry.audioUri,
            song = entry.song,
            source = entry
        )
    }

    private fun saved(): List<StorageItem> {
        // 升级前就下好的云端文件，传输记录里还有
        cloud().tasks.value.forEach { if (!it.upload && it.phase == TransferPhase.DONE && it.uri.isNotEmpty()) book.addSaved(it.uri, it.name) }
        val gone = HashSet<String>()
        val items = book.saved.mapNotNull { file ->
            val size = try {
                DeviceFiles.size(context, file.uri)
            } catch (_: Exception) {
                // 没插存储卡或者没有权限看，先记着
                return@mapNotNull null
            }
            if (size == null) {
                gone += file.uri
                return@mapNotNull null
            }
            StorageItem(kind, fileId(file.uri), file.name, size, folderOf(file.uri), used = file.at, path = file.uri, source = file)
        }
        book.removeSaved(gone)
        return items
    }

    /** 能看懂的文件夹名；看不懂的不写。 */
    private fun folderOf(address: String): String {
        val uri = Uri.parse(address)
        val path = if (uri.scheme == "file") uri.path.orEmpty() else uri.lastPathSegment.orEmpty().substringAfter(':', "")
        return path.substringBeforeLast('/', "").removePrefix("/storage/emulated/0/")
    }

    private fun unfinished(id: String, title: String, files: List<File>, busy: Boolean, source: Any): StorageItem? {
        val size = files.sumOf { it.length() }
        if (size == 0L) return null
        return StorageItem(
            kind, id, title, size, if (busy) "" else tr("没下完"),
            used = files.maxOf { it.lastModified() }, inUse = busy, source = source
        )
    }

    override suspend fun list(): List<StorageItem> = songs() + saved() +
        cloud().tasks.value.filter { !it.upload && it.phase != TransferPhase.DONE }.mapNotNull {
            unfinished("cloud:${it.id}", it.name, listOf(cloud().partial(it.id)), it.active, it)
        } +
        videos().tasks.value.filter { it.phase != VideoDownloadPhase.DONE }.mapNotNull {
            unfinished("video:${it.id}", it.request.title, files(videos().folder(it.id)), it.phase != VideoDownloadPhase.FAILED, it)
        }

    override suspend fun remove(items: List<StorageItem>) = each(items) { item ->
        when (val source = item.source) {
            is DownloadedSong -> if (!sameSong(current(), source.song)) {
                if (!DeviceFiles.delete(context, source.audioUri)) throw IOException("Not deleted: ${source.audioUri}")
                source.lrcPath?.let { DeviceFiles.delete(context, it) }
                DownloadIndex.remove(source.song)
            }
            is SavedFile -> {
                if (!DeviceFiles.delete(context, source.uri)) throw IOException("Not deleted: ${source.uri}")
                book.removeSaved(setOf(source.uri))
                cloud().tasks.value.filter { !it.upload && it.uri == source.uri }.forEach(cloud()::remove)
            }
            is CloudTransfer -> {
                cloud().remove(source)
                cloud().partial(source.id).delete()
            }
            is VideoDownloadTask -> {
                videos().remove(source)
                videos().folder(source.id).deleteRecursively()
            }
        }
    }
}

/** 软件自己攒下的：封面、安装包、日志、网页缓存和半截文件。 */
class OtherShelf(
    private val context: Context,
    private val videos: () -> VideoDownloader,
    private val cloud: () -> CloudTransfers
) : StorageShelf {
    override val kind = StorageKind.OTHER

    private fun updating() = UpdateInstaller.state.value.let { it !is InstallState.Idle && it !is InstallState.Failed }

    private fun item(id: String, title: String, detail: String, files: List<File>, inUse: Boolean = false): StorageItem? {
        val size = files.sumOf { it.length() }
        if (size == 0L) return null
        return StorageItem(kind, id, title, size, detail, used = files.maxOf { it.lastModified() }, inUse = inUse, source = files)
    }

    @OptIn(ExperimentalCoilApi::class)
    override suspend fun list(): List<StorageItem> = listOfNotNull(
        item("covers", tr("封面和图片"), tr("再看到时会重新下载"), files(covers()?.directory?.toFile())),
        item("updates", tr("更新安装包"), tr("装好以后就没用了"), files(updates), updating()),
        item("logs", tr("运行日志"), tr("反馈问题时用得到"), AppLog.files() + CrashLog.all()),
        item("web", tr("网页缓存"), tr("删了会自动重新生成"), webCaches.flatMap(::files)),
        item("leftovers", tr("没存完的临时文件"), "", leftovers())
    )

    private fun covers() = context.imageLoader.diskCache

    private val updates get() = File(context.cacheDir, "updates")
    private val webCaches get() = listOf("WebView", "org.chromium.android_webview").map { File(context.cacheDir, it) }

    /** 没有主的半截文件。刚写过的可能还在用，过一个小时再算。 */
    @OptIn(ExperimentalCoilApi::class)
    private fun leftovers(): List<File> {
        val known = listOfNotNull(updates, File(context.cacheDir, "music"), covers()?.directory?.toFile()) + webCaches +
            videos().tasks.value.map { videos().folder(it.id) }
        val transfers = cloud().tasks.value.mapTo(HashSet()) { cloud().partial(it.id).name }
        val old = System.currentTimeMillis() - 3600_000
        return (context.cacheDir.walkTopDown().onEnter { it !in known }.filter { it.isFile && !it.name.endsWith(".image") } +
            File(context.filesDir, "cloud-transfers").listFiles { file -> file.name.endsWith(".part") && file.name !in transfers }.orEmpty())
            .filter { it.lastModified() < old }.toList()
    }

    @OptIn(ExperimentalCoilApi::class)
    override suspend fun remove(items: List<StorageItem>) = items.forEach { item ->
        when {
            item.id == "covers" -> covers()?.clear()
            item.id == "updates" && updating() -> Unit
            else -> (item.source as List<*>).forEach { (it as File).delete() }
        }
    }
}

/** 存在本机的登录。删掉就是退出登录。 */
class AccountShelf(private val accounts: () -> StorageAccounts?) : StorageShelf {
    override val kind = StorageKind.ACCOUNT

    override suspend fun list(): List<StorageItem> {
        CookieStore.awaitReady()
        return listOf(
            Triple("site", tr("NekoPlayer 账号"), CookieStore.appTokenValue() + CookieStore.appUserValue()),
            Triple("netease", tr("网易云音乐"), CookieStore.userCookieValue()),
            Triple("kugou0", tr("酷狗音乐"), kugou(0)),
            Triple("kugou1", tr("酷狗概念版"), kugou(1)),
            Triple("bili", tr("哔哩哔哩"), if (BiliSession.isLogin()) BiliSession.cookieHeader() else "")
        ).filter { it.third.isNotEmpty() }.map { (id, title, content) ->
            StorageItem(kind, id, title, content.toByteArray().size.toLong(), accounts()?.name(id).orEmpty())
        }
    }

    private fun kugou(platform: Int) = if (CookieStore.kgTokenValue(platform).isEmpty()) "" else CookieStore.kgCookieValue(platform)

    override suspend fun remove(items: List<StorageItem>) = items.forEach { accounts()?.signOut(it.id) }
}

/** 软件本体和它的数据：只看，不能在这里删。 */
class AppShelf(private val context: Context) : StorageShelf {
    override val kind = StorageKind.APP

    private fun program(): Long {
        val info = context.applicationInfo
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            runCatching {
                context.getSystemService(StorageStatsManager::class.java)
                    .queryStatsForPackage(StorageManager.UUID_DEFAULT, context.packageName, Process.myUserHandle()).appBytes
            }.getOrNull()?.takeIf { it > 0 }?.let { return it }
        }
        val parts = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) info.splitSourceDirs.orEmpty() else emptyArray()
        return (listOfNotNull(info.sourceDir) + parts).sumOf { File(it).length() }
    }

    /** 缓存、日志和没传完的文件已经算在别的类里。 */
    private fun data(): Long {
        val root = File(context.applicationInfo.dataDir)
        val counted = setOf(
            context.cacheDir, File(root, "code_cache"), File(root, "lib"),
            File(context.filesDir, "logs"), File(context.filesDir, "crash"), File(context.filesDir, "cloud-transfers")
        )
        return root.walkTopDown().onEnter { it !in counted }.filter { it.isFile }.sumOf { it.length() }
    }

    override suspend fun list() = listOf(
        StorageItem(kind, "program", tr("软件本体"), program(), tr("卸载软件才会删掉")),
        StorageItem(kind, "data", tr("收藏、歌单和设置"), data(), tr("都是你存的内容，这里不删"))
    )

    override suspend fun remove(items: List<StorageItem>) = Unit
}
