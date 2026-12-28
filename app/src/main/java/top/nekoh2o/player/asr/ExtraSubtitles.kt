package top.nekoh2o.player.asr

import android.content.Context
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.BiliSubtitle
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.SharedLyrics
import top.nekoh2o.player.data.store.LyricFixStore
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.lyric.SubtitleCue

/** 视频自己没有字幕时，用和歌词同一份的数据顶上：自己改过的、别人分享的、本机生成的，依次往后排。 */
internal object ExtraSubtitles {
    suspend fun load(context: Context, song: Song, shared: SharedLyrics = SharedLyrics()): List<BiliSubtitle> = withContext(Dispatchers.IO) {
        val corrected = LyricFixStore(context).correction(song)?.let { track(CORRECTED, tr("我修正过的字幕"), cues(it)) }
            ?: attempt { shared.get(song) }.getOrNull()?.let { found ->
                track(CORRECTED, if (found.owned) tr("我修正过的字幕") else tr("{name} 修正过的字幕", "name" to found.userName), cues(found.lines))
            }
        listOfNotNull(corrected, generated(context, song))
    }

    fun generated(context: Context, song: Song): BiliSubtitle? =
        GeneratedLyrics.cues(context, song).takeIf { it.isNotEmpty() }?.let { track(GENERATED, tr("自动生成，可能有错"), it) }

    private fun track(kind: String, name: String, cues: List<SubtitleCue>) = BiliSubtitle(kind, name, "", cues = cues)

    /** 歌词没写什么时候唱完：显示到下一句，最多 8 秒。 */
    internal fun cues(lines: List<LyricLine>): List<SubtitleCue> = lines.mapIndexed { index, line ->
        val next = lines.getOrNull(index + 1)?.time ?: Double.MAX_VALUE
        val sung = line.words?.maxOfOrNull { it.start + it.dur }?.plus(1)
        val text = listOfNotNull(line.text, line.translation?.takeIf { it.isNotBlank() }).joinToString("\n")
        SubtitleCue(line.time, minOf(next, maxOf(sung ?: 0.0, if (sung == null) line.time + 8 else line.time)), text)
    }

    const val CORRECTED = "corrected"
    const val GENERATED = "generated"
}
