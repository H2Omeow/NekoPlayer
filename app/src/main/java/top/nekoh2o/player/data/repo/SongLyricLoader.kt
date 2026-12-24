package top.nekoh2o.player.data.repo

import android.content.Context
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.store.LyricFixStore
import top.nekoh2o.player.lyric.LyricParser
import top.nekoh2o.player.ui.manager.LyricManager

/** 找一首歌的歌词：下载过的先用本机那份，B 站视频再看看有没有更准的。 */
class SongLyricLoader(
    private val context: Context,
    val fixes: LyricFixStore = LyricFixStore(context),
    val bili: BiliSongLyrics = BiliSongLyrics(fixes)
) {
    private val repo = MusicRepository()

    /** 找到一份就交给 [show]，后面有更准的会再交一次。 */
    suspend fun load(song: Song, show: (SongLyric) -> Unit) {
        val isBili = BiliMusic.isBili(song)
        val local = DownloadIndex.get(song)?.lrcPath
            ?.let { withContext(Dispatchers.IO) { LyricManager.readLrcFile(context, it) } }
            ?.takeIf { it.isNotBlank() }?.let { LyricParser.parse(it) }.orEmpty()
        if (local.isNotEmpty()) show(SongLyric(local))
        if (local.isNotEmpty() && !isBili) return
        val found = try {
            if (isBili) withTimeout(30_000) { bili.load(song) } else SongLyric(repo.lyric(song))
        } catch (e: TimeoutCancellationException) {
            SongLyric()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Exception) {
            SongLyric()
        }
        // B 站歌下载时的歌词可能没对过时间，有更准的就换上；没有就还用本地的
        if (local.isEmpty() || found.lines.isNotEmpty() &&
            (found.origin != LyricOrigin.UNALIGNED || fixes.source(song) != null)) show(found)
    }
}

/** 整体挪一点，正数是延后。 */
fun List<LyricLine>.delayedBy(offsetMs: Long): List<LyricLine> {
    if (offsetMs == 0L) return this
    val seconds = offsetMs / 1000.0
    return map { line -> line.copy(time = line.time + seconds, words = line.words?.map { it.copy(start = it.start + seconds) }) }
}
