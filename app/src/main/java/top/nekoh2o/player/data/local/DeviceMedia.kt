package top.nekoh2o.player.data.local

import android.Manifest
import android.content.ContentUris
import android.content.Context
import android.content.pm.PackageManager
import android.media.AudioFormat
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.ParcelFileDescriptor
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.ContextCompat
import java.io.File
import java.io.FileInputStream
import java.io.IOException
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import top.nekoh2o.player.diagnostics.AppLog

/** 找到的一个文件，还没读内容。 */
class FoundMedia(
    val uri: String,
    val name: String,
    /** 大小和修改时间。它没变，再扫描时就不重新读。 */
    val stamp: String,
    /** 从哪个扫描位置找到的；单独拿到的文件是空的。 */
    val root: String = "",
    /** 给用户看的位置。 */
    val place: String = "",
    /** 放在旁边的同名歌词。 */
    val lyric: String = ""
)

/** 找文件和读文件；测试里换成假的。 */
interface MediaFinder {
    /** 找出 [folder] 里的音乐和视频；没有权限或打不开是 null。 */
    suspend fun list(folder: LocalFolder, onFound: (Int) -> Unit): List<FoundMedia>?

    /** 单独看一个文件；没有了是 null。 */
    suspend fun find(uri: String): FoundMedia?

    /** 读出标识和内容；打不开是 null。 */
    suspend fun read(file: FoundMedia): LocalFile?
}

/** 从系统的媒体库和用户选的文件夹里找。 */
class DeviceMedia(private val context: Context) : MediaFinder {
    private val resolver get() = context.contentResolver

    override suspend fun list(folder: LocalFolder, onFound: (Int) -> Unit): List<FoundMedia>? =
        withContext(Dispatchers.IO) { if (folder.isDisk) listDisk(onFound) else listFolder(folder, onFound) }

    // ---- 全盘 ----

    private suspend fun listDisk(onFound: (Int) -> Unit): List<FoundMedia>? {
        val access = MediaAccess.of(context)
        if (!access.any) return null
        val out = ArrayList<FoundMedia>()
        if (access.audio) query(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, video = false, out, onFound)
        if (access.video || access.someVideos) query(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, video = true, out, onFound)
        return out
    }

    private suspend fun query(collection: Uri, video: Boolean, out: MutableList<FoundMedia>, onFound: (Int) -> Unit) {
        val withPath = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
        @Suppress("DEPRECATION")
        val place = if (withPath) MediaStore.MediaColumns.RELATIVE_PATH else MediaStore.MediaColumns.DATA
        val columns = listOf(
            MediaStore.MediaColumns._ID, MediaStore.MediaColumns.DISPLAY_NAME, MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED, place, "duration"
        ) + if (video) emptyList() else listOf(
            MediaStore.Audio.AudioColumns.IS_RINGTONE, MediaStore.Audio.AudioColumns.IS_NOTIFICATION, MediaStore.Audio.AudioColumns.IS_ALARM
        )
        resolver.query(collection, columns.toTypedArray(), null, null, null)?.use { cursor ->
            while (cursor.moveToNext()) {
                coroutineContext.ensureActive()
                val name = cursor.getString(1) ?: continue
                if (!isMediaName(name)) continue
                // 比半分钟还短的多半是提示音和语音消息，不收；自己选的文件夹不受影响
                if (!video && (cursor.getLong(5) in 1 until SHORTEST || (6..8).any { cursor.getInt(it) != 0 })) continue
                out += FoundMedia(
                    uri = ContentUris.withAppendedId(collection, cursor.getLong(0)).toString(),
                    name = name,
                    stamp = "${cursor.getLong(2)}:${cursor.getLong(3)}",
                    root = LocalFolder.DISK,
                    place = cursor.getString(4).orEmpty().let { if (withPath) it + name else it }
                )
                if (out.size % 50 == 0) onFound(out.size)
            }
        }
        onFound(out.size)
    }

    // ---- 自己选的文件夹 ----

    private suspend fun listFolder(folder: LocalFolder, onFound: (Int) -> Unit): List<FoundMedia>? {
        val tree = Uri.parse(folder.uri)
        val out = ArrayList<FoundMedia>()
        // 先看完一层再进下一层；第一层都打不开就是没有权限了
        val waiting = ArrayDeque(listOf(DocumentsContract.getTreeDocumentId(tree) to folder.name))
        var opened = false
        while (waiting.isNotEmpty()) {
            coroutineContext.ensureActive()
            val (id, place) = waiting.removeFirst()
            val children = try {
                children(tree, id)
            } catch (e: Exception) {
                if (!opened) return null
                AppLog.warn("local", "文件夹打不开：${e.javaClass.simpleName}")
                continue
            }
            opened = true
            val lyrics = children.filter { extensionOf(it.name) == "lrc" }.associateBy { it.name.substringBeforeLast('.') }
            for (child in children) {
                if (child.name.startsWith(".")) continue
                if (child.folder) waiting += child.id to "$place/${child.name}"
                else if (isMediaName(child.name)) out += FoundMedia(
                    uri = DocumentsContract.buildDocumentUriUsingTree(tree, child.id).toString(),
                    name = child.name,
                    stamp = child.stamp,
                    root = folder.uri,
                    place = "$place/${child.name}",
                    lyric = lyrics[child.name.substringBeforeLast('.')]
                        ?.let { DocumentsContract.buildDocumentUriUsingTree(tree, it.id).toString() }.orEmpty()
                )
            }
            onFound(out.size)
        }
        return out
    }

    private class Child(val id: String, val name: String, val folder: Boolean, val stamp: String)

    private fun children(tree: Uri, id: String): List<Child> {
        val columns = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID, DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE, DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED
        )
        val cursor = resolver.query(DocumentsContract.buildChildDocumentsUriUsingTree(tree, id), columns, null, null, null)
            ?: throw IOException("no answer from the documents provider")
        return cursor.use {
            buildList {
                while (it.moveToNext()) add(
                    Child(
                        it.getString(0) ?: continue, it.getString(1) ?: continue,
                        it.getString(2) == DocumentsContract.Document.MIME_TYPE_DIR, "${it.getLong(3)}:${it.getLong(4)}"
                    )
                )
            }
        }
    }

    // ---- 单个文件 ----

    override suspend fun find(uri: String): FoundMedia? = withContext(Dispatchers.IO) {
        try {
            val parsed = Uri.parse(uri)
            if (parsed.scheme == "file") {
                val file = File(parsed.path.orEmpty())
                return@withContext FoundMedia(uri, file.name, "${file.length()}:${file.lastModified()}", place = file.path)
                    .takeIf { file.isFile }
            }
            val name = resolver.query(parsed, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            } ?: return@withContext null
            open(uri).use { FoundMedia(uri, name, "${it.statSize}", place = name) }
        } catch (_: Exception) {
            null
        }
    }

    override suspend fun read(file: FoundMedia): LocalFile? = withContext(Dispatchers.IO) {
        try {
            open(file.uri).use { descriptor ->
                val (hash, size) = FileInputStream(descriptor.fileDescriptor).channel.let { mediaFingerprint(it) to it.size() }
                val tags = tags(descriptor)
                val (title, artist) = tags.names(file.name)
                LocalFile(
                    uri = file.uri, stamp = file.stamp, root = file.root, place = file.place, lyric = file.lyric,
                    hash = hash, title = title, artist = artist, media = tags.describe(file.name, size)
                )
            }
        } catch (e: IOException) {
            unreadable(e)
        } catch (e: SecurityException) {
            unreadable(e)
        } catch (e: UnsupportedOperationException) {
            unreadable(e)
        }
    }

    private fun unreadable(e: Exception): LocalFile? {
        AppLog.warn("local", "文件读不出来：${e.javaClass.simpleName}")
        return null
    }

    private fun open(uri: String): ParcelFileDescriptor =
        resolver.openFileDescriptor(original(context, uri), "r") ?: throw IOException("the file cannot be opened")

    /** 读不出来的（格式不认识、文件坏了）只按文件名来。 */
    private fun tags(file: ParcelFileDescriptor): MediaTags {
        var tags = MediaTags()
        val retriever = MediaMetadataRetriever()
        runCatching {
            retriever.setDataSource(file.fileDescriptor)
            fun text(key: Int) = retriever.extractMetadata(key)?.trim().orEmpty()
            fun number(key: Int) = text(key).toLongOrNull() ?: 0
            tags = MediaTags(
                title = text(MediaMetadataRetriever.METADATA_KEY_TITLE),
                artist = text(MediaMetadataRetriever.METADATA_KEY_ARTIST).ifEmpty { text(MediaMetadataRetriever.METADATA_KEY_ALBUMARTIST) },
                album = text(MediaMetadataRetriever.METADATA_KEY_ALBUM),
                duration = number(MediaMetadataRetriever.METADATA_KEY_DURATION),
                bitrate = number(MediaMetadataRetriever.METADATA_KEY_BITRATE),
                hasVideo = text(MediaMetadataRetriever.METADATA_KEY_HAS_VIDEO) == "yes",
                hasAudio = text(MediaMetadataRetriever.METADATA_KEY_HAS_AUDIO) == "yes",
                width = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH).toInt(),
                height = number(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT).toInt()
            )
        }
        runCatching { retriever.release() }
        val extractor = MediaExtractor()
        runCatching {
            extractor.setDataSource(file.fileDescriptor)
            val track = (0 until extractor.trackCount).map(extractor::getTrackFormat)
                .firstOrNull { it.getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
            fun number(key: String) = track?.takeIf { it.containsKey(key) }?.let { runCatching { it.getInteger(key) }.getOrNull() } ?: 0
            tags = tags.copy(
                codec = track?.getString(MediaFormat.KEY_MIME).orEmpty(),
                audioBitrate = number(MediaFormat.KEY_BIT_RATE).toLong(),
                sampleRate = number(MediaFormat.KEY_SAMPLE_RATE),
                bitDepth = number("bits-per-sample").takeIf { it > 0 } ?: when (number(MediaFormat.KEY_PCM_ENCODING)) {
                    AudioFormat.ENCODING_PCM_16BIT -> 16
                    AudioFormat.ENCODING_PCM_24BIT_PACKED -> 24
                    AudioFormat.ENCODING_PCM_32BIT, AudioFormat.ENCODING_PCM_FLOAT -> 32
                    else -> 0
                }
            )
        }
        runCatching { extractor.release() }
        return tags
    }

    companion object {
        private const val SHORTEST = 30_000L

        /** 媒体库里的文件要不改动地读出来：系统默认会抹掉视频里的拍摄地点。 */
        fun original(context: Context, uri: String): Uri {
            val parsed = Uri.parse(uri)
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && parsed.authority == MediaStore.AUTHORITY &&
                ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_MEDIA_LOCATION) == PackageManager.PERMISSION_GRANTED
            ) MediaStore.setRequireOriginal(parsed) else parsed
        }
    }
}

/** 从文件里读出来的，还没整理。 */
internal data class MediaTags(
    val title: String = "",
    val artist: String = "",
    val album: String = "",
    val duration: Long = 0,
    /** 整个文件的码率。 */
    val bitrate: Long = 0,
    val hasVideo: Boolean = false,
    val hasAudio: Boolean = false,
    val width: Int = 0,
    val height: Int = 0,
    val codec: String = "",
    val audioBitrate: Long = 0,
    val sampleRate: Int = 0,
    val bitDepth: Int = 0
) {
    /** 标题和歌手；没有标签的按文件名来。 */
    fun names(file: String): Pair<String, String> {
        val (title, artist) = guessFromName(file)
        return this.title.ifEmpty { title } to this.artist.ifEmpty { artist }
    }

    fun describe(name: String, size: Long): LocalMedia {
        // 只有声音的 mp4 当音乐
        val video = extensionOf(name) in videoExtensions && (hasVideo || !hasAudio)
        val lossless = codec in LOSSLESS
        return LocalMedia(
            name = name,
            size = size,
            kind = if (video) LocalMedia.VIDEO else LocalMedia.AUDIO,
            album = album,
            duration = duration,
            format = if (video) extensionOf(name).uppercase() else FORMATS[codec] ?: extensionOf(name).uppercase(),
            // 视频要整个文件的码率；音乐优先用音频自己的，不把封面图片算进去
            bitrate = if (video || audioBitrate <= 0) bitrate else audioBitrate,
            sampleRate = sampleRate,
            bitDepth = if (lossless) bitDepth else 0,
            width = if (video) width else 0,
            height = if (video) height else 0
        )
    }

    private companion object {
        val LOSSLESS = setOf("audio/flac", "audio/alac", "audio/raw")
        val FORMATS = mapOf(
            "audio/mpeg" to "MP3", "audio/mp4a-latm" to "AAC", "audio/alac" to "ALAC", "audio/flac" to "FLAC",
            "audio/vorbis" to "OGG", "audio/opus" to "OPUS", "audio/raw" to "WAV", "audio/x-ms-wma" to "WMA"
        )
    }
}
