package top.nekoh2o.player.ui.viewmodel

import top.nekoh2o.player.i18n.NekoI18n.tr

import android.app.Application
import android.net.Uri
import android.provider.DocumentsContract
import androidx.lifecycle.AndroidViewModel
import kotlinx.coroutines.flow.StateFlow
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.model.DownloadTask
import top.nekoh2o.player.data.model.DownloadedSong
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.DownloadIndex
import top.nekoh2o.player.data.repo.Downloader
import top.nekoh2o.player.data.repo.MusicRepository
import top.nekoh2o.player.data.repo.PlainException
import top.nekoh2o.player.data.repo.StorageAccess
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.ui.components.songKey
import top.nekoh2o.player.ui.manager.LyricManager
import java.io.File
import java.io.FileNotFoundException

/**
 * 下载管理 ViewModel
 * 负责：下载任务管理、已下载列表、下载目录设置
 */
class DownloadViewModel(app: Application) : AndroidViewModel(app) {

    private val repo = MusicRepository()
    /** 正在下的歌，连点两下不会下两份。 */
    private val running = mutableSetOf<String>()

    /**
     * 下载任务实时进度流
     */
    val downloadTasks: StateFlow<List<DownloadTask>> = Downloader.tasks

    /**
     * 获取所有已下载歌曲
     */
    fun getDownloadedSongs(): List<DownloadedSong> {
        return DownloadIndex.all()
    }

    /**
     * 下载歌曲（音频 + 歌词）
     * @return 成功返回 true，失败返回 false 并附带错误信息
     */
    suspend fun downloadSong(
        song: Song,
        quality: String,
        downloadDirUri: String?,
        onSuccess: () -> Unit,
        onError: (String) -> Unit
    ) {
        if (DownloadIndex.isDownloaded(song)) {
            onError(tr("已下载过该歌曲"))
            return
        }
        if (!running.add(songKey(song))) {
            onError(tr("这首歌正在下载"))
            return
        }
        try {
            fetch(song, quality, downloadDirUri.orEmpty(), onSuccess, onError)
        } finally {
            running.remove(songKey(song))
        }
    }

    private suspend fun fetch(
        song: Song,
        quality: String,
        folder: String,
        onSuccess: () -> Unit,
        onError: (String) -> Unit
    ) {
        try { StorageAccess.ensure(getApplication(), folder) }
        catch (e: PlainException) { onError(e.message.orEmpty()); return }

        val audio = try { top.nekoh2o.player.data.repo.SongQualityRepository().resolveDownload(song, quality) }
        catch (e: kotlinx.coroutines.CancellationException) { throw e }
        catch (e: Exception) { onError(e.message ?: tr("音质核验失败")); return }
        val url = audio?.url
        if (url == null) {
            onError(tr("当前账号无法下载所选音质，请刷新音质列表"))
            return
        }

        // 拉取歌词一并保存为 .lrc
        val lrcText = attempt {
            val lines = repo.lyric(song)
            if (lines.isEmpty()) null else LyricManager.buildLrcText(lines)
        }.getOrNull()

        val result = attempt {
            Downloader.download(getApplication(), song, url, audio.quality.id, lrcText, folder, audio.headers)
        }.getOrElse {
            AppLog.warn("download", "下载失败 source=${song.source} id=${song.id}", it)
            onError(tr("下载失败：{reason}", "reason" to it.message))
            return
        }

        DownloadIndex.add(result)
        onSuccess()
    }

    /** 删除已下载的歌：文件、歌词和记录。返回文件是不是真的没了。 */
    fun removeDownloaded(song: Song): Boolean {
        val downloaded = DownloadIndex.get(song) ?: return true
        val deleted = deleteFile(downloaded.audioUri)
        downloaded.lrcPath?.let(::deleteFile)
        DownloadIndex.remove(song)
        return deleted
    }

    private fun deleteFile(path: String): Boolean = try {
        val app = getApplication<Application>()
        val uri = Uri.parse(path)
        when {
            uri.scheme != "content" -> File(path).run { delete() || !exists() }
            // 用户自己选的下载文件夹：那边不支持普通的 delete
            DocumentsContract.isDocumentUri(app, uri) -> DocumentsContract.deleteDocument(app.contentResolver, uri)
            else -> { app.contentResolver.delete(uri, null, null); true }
        }
    } catch (_: FileNotFoundException) {
        true
    } catch (error: Exception) {
        AppLog.warn("download", "删除下载的文件失败", error)
        false
    }
}
