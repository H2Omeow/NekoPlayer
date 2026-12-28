package top.nekoh2o.player.data.wallpaper

import java.io.File
import java.io.IOException
import java.io.RandomAccessFile
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import top.nekoh2o.player.data.cloud.CategoryChoice
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.cloud.CloudWallpaper
import top.nekoh2o.player.data.cloud.SharedCloudFile
import top.nekoh2o.player.data.net.CookieStore
import top.nekoh2o.player.data.repo.PlainException
import top.nekoh2o.player.i18n.NekoI18n.tr

const val MAX_WALLPAPER_IMAGE = 16L * 1024 * 1024
const val MAX_WALLPAPER_VIDEO = 200L * 1024 * 1024

/** 存到云端时附带的小图最多这么大。 */
const val MAX_WALLPAPER_THUMB = 64 * 1024

/** 壁纸要用到的服务器接口，测试里换成假的。 */
interface WallpaperRemote {
    val signedIn: Boolean
    suspend fun catalog(): WallpaperCatalog

    /** 把壁纸下到 [target]，每收到一些就用 [onBytes] 报一次（已经下了多少、一共多少，不知道是 0）。 */
    suspend fun download(wallpaper: Wallpaper, target: File, onBytes: (Long, Long) -> Unit)
    suspend fun thumb(path: String, target: File)

    suspend fun mine(): List<CloudWallpaper>
    suspend fun add(info: CloudWallpaper, thumb: ByteArray?): CloudWallpaper
    suspend fun remove(id: String)
    suspend fun save(token: String): CloudWallpaper
    suspend fun shared(token: String): SharedCloudFile
    suspend fun share(id: String, label: CategoryChoice?): CloudApi.WallpaperShare
    suspend fun labels(): CloudApi.WallpaperLabels
    suspend fun unshare(id: String)
}

internal object LiveWallpaperRemote : WallpaperRemote {
    override val signedIn: Boolean get() = CookieStore.appTokenValue().isNotBlank()
    override suspend fun catalog() = WallpaperCatalog.parse(CloudApi.siteWallpapers())
    override suspend fun thumb(path: String, target: File) = site(path, target, 1024 * 1024) { _, _ -> }
    override suspend fun mine() = CloudApi.wallpapers()
    override suspend fun add(info: CloudWallpaper, thumb: ByteArray?) = CloudApi.addWallpaper(info, thumb)
    override suspend fun remove(id: String) = CloudApi.removeWallpaper(id)
    override suspend fun save(token: String) = CloudApi.saveWallpaper(token)
    override suspend fun shared(token: String) = CloudApi.shared(token)
    override suspend fun share(id: String, label: CategoryChoice?) = CloudApi.shareWallpaper(id, label)
    override suspend fun labels() = CloudApi.wallpaperLabels()
    override suspend fun unshare(id: String) = CloudApi.unshareWallpaper(id)

    /** 本站的图直接下；云端的一段一段要许可再下，用自己的下载额度。 */
    override suspend fun download(wallpaper: Wallpaper, target: File, onBytes: (Long, Long) -> Unit) =
        if (wallpaper.inCloud) cloud(wallpaper, target, onBytes) else site(wallpaper.url, target, MAX_WALLPAPER_IMAGE, onBytes)

    private suspend fun site(path: String, target: File, limit: Long, onBytes: (Long, Long) -> Unit) = withContext(Dispatchers.IO) {
        val context = coroutineContext
        target.outputStream().use { out ->
            var received = 0L
            CloudApi.siteImage(path, limit) { bytes, count, total ->
                // 用户又选了别的，这张就不下了
                context.ensureActive()
                out.write(bytes, 0, count)
                received += count
                onBytes(received, total)
            }
        }
    }

    private suspend fun cloud(wallpaper: Wallpaper, target: File, onBytes: (Long, Long) -> Unit) = withContext(Dispatchers.IO) {
        val context = coroutineContext
        val limit = if (wallpaper.video) MAX_WALLPAPER_VIDEO else MAX_WALLPAPER_IMAGE
        RandomAccessFile(target, "rw").use { out ->
            if (wallpaper.size in 1..out.length()) out.setLength(0)
            // 上次没下完的接着下
            var offset = out.length()
            while (true) {
                val chunk = CloudApi.wallpaperChunk(wallpaper.cloudId, offset)
                if (chunk.size > limit) throw PlainException(tr("文件太大了，当不了壁纸。"))
                out.seek(offset)
                var position = offset
                CloudApi.fetch(chunk) { bytes, count ->
                    context.ensureActive()
                    out.write(bytes, 0, count)
                    position += count
                    onBytes(position, chunk.size)
                }
                if (position != chunk.end + 1) throw IOException("short read")
                offset = position
                if (offset >= chunk.size) break
            }
        }
    }
}
