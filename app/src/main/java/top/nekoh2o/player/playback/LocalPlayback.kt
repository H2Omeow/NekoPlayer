package top.nekoh2o.player.playback

import android.content.Context
import android.net.Uri
import java.io.FileNotFoundException
import kotlinx.coroutines.runBlocking
import top.nekoh2o.player.data.local.LocalLibrary
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 歌单里的本地歌曲，这台手机上没有它的文件。 */
internal class LocalFileMissing : UnplayableSongException(tr("这台手机上没有这个文件。扫描本机找到它以后就能放。"))

/** 本地歌曲现在在哪。会读文件，只在播放器的读取线程里调用。 */
internal fun localAddress(context: Context, library: LocalLibrary, song: Song): Uri {
    runBlocking { library.ready() }
    while (true) {
        val file = library.fileOf(song) ?: throw LocalFileMissing()
        val uri = Uri.parse(file.uri)
        try {
            (context.contentResolver.openFileDescriptor(uri, "r") ?: throw FileNotFoundException(file.uri)).close()
            return uri
        } catch (_: FileNotFoundException) {
            // 被删掉或移走了；同样的文件也许别处还有一份
            library.forget(file)
        } catch (_: SecurityException) {
            throw UnplayableSongException(tr("没有读取这个文件的权限，请重新扫描。"))
        }
    }
}

/** 连着跳过了几首都不在这台手机上时，合成一句话说。 */
internal class SkipNotice {
    private var first: String? = null
    private var count = 0

    fun forget() {
        first = null
        count = 0
    }

    fun of(song: Song, missing: Boolean): String {
        if (!missing) return tr("「{title}」放不了，已换到下一首", "title" to song.nm)
        val title = first ?: song.nm.also { first = it }
        return if (++count == 1) tr("「{title}」不在这台手机上，已跳过", "title" to title)
        else tr("「{title}」等 {count} 首不在这台手机上，已跳过", "title" to title, "count" to count)
    }
}
