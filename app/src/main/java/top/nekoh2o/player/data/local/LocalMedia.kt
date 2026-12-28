package top.nekoh2o.player.data.local

import java.io.IOException
import java.nio.ByteBuffer
import java.nio.channels.FileChannel
import java.security.MessageDigest
import java.util.Locale
import kotlin.math.roundToInt
import kotlinx.serialization.EncodeDefault
import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonObject
import top.nekoh2o.player.data.cloud.formatBytes
import top.nekoh2o.player.data.model.Song

/** 能当音乐放的和能当视频放的扩展名，和桌面端一样。 */
internal val musicExtensions = setOf("mp3", "flac", "wav", "m4a", "aac", "ogg", "opus", "ape", "wma", "alac")
internal val videoExtensions = setOf(
    "mp4", "mkv", "webm", "mov", "m4v", "avi", "flv", "wmv", "ts", "m2ts", "mpg", "mpeg", "3gp", "rmvb"
)

internal fun extensionOf(name: String): String = name.substringAfterLast('.', "").lowercase(Locale.ROOT)

internal fun isMediaName(name: String): Boolean =
    !name.startsWith(".") && extensionOf(name).let { it in musicExtensions || it in videoExtensions }

/** 没有标签时按「歌手 - 标题」来猜，返回标题和歌手。 */
internal fun guessFromName(name: String): Pair<String, String> {
    val dot = name.lastIndexOf('.')
    val stem = if (dot <= 0) name else name.substring(0, dot)
    val split = stem.indexOf(" - ")
    return if (split <= 0) stem to "" else stem.substring(split + 3).trim() to stem.substring(0, split).trim()
}

/**
 * 一个本地文件的内容信息。它跟着歌单同步，别的设备靠 [Song.hash] 认出同一个文件；
 * 文件在哪个文件夹不会写进来。没读出来的留空，写成 JSON 时省掉。
 */
@OptIn(ExperimentalSerializationApi::class)
@Serializable
data class LocalMedia(
    /** 文件名，带扩展名。 */
    @EncodeDefault val name: String = "",
    @EncodeDefault val size: Long = 0,
    @EncodeDefault val kind: String = AUDIO,
    val album: String = "",
    /** 毫秒。 */
    val duration: Long = 0,
    /** 编码或容器，例如 FLAC。 */
    val format: String = "",
    /** 比特每秒。 */
    val bitrate: Long = 0,
    val sampleRate: Int = 0,
    /** 有损格式没有位深，为 0。 */
    val bitDepth: Int = 0,
    val width: Int = 0,
    val height: Int = 0,
    /** 传到自己的云存储以后的文件编号。 */
    val cloudId: String = "",
    /** 更新的版本写在云端、这一版还不认识的内容，上传时原样带回去。 */
    val extra: JsonObject? = null
) {
    val isVideo: Boolean get() = kind == VIDEO

    /** 音质：采样率、位深、码率；视频先写分辨率。没读出来的不写。 */
    val quality: String
        get() = listOfNotNull(
            "$width×$height".takeIf { isVideo && height > 0 },
            "${short(sampleRate / 1000.0)} kHz".takeIf { sampleRate > 0 },
            "$bitDepth bit".takeIf { bitDepth > 0 },
            "${(bitrate / 1000.0).roundToInt()} kbps".takeIf { bitrate > 0 }
        ).joinToString(" · ")

    val clock: String get() = if (duration > 0) mediaClock(duration) else ""
    val sizeText: String get() = if (size > 0) formatBytes(size) else ""

    /** 一行写完：格式、音质、时长、大小。 */
    val summary: String get() = listOf(format, quality, clock, sizeText).filter { it.isNotEmpty() }.joinToString(" · ")

    companion object {
        /** 同步用的来源名。 */
        const val SOURCE = "local"
        const val AUDIO = "audio"
        const val VIDEO = "video"

        private val fingerprint = Regex("^[a-f0-9]{32}$")
        fun isFingerprint(text: String): Boolean = fingerprint.matches(text)

        private fun short(value: Double) = String.format(Locale.ROOT, "%.1f", value).removeSuffix(".0")
    }
}

val Song.isLocal: Boolean get() = source == LocalMedia.SOURCE

/** 本地歌曲在列表里的编号；真正认文件的是 [hash]，编号只要稳定、不重复。 */
internal fun localSongId(hash: String): Long = hash.take(15).toLong(16)

fun localSong(hash: String, title: String, artist: String, media: LocalMedia): Song =
    Song(id = localSongId(hash), nm = title, ar = artist, source = LocalMedia.SOURCE, hash = hash, local = media)

/** 几分几秒，超过一小时才写小时。 */
internal fun mediaClock(ms: Long): String {
    val total = ms / 1000
    val rest = String.format(Locale.ROOT, "%02d:%02d", total / 60 % 60, total % 60)
    return if (total >= 3600) "${total / 3600}:$rest" else rest
}

private const val SAMPLE = 64 * 1024

/**
 * 认文件用的标识：大小加上开头、正中、结尾各 64 KB 的 SHA-256，取前 32 位十六进制。
 * 几个 GB 的视频也只读这三段；两端算法必须一样，改了就认不出以前同步的歌。
 *
 * 大小相同、三段也相同，只有别处不同的两个文件会被当成同一个。正常的歌和视频不会这样，
 * 只有特意改过中间一小段的副本才会。
 */
internal fun mediaFingerprint(file: FileChannel): String = mediaFingerprint(file.size(), file::read)

/** [read] 从指定位置接着读，返回读到多少字节，到结尾了返回负数。 */
internal fun mediaFingerprint(size: Long, read: (ByteBuffer, Long) -> Int): String {
    val digest = MessageDigest.getInstance("SHA-256")
    digest.update(ByteBuffer.allocate(8).putLong(size).array())
    fun sample(start: Long, count: Int) {
        val buffer = ByteBuffer.allocate(count)
        while (buffer.hasRemaining()) if (read(buffer, start + buffer.position()) < 0) throw IOException("file is shorter than expected")
        digest.update(buffer.array())
    }
    if (size <= SAMPLE * 3) sample(0, size.toInt())
    else for (start in longArrayOf(0, size / 2 - SAMPLE / 2, size - SAMPLE)) sample(start, SAMPLE)
    return digest.digest().joinToString("") { "%02x".format(it) }.take(32)
}
