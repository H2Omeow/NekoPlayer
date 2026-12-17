package top.nekoh2o.player.data.repo

import java.io.IOException
import kotlinx.coroutines.CancellationException
import top.nekoh2o.player.PlayerApp
import top.nekoh2o.player.data.bilibili.BiliLyrics
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.store.LyricFixStore
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.lyric.LyricFormat

/** 歌词从哪来，决定界面上怎么说明、能不能撤回。 */
enum class LyricOrigin { NORMAL, ALIGNED, UNALIGNED, SHARED, MINE }

data class SongLyric(
    val lines: List<LyricLine> = emptyList(),
    val origin: LyricOrigin = LyricOrigin.NORMAL,
    /** 共享歌词是谁修正的。 */
    val author: String = "",
    val owned: Boolean = false
)

/** B 站视频的歌词：本机没传上去的修正 → 本站共享的修正 → 自动找、自动对时间。 */
class BiliSongLyrics(
    private val fixes: LyricFixStore = LyricFixStore(PlayerApp.instance),
    private val shared: SharedLyrics = SharedLyrics(),
    private val finder: BiliLyrics = BiliLyrics()
) {
    suspend fun load(song: Song): SongLyric {
        fixes.correction(song)?.let { return SongLyric(it, LyricOrigin.MINE, owned = true) }
        try {
            shared.get(song)?.let { return it.asSongLyric() }
        } catch (e: CancellationException) {
            throw e
        } catch (_: IOException) {
            // 本站连不上时照常自动找
        }
        val found = finder.find(song)
        return SongLyric(found.lines, if (found.aligned) LyricOrigin.ALIGNED else LyricOrigin.UNALIGNED)
    }

    /** 先存本机再传本站；传不上去时修正还在本机，抛出的错误只说明没共享成功。 */
    suspend fun save(song: Song, lines: List<LyricLine>): SongLyric {
        val text = LyricFormat.encode(lines)
        fixes.setCorrection(song, text)
        val saved = shared.save(song, text) ?: throw IOException(tr("本站没有保存成功"))
        fixes.setCorrection(song, null)
        return saved.asSongLyric()
    }

    suspend fun withdraw(song: Song, origin: LyricOrigin): SongLyric {
        if (origin == LyricOrigin.SHARED) shared.withdraw(song)
        fixes.setCorrection(song, null)
        return load(song)
    }

    private fun SharedLyric.asSongLyric() = SongLyric(lines, LyricOrigin.SHARED, userName, owned)
}
