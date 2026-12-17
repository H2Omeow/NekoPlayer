package top.nekoh2o.player.lyric

import java.util.Locale
import kotlin.math.roundToLong
import top.nekoh2o.player.data.model.LyricLine

/** 存盘和共享用的歌词文字：逐字时间和翻译都留着，[LyricParser] 和桌面端都能读回来。 */
object LyricFormat {
    data class Text(val lyric: String, val translation: String)

    fun encode(lines: List<LyricLine>): Text = Text(
        lines.filter { it.text.isNotBlank() }.joinToString("\n") { line ->
            val words = line.words
            if (words.isNullOrEmpty()) stamp(line.time) + oneLine(line.text)
            else {
                val end = words.maxOf { it.start + it.dur }
                "[${ms(line.time)},${ms((end - line.time).coerceAtLeast(0.0))}]" +
                    words.joinToString("") { "(${ms(it.start)},${ms(it.dur)},0)${oneLine(it.text, trim = false)}" }
            }
        },
        lines.filter { !it.translation.isNullOrBlank() && it.text.isNotBlank() }
            .joinToString("\n") { stamp(it.time) + oneLine(it.translation!!) }
    )

    fun decode(text: Text): List<LyricLine> = LyricParser.parse(text.lyric, text.translation)

    /** `01:23.4`，给人看的。 */
    fun clock(seconds: Double): String {
        val tenths = (seconds.coerceAtLeast(0.0) * 10).roundToLong()
        return String.format(Locale.ROOT, "%02d:%02d.%d", tenths / 600, tenths / 10 % 60, tenths % 10)
    }

    private fun ms(seconds: Double) = (seconds * 1000).roundToLong().coerceAtLeast(0)
    private fun stamp(seconds: Double) = ms(seconds).let {
        String.format(Locale.ROOT, "[%02d:%02d.%03d]", it / 60000, it / 1000 % 60, it % 1000)
    }
    private fun oneLine(text: String, trim: Boolean = true) =
        text.replace(Regex("""[\u0000-\u001f\u007f]+"""), " ").let { if (trim) it.trim() else it }
}
