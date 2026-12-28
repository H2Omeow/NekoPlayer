package top.nekoh2o.player.data.local

import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CompletableDeferred

/** 第 [n] 个样本的标识。 */
internal fun sampleHash(n: Int) = "%032x".format(n + 1L).reversed()

internal fun sampleFile(
    n: Int, title: String = "歌$n", video: Boolean = false, root: String = "", stamp: String = "1:1", cloudId: String = "", artist: String = "猫"
) = LocalFile(
    uri = "content://files/$n", stamp = stamp, root = root, place = "Music/$title.${if (video) "mp4" else "flac"}",
    hash = sampleHash(n), title = title, artist = artist,
    media = LocalMedia(
        name = "$title.${if (video) "mp4" else "flac"}", size = 30_000_000L + n, kind = if (video) LocalMedia.VIDEO else LocalMedia.AUDIO,
        album = "十一月", duration = 200_000L + n * 1000, format = if (video) "MP4" else "FLAC", bitrate = 2_800_000,
        sampleRate = 96_000, bitDepth = if (video) 0 else 24, width = if (video) 1920 else 0, height = if (video) 1080 else 0, cloudId = cloudId
    )
)

/** 假的文件来源：[folders] 里放什么就扫到什么。 */
internal class FakeFinder : MediaFinder {
    val folders = ConcurrentHashMap<String, List<LocalFile>>()
    val single = ConcurrentHashMap<String, LocalFile>()
    val read = java.util.Collections.synchronizedList(mutableListOf<String>())

    /** 设了就在读文件前停下，等它完成。 */
    @Volatile var gate: CompletableDeferred<Unit>? = null
    val waiting = CompletableDeferred<Unit>()

    private fun found(file: LocalFile, root: String) = FoundMedia(file.uri, file.media.name, file.stamp, root, file.place, file.lyric)

    override suspend fun list(folder: LocalFolder, onFound: (Int) -> Unit) =
        folders[folder.uri]?.map { found(it, folder.uri) }?.also { onFound(it.size) }

    override suspend fun find(uri: String) = single[uri]?.let { found(it, "") }

    override suspend fun read(file: FoundMedia): LocalFile? {
        gate?.let { waiting.complete(Unit); it.await() }
        read += file.uri
        val known = folders[file.root]?.firstOrNull { it.uri == file.uri } ?: single[file.uri] ?: return null
        return known.copy(root = file.root)
    }
}
