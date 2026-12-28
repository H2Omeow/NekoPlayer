package top.nekoh2o.player.data.repo

import java.io.IOException
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import top.nekoh2o.player.PlayerApp
import top.nekoh2o.player.asr.GeneratedLyrics
import top.nekoh2o.player.data.bilibili.BiliLyrics
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.store.LyricFixStore
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.lyric.LyricFormat

/** 歌词从哪来，决定界面上怎么说明、能不能撤回。 */
enum class LyricOrigin { NORMAL, SUBTITLE, ALIGNED, UNALIGNED, SHARED, SYNCED, MINE, GENERATED }

/** 修正过的歌词存到哪：只在这台设备、自己的本站账号（别人看不到）、共享给所有人。 */
enum class LyricSaveTo { DEVICE, ACCOUNT, EVERYONE }

/** B 站视频的歌词可以选的来源：视频自己的字幕、按歌名在网易云找的歌词、用户修正过的歌词、在本机听声音生成的。 */
enum class LyricSource { SUBTITLE, MATCHED, CORRECTED, GENERATED }

/** 正在显示的歌词属于哪个来源；普通歌曲没有来源可选。 */
val LyricOrigin.source: LyricSource?
    get() = when (this) {
        LyricOrigin.NORMAL -> null
        LyricOrigin.SUBTITLE -> LyricSource.SUBTITLE
        LyricOrigin.ALIGNED, LyricOrigin.UNALIGNED -> LyricSource.MATCHED
        LyricOrigin.SHARED, LyricOrigin.SYNCED, LyricOrigin.MINE -> LyricSource.CORRECTED
        LyricOrigin.GENERATED -> LyricSource.GENERATED
    }

data class SongLyric(
    val lines: List<LyricLine> = emptyList(),
    val origin: LyricOrigin = LyricOrigin.NORMAL,
    /** 共享歌词是谁修正的。 */
    val author: String = "",
    val owned: Boolean = false
)

/**
 * B 站视频的歌词。用户给这首歌选过来源就用选的；没选过时依次是：
 * 自己的修正 → 视频字幕 → 别人共享的修正 → 本机生成的 → 按歌名找、自动对时间。
 */
class BiliSongLyrics(
    private val fixes: LyricFixStore = LyricFixStore(PlayerApp.instance),
    private val shared: SharedLyrics = SharedLyrics(),
    private val finder: BiliLyrics = BiliLyrics(),
    private val generated: (Song) -> List<LyricLine> = { GeneratedLyrics.lines(PlayerApp.instance, it) }
) {
    suspend fun load(song: Song): SongLyric {
        fixes.source(song)?.let { chosen -> orNull { from(song, chosen) }?.let { return it } }
        val corrected = orNull { from(song, LyricSource.CORRECTED) }
        if (corrected?.owned == true) return corrected
        return orNull { from(song, LyricSource.SUBTITLE) } ?: corrected
            ?: orNull { from(song, LyricSource.GENERATED) } ?: from(song, LyricSource.MATCHED) ?: SongLyric()
    }

    /** 换一个来源并记住。这个来源没有歌词时返回 null，原来的选择不变。 */
    suspend fun choose(song: Song, source: LyricSource): SongLyric? =
        from(song, source)?.also { fixes.setSource(song, source) }

    private suspend fun from(song: Song, source: LyricSource): SongLyric? = when (source) {
        LyricSource.SUBTITLE -> SongLyric(finder.subtitles(song), LyricOrigin.SUBTITLE)
        LyricSource.MATCHED -> finder.find(song).let {
            SongLyric(it.lines, if (it.aligned) LyricOrigin.ALIGNED else LyricOrigin.UNALIGNED)
        }
        LyricSource.CORRECTED -> fixes.correction(song)?.let { SongLyric(it, LyricOrigin.MINE, owned = true) }
            ?: shared.get(song)?.asSongLyric()
        LyricSource.GENERATED -> SongLyric(withContext(Dispatchers.IO) { generated(song) }, LyricOrigin.GENERATED)
    }?.takeIf { it.lines.isNotEmpty() }

    /** 一个来源连不上时接着试下一个。 */
    private suspend fun <T> orNull(action: suspend () -> T?): T? = try {
        action()
    } catch (e: CancellationException) {
        throw e
    } catch (_: Exception) {
        null
    }

    /** 先存本机，要同步或共享的再传本站；传不上去时修正还在本机，抛出的错误只说明没传成功。 */
    suspend fun save(song: Song, lines: List<LyricLine>, to: LyricSaveTo): SongLyric {
        val text = LyricFormat.encode(lines)
        fixes.setCorrection(song, text)
        val saved = when (to) {
            LyricSaveTo.DEVICE -> return SongLyric(lines, LyricOrigin.MINE, owned = true)
            LyricSaveTo.ACCOUNT -> shared.saveMine(song, text)
            LyricSaveTo.EVERYONE -> shared.save(song, text)
        } ?: throw IOException(tr("本站没有保存成功"))
        fixes.setCorrection(song, null)
        return saved.asSongLyric()
    }

    suspend fun withdraw(song: Song, origin: LyricOrigin): SongLyric {
        when (origin) {
            LyricOrigin.SHARED -> shared.withdraw(song)
            LyricOrigin.SYNCED -> shared.removeMine(song)
            else -> Unit
        }
        fixes.setCorrection(song, null)
        return load(song)
    }

    private fun SharedLyric.asSongLyric() = SongLyric(lines, if (private) LyricOrigin.SYNCED else LyricOrigin.SHARED, userName, owned)
}
