package top.nekoh2o.player.data.wallpaper

import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.concurrent.Executors
import kotlin.random.Random
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.asCoroutineDispatcher
import kotlinx.coroutines.cancel
import top.nekoh2o.player.data.cloud.CategoryChoice
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.cloud.CloudChunk
import top.nekoh2o.player.data.cloud.CloudRemote
import top.nekoh2o.player.data.cloud.CloudTransfers
import top.nekoh2o.player.data.cloud.CloudWallpaper
import top.nekoh2o.player.data.cloud.NewCategory
import top.nekoh2o.player.data.cloud.NewCategoryQuota
import top.nekoh2o.player.data.cloud.SharedCloudFile

class MemoryStore(@Volatile var text: String? = null) : WallpaperStore {
    override fun read() = text
    override fun write(text: String) { this.text = text }
}

fun site(id: String, wide: Boolean = false, category: Int = 0) = Wallpaper(
    id = "site-$id", width = if (wide) 1600 else 900, height = if (wide) 900 else 1600, category = category,
    url = "/cloud/wallpapers/site/$id/view.jpg", thumb = "/cloud/wallpapers/site/$id/thumb.jpg"
)

class FakeWallpaperRemote : WallpaperRemote {
    override var signedIn = true
    var catalog = WallpaperCatalog()
    val downloads = mutableListOf<String>()
    var offline = false
    val broken = mutableSetOf<String>()

    /** 下载时先停在这里，等测试放行。 */
    var gate: kotlinx.coroutines.CompletableDeferred<Unit>? = null
    val cloud = linkedMapOf<String, CloudWallpaper>()
    var shared = SharedCloudFile("token", "a.jpg", 10, CloudWallpaper(width = 900, height = 1600))

    /** 正在分享的云端编号。 */
    val shares = linkedSetOf<String>()

    val labels = listOf(1 to "甘城猫猫", 2 to "明日方舟")
    var chosen = CategoryChoice("0")

    override suspend fun catalog(): WallpaperCatalog = if (offline) throw IOException("offline") else catalog
    override suspend fun download(wallpaper: Wallpaper, target: File, onBytes: (Long, Long) -> Unit) {
        downloads += wallpaper.id
        gate?.await()
        if (offline) throw IOException("offline")
        if (wallpaper.id in broken) throw CloudApi.CloudException(404, "壁纸服务返回的内容无效。")
        target.writeBytes(ByteArray(100) { 7 })
        onBytes(100, 100)
    }
    override suspend fun thumb(path: String, target: File) = target.writeText(path)
    override suspend fun mine() = cloud.values.map { it.copy(shared = it.id in shares) }
    override suspend fun add(info: CloudWallpaper, thumb: ByteArray?) = info.copy(id = "w_1").also { cloud[it.id] = it }
    override suspend fun remove(id: String) { cloud.remove(id) }
    override suspend fun save(token: String) = CloudWallpaper("w_shared", "", "朋友.jpg", 10, false, 900, 1600).also { cloud[it.id] = it }
    override suspend fun shared(token: String) = shared
    override suspend fun share(id: String, label: CategoryChoice?): CloudApi.WallpaperShare {
        shares += id
        label?.let { chosen = it }
        val known = labels.firstOrNull { it.first.toString() == chosen.id }
        return CloudApi.WallpaperShare("https://player.nekoh2o.top/c/$id", known?.second.orEmpty(), known?.first ?: 0, chosen.newName.takeIf { it.isNotEmpty() }?.let { NewCategory(it) })
    }
    override suspend fun labels() = if (offline) throw IOException("offline") else CloudApi.WallpaperLabels(labels, NewCategoryQuota(5))
    override suspend fun unshare(id: String) { shares -= id }
}

object FakeProbe : WallpaperProbe {
    override suspend fun facts(file: File, kind: WallpaperKind) =
        WallpaperFacts(900, 1600, if (kind == WallpaperKind.VIDEO) 5000 else 0, if (kind == WallpaperKind.VIDEO) byteArrayOf(1) else null, byteArrayOf(2))
    override suspend fun toJpeg(file: File) = file.writeBytes(byteArrayOf(0xFF.toByte(), 0xD8.toByte(), 1))
}

private object FakeUpload : CloudRemote {
    override suspend fun chunk(fileId: String?, shareToken: String?, publicId: String?, offset: Long): CloudChunk = error("unused")
    override fun fetch(chunk: CloudChunk, onBytes: (ByteArray, Int) -> Unit) = error("unused")
    override suspend fun uploadUrl(name: String, size: Long, category: String) = "u" to "put"
    override suspend fun complete(fileId: String) = "f_1"
    override suspend fun createMultipart(name: String, size: Long, category: String) = error("unused")
    override suspend fun partUrl(fileId: String, index: Int) = error("unused")
    override fun putBytes(url: String, bytes: ByteArray) = "etag"
    override suspend fun completeMultipart(fileId: String, etags: List<String>) = error("unused")
    override suspend fun abortMultipart(fileId: String) = Unit
}

/** 一整套壁纸库，文件放在临时目录。[restart] 相当于重新打开软件。 */
class WallpaperRig(private val maxBytes: Long = 300L shl 20) {
    val folder: File = Files.createTempDirectory("wallpaper").toFile()
    val remote = FakeWallpaperRemote()
    val cacheStore = MemoryStore()
    val libraryStore = MemoryStore()
    var time = 1_800_000_000_000L
    private val thread = Executors.newSingleThreadExecutor()
    private var scope = CoroutineScope(SupervisorJob() + thread.asCoroutineDispatcher())
    val turns = mutableListOf<Boolean>()
    var library = create()

    fun cache() = WallpaperCache(cacheStore, File(folder, "cache"), File(folder, "data"), maxBytes) { time++ }

    private fun create(): WallpaperLibrary {
        val transfers = CloudTransfers(
            FakeUpload, File(folder, "transfers"), open = { ByteArrayInputStream(ByteArray(3)) }, keep = { _, _ -> "" }, scope = scope
        )
        return WallpaperLibrary(cache(), libraryStore, remote, FakeProbe, { transfers }, scope, Random(1)) { time }
            .also { it.onTurn = turns::add }
    }

    fun restart(): WallpaperLibrary {
        scope.cancel()
        scope = CoroutineScope(SupervisorJob() + thread.asCoroutineDispatcher())
        return create().also { library = it }
    }

    fun waitFor(what: String, check: () -> Boolean) {
        val end = System.currentTimeMillis() + 10_000
        while (!check()) {
            if (System.currentTimeMillis() > end) throw AssertionError("timed out: $what ${library.state.value}")
            Thread.sleep(5)
        }
    }

    fun close() {
        scope.cancel()
        thread.shutdown()
        folder.deleteRecursively()
    }
}
