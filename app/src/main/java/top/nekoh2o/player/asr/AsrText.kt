package top.nekoh2o.player.asr

import java.util.Locale
import kotlin.math.roundToLong
import top.nekoh2o.player.lyric.SubtitleCue

/** 识别出的一个字或半个词；英文单词的开头带着空格。时间是整段声音里的秒数。 */
internal data class AsrToken(val text: String, val start: Double)

/** 切出来的一段人声里的全部字。 */
internal data class AsrSegment(val start: Double, val end: Double, val tokens: List<AsrToken>)

/**
 * 切段和断行的参数，两端一致，见 tools/local/asr.md。
 */
internal object AsrTuning {
    const val THRESHOLD = 0.2f
    const val MIN_SILENCE = 0.3f
    const val MIN_SPEECH = 0.25f
    /** 每段人声前后各多留几秒。 */
    const val MARGIN = 0.3f
    /** 间隔不到这么多秒的两段并成一段。 */
    const val JOIN = 3f
    /** 认出来的时间普遍偏晚，每行提前这么多秒。 */
    const val LEAD = 0.25

    /** 停顿超过这么多秒就另起一行。 */
    const val PAUSE = 0.9
    const val MAX_WIDE = 20
    const val MAX_NARROW = 42
    /** 同一句连着出现这么多次，多半是听错了。 */
    const val REPEATS = 4
    /** 总共不到这么多字，就当没有人声。 */
    const val MIN_CHARS = 10
    /** 隔这么久才有下一句，中间补一行空的。 */
    const val GAP = 1.0
}

/** 识别结果 → 一行行的字幕 → LRC。 */
internal object AsrText {
    private const val KEPT = "?？!！"
    private const val MARKS = ",，.。、;；:：…·~～\"“”‘’()（）[]【】《》<>「」『』♪♫" + KEPT

    /** 拆成行。整段都没有字的自然就没了；连着重复的只留第一句。 */
    fun lines(segments: List<AsrSegment>): List<SubtitleCue> {
        val all = segments.flatMap(::split).sortedBy { it.start }
        val result = ArrayList<SubtitleCue>()
        var index = 0
        while (index < all.size) {
            var next = index + 1
            while (next < all.size && all[next].text == all[index].text) next++
            if (next - index >= AsrTuning.REPEATS) result += all[index] else result += all.subList(index, next)
            index = next
        }
        val starts = result.map { maxOf(it.start - AsrTuning.LEAD, 0.0) }
        return result.mapIndexed { i, line -> line.copy(start = starts[i], end = minOf(line.end, starts.getOrNull(i + 1) ?: line.end)) }
    }

    /** 字太少，多半是纯音乐。 */
    fun tooFew(lines: List<SubtitleCue>): Boolean = lines.sumOf { line -> line.text.count(Char::isLetterOrDigit) } < AsrTuning.MIN_CHARS

    private fun split(segment: AsrSegment): List<SubtitleCue> {
        val tokens = segment.tokens
        val result = ArrayList<SubtitleCue>()
        val line = ArrayList<AsrToken>()
        fun close(end: Double) {
            emit(line, end)?.let(result::add)
            line.clear()
        }
        for ((index, token) in tokens.withIndex()) {
            val last = line.lastOrNull()
            // 一个字最多算 0.9 秒，后面长长的伴奏里不一直挂着
            if (last != null && token.start - last.start > AsrTuning.PAUSE && startsWord(token)) close(last.start + AsrTuning.PAUSE)
            if (isMark(token.text) && !insideNumber(tokens, index)) {
                val kept = token.text.filter { it in KEPT }
                if (kept.isNotEmpty() && line.isNotEmpty()) line += token.copy(text = kept)
                close(minOf(tokens.getOrNull(index + 1)?.start ?: segment.end, token.start + AsrTuning.PAUSE))
                continue
            }
            line += token
            while (tooLong(line)) {
                val at = breakAt(line) ?: break
                val rest = line.subList(at, line.size).toList()
                while (line.size > at) line.removeAt(line.lastIndex)
                close(rest.first().start)
                line += rest
            }
        }
        line.lastOrNull()?.let { close(minOf(segment.end, it.start + AsrTuning.PAUSE).coerceAtLeast(it.start)) }
        return result
    }

    private fun emit(line: List<AsrToken>, end: Double): SubtitleCue? {
        val text = line.joinToString("") { it.text }.replace(Regex("\\s+"), " ").trim()
        if (text.none(Char::isLetterOrDigit)) return null
        return SubtitleCue(line.first().start, maxOf(end, line.first().start), text)
    }

    private fun isMark(text: String) = text.isNotBlank() && text.trim().all { it in MARKS }

    /** 3.5、1,000 里的符号不是停顿。 */
    private fun insideNumber(tokens: List<AsrToken>, index: Int): Boolean =
        tokens[index].text in listOf(".", ",", ":") && tokens.getOrNull(index - 1)?.text?.lastOrNull()?.isDigit() == true &&
            tokens.getOrNull(index + 1)?.text?.firstOrNull()?.isDigit() == true

    /** 汉字、假名、谚文一个字占得宽。 */
    private fun wide(char: Char) = char in '\u1100'..'\u11ff' || char in '\u2e80'..'\u9fff' || char in '\uac00'..'\ud7a3' || char in '\uf900'..'\ufaff'

    private fun tooLong(line: List<AsrToken>): Boolean {
        val text = line.joinToString("") { it.text }.trim()
        val wide = text.count(::wide)
        return wide * AsrTuning.MAX_NARROW + (text.length - wide) * AsrTuning.MAX_WIDE > AsrTuning.MAX_NARROW * AsrTuning.MAX_WIDE
    }

    private fun startsWord(token: AsrToken) = token.text.firstOrNull()?.let { it == ' ' || wide(it) } == true

    /** 从哪个字开始放到下一行：后半行里停得最久的地方，一样久取靠后的；不拆开单词。 */
    private fun breakAt(line: List<AsrToken>): Int? {
        val places = (1 until line.size).filter { startsWord(line[it]) || line[it - 1].text.lastOrNull()?.let(::wide) == true }
        return (places.filter { it >= line.size / 2 }.ifEmpty { places })
            .maxWithOrNull(compareBy<Int> { ((line[it].start - line[it - 1].start) * 100).roundToLong() }.thenBy { it })
    }

    fun toLrc(lines: List<SubtitleCue>): String = buildString {
        lines.forEachIndexed { index, line ->
            append(stamp(line.start)).append(line.text).append('\n')
            val next = lines.getOrNull(index + 1)
            if (next == null || next.start - line.end >= AsrTuning.GAP) append(stamp(line.end)).append('\n')
        }
    }

    /** 读回来当字幕用：每行显示到下一行为止，空行是让字幕消失。 */
    fun toCues(lrc: String): List<SubtitleCue> {
        val rows = lrc.lines().mapNotNull { STAMP.find(it) }.map { match ->
            val (minutes, seconds, text) = match.destructured
            (minutes.toInt() * 60 + seconds.toDouble()) to text.trim()
        }.sortedBy { it.first }
        return rows.mapIndexedNotNull { index, (start, text) ->
            if (text.isEmpty()) null else SubtitleCue(start, rows.getOrNull(index + 1)?.first ?: (start + 5), text)
        }
    }

    private val STAMP = Regex("""^\[(\d+):(\d{2}(?:\.\d{1,3})?)](.*)$""")

    private fun stamp(seconds: Double): String {
        val hundredths = (seconds.coerceAtLeast(0.0) * 100).roundToLong()
        return String.format(Locale.ROOT, "[%02d:%02d.%02d]", hundredths / 6000, hundredths / 100 % 60, hundredths % 100)
    }
}
