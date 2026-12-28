package top.nekoh2o.player.data.repo

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import java.io.File
import java.io.FileNotFoundException
import top.nekoh2o.player.data.cloud.CloudTransfers
import top.nekoh2o.player.diagnostics.AppLog

/** 已经存到手机里的文件。地址可能是普通路径、file:// 或 content://。 */
internal object DeviceFiles {
    private fun plain(path: String, uri: Uri) = File(if (uri.scheme == "file") uri.path.orEmpty() else path)

    /** 多大；不在了是 null。存储卡没插上或者没有权限看时抛出。 */
    fun size(context: Context, path: String): Long? {
        val uri = Uri.parse(path)
        if (uri.scheme != "content") {
            val file = plain(path, uri)
            if (file.isFile) return file.length()
            if (file.parentFile?.isDirectory == true) return null
            throw FileNotFoundException(path)
        }
        val cursor = try {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.SIZE), null, null, null)
        } catch (_: FileNotFoundException) {
            null
        }
        return cursor?.use { if (it.moveToFirst()) (if (it.isNull(0)) 0 else it.getLong(0)) else null }
    }

    /** 交给能打开它的应用；没有这样的应用、文件没了都返回 false。 */
    fun open(context: Context, path: String, name: String): Boolean = try {
        context.startActivity(
            Intent(Intent.ACTION_VIEW).setDataAndType(Uri.parse(path), CloudTransfers.mimeOf(name))
                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: RuntimeException) {
        // 旧系统的 file:// 地址不能交给别的应用；文件被删时也会走到这里
        false
    }

    /** 返回文件是不是真的没了。 */
    fun delete(context: Context, path: String): Boolean = try {
        val uri = Uri.parse(path)
        when {
            uri.scheme != "content" -> plain(path, uri).run { delete() || !exists() }
            // 用户自己选的下载文件夹：那边不支持普通的 delete
            DocumentsContract.isDocumentUri(context, uri) -> DocumentsContract.deleteDocument(context.contentResolver, uri)
            else -> { context.contentResolver.delete(uri, null, null); true }
        }
    } catch (_: FileNotFoundException) {
        true
    } catch (error: Exception) {
        AppLog.warn("download", "删除下载的文件失败", error)
        false
    }
}
