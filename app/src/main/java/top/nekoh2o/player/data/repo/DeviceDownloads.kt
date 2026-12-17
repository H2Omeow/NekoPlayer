package top.nekoh2o.player.data.repo

import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.documentfile.provider.DocumentFile
import java.io.File
import java.io.IOException
import java.io.OutputStream
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 可以直接给用户看的错误。 */
internal class PlainException(message: String) : IOException(message)

/** 把文件存进用户选的下载文件夹，没选就放系统的「下载/NekoPlayer」。 */
internal object DeviceDownloads {
    class Saved(val name: String, val uri: Uri)

    /** 写到一半出错时不留下半个文件。 */
    fun save(context: Context, folder: String, name: String, mime: String, write: (OutputStream) -> Unit): Saved {
        val resolver = context.contentResolver
        if (folder.isNotBlank()) {
            val dir = DocumentFile.fromTreeUri(context, Uri.parse(folder)) ?: throw PlainException(tr("无法访问下载目录"))
            val file = dir.createFile(mime, name) ?: throw PlainException(tr("无法在自定义目录创建文件"))
            try {
                (resolver.openOutputStream(file.uri) ?: throw PlainException(tr("无法写入"))).use(write)
            } catch (e: Throwable) {
                file.delete()
                throw e
            }
            return Saved(file.name ?: name, file.uri)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) return saveToMediaStore(context, name, mime, write)
        @Suppress("DEPRECATION")
        val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS), "NekoPlayer")
        dir.mkdirs()
        val file = freeFile(dir, name)
        try {
            file.outputStream().use(write)
        } catch (e: Throwable) {
            file.delete()
            throw e
        }
        MediaScannerConnection.scanFile(context, arrayOf(file.path), null, null)
        return Saved(file.name, Uri.fromFile(file))
    }

    /** 重名时加上 (2)、(3)，不覆盖已有的文件。 */
    fun freeFile(dir: File, name: String): File {
        val stem = name.substringBeforeLast('.')
        val extension = name.substringAfterLast('.', "").let { if (it.isEmpty()) "" else ".$it" }
        return generateSequence(1) { it + 1 }
            .map { File(dir, if (it == 1) name else "$stem ($it)$extension") }.first { it.createNewFile() }
    }

    @androidx.annotation.RequiresApi(Build.VERSION_CODES.Q)
    private fun saveToMediaStore(context: Context, name: String, mime: String, write: (OutputStream) -> Unit): Saved {
        val resolver = context.contentResolver
        val uri = resolver.insert(MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, "${Environment.DIRECTORY_DOWNLOADS}/NekoPlayer")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }) ?: throw PlainException(tr("无法创建媒体文件"))
        try {
            (resolver.openOutputStream(uri) ?: throw PlainException(tr("无法写入"))).use(write)
            resolver.update(uri, ContentValues().apply { put(MediaStore.MediaColumns.IS_PENDING, 0) }, null, null)
            return Saved(name, uri)
        } catch (e: Throwable) {
            resolver.delete(uri, null, null)
            throw e
        }
    }
}
