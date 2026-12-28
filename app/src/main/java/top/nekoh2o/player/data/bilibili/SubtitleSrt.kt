package top.nekoh2o.player.data.bilibili

import java.util.Locale
import kotlin.math.roundToLong
import top.nekoh2o.player.lyric.SubtitleCue

/** 字幕存成 SRT 文件。桌面端的 `subtitle_srt.dart` 是同一套规则，改动时两边一起改。 */
internal object SubtitleSrt {
    fun write(cues: List<SubtitleCue>): String = buildString {
        var number = 0
        for (cue in cues) {
            // 空行表示这一条结束，中间不能有
            val text = cue.text.lines().map { it.trim() }.filter { it.isNotEmpty() }.joinToString("\n")
            if (text.isEmpty()) continue
            append("${++number}\n${stamp(cue.start)} --> ${stamp(maxOf(cue.start, cue.end))}\n$text\n\n")
        }
    }

    private fun stamp(seconds: Double): String {
        val ms = (seconds.coerceAtLeast(0.0) * 1000).roundToLong()
        return String.format(Locale.ROOT, "%02d:%02d:%02d,%03d", ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }

    /** 文件名最后那一段，如 `zh-CN.srt`：和弹幕的 `.ass` 分得开，播放器也认得出是什么语言。 */
    fun suffix(track: BiliSubtitle): String {
        // 修正过的和本机生成的，没有记是哪种语言
        if (track.cues != null) return "srt"
        val language = when (val family = track.family) {
            "zh" -> "zh-CN"
            "zh-hant" -> "zh-TW"
            else -> family.filter { it in 'a'..'z' || it in '0'..'9' }
        }
        return if (language.isEmpty()) "srt" else "$language.srt"
    }

    /** 下载视频时存哪几份：每种语言留最好的一份。机器翻译的不要，除非只有它们。[tracks] 好的在前。 */
    fun pick(tracks: List<BiliSubtitle>): List<BiliSubtitle> =
        tracks.filter { !it.translated }.ifEmpty { tracks.take(1) }.distinctBy(::suffix)

    /** 系统认不得字幕的类型，写明了反而会改文件名。 */
    const val MIME = "application/octet-stream"
}
