package top.nekoh2o.player.lyric

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.LyricWord

/**
 * 对应 web 端 player.js 的 pLrc / renderParsedLrc。
 * 支持三种输入：
 *  - JSON 行（网易云新版 yrc 的一种）：{"t":123,"c":[{"tx":"字"}...]}
 *  - 逐字 lrc：[start,dur](s,d,0)字(s,d,0)字
 *  - 标准 lrc：[mm:ss.xx]文本
 * 并把翻译按时间就近(<0.5s)合并进主歌词行。
 */
object LyricParser {

    private val json = Json { ignoreUnknownKeys = true; isLenient = true }

    private val wordTagRe = Regex("""\(\d+,\d+,\d+\)""")
    private val wordTagCapRe = Regex("""\((\d+),(\d+),(\d+)\)""")
    private val moreTimeRe = Regex("""^\[(\d+:\d{2}(?:\.\d{1,3})?)]""")
    private val enhancedTagRe = Regex("""<(\d+):(\d{2})(?:[.:](\d{1,3}))?>""")

    fun parse(main: String?, translation: String? = null): List<LyricLine> {
        val ma = parseLines(main)
        if (translation.isNullOrBlank()) return pairTranslations(ma)
        val ta = parseLines(translation)
        return ma.map { line ->
            val t = ta.firstOrNull { kotlin.math.abs(it.time - line.time) < 0.5 }
            if (t != null) line.copy(translation = t.text) else line
        }
    }

    /** 本地歌词文件里没有单独的译文：同一时间正好两行时，前一行是原文，后一行是译文。 */
    private fun pairTranslations(lines: List<LyricLine>): List<LyricLine> =
        lines.groupBy { it.time }.values.flatMap { same ->
            if (same.size == 2 && same[0].time > 0) listOf(same[0].copy(translation = same[1].text)) else same
        }

    private fun parseLines(src: String?): List<LyricLine> {
        if (src.isNullOrBlank()) return emptyList()
        val result = mutableListOf<LyricLine>()

        for (raw in src.split('\n')) {
            val line = raw.trim()
            if (line.isEmpty()) continue

            // JSON 行
            if (line.startsWith("{")) {
                runCatching {
                    val obj = json.parseToJsonElement(line).jsonObject
                    val t = obj["t"]?.jsonPrimitive?.content?.toDoubleOrNull()
                    val c = obj["c"]?.jsonArray
                    if (t != null && c != null) {
                        val text = c.joinToString("") {
                            it.jsonObject["tx"]?.jsonPrimitive?.content ?: ""
                        }
                        if (text.isNotEmpty()) result.add(LyricLine(t / 1000.0, text))
                    }
                }
                continue
            }

            val lb = line.indexOf('[')
            val rb = line.indexOf(']')
            if (lb == -1 || rb == -1) continue

            val timeStr = line.substring(lb + 1, rb)
            // 副歌这类重复的句子，一行前面会写几个时间
            val again = mutableListOf<Double>()
            var body = line.substring(rb + 1).trim()
            while (true) {
                val tag = moreTimeRe.find(body) ?: break
                again += parseTime(tag.groupValues[1])
                body = body.substring(tag.range.last + 1).trim()
            }
            if (body.isEmpty()) continue

            // 逐字解析
            val words = mutableListOf<LyricWord>()
            val parts = body.split(wordTagRe)
            val tags = wordTagCapRe.findAll(body).map {
                val (s, d, _) = it.destructured
                (s.toDouble() / 1000.0) to (d.toDouble() / 1000.0)
            }.toList()
            for (i in tags.indices) {
                if (i + 1 < parts.size) {
                    val ch = parts[i + 1]
                    if (ch.isNotEmpty()) words.add(LyricWord(ch, tags[i].first, tags[i].second))
                }
            }

            val enhanced = enhancedTagRe.findAll(body).toList()
            if (tags.isEmpty() && enhanced.isNotEmpty()) {
                if (enhanced.first().range.first > 0) {
                    words.add(LyricWord(body.substring(0, enhanced.first().range.first), parseTime(timeStr), 0.0))
                }
                for (index in enhanced.indices) {
                    val tag = enhanced[index]
                    val next = enhanced.getOrNull(index + 1)
                    val text = body.substring(tag.range.last + 1, next?.range?.first ?: body.length)
                    val start = parseTime(tag.value.substring(1, tag.value.length - 1))
                    val end = next?.let { parseTime(it.value.substring(1, it.value.length - 1)) } ?: (start + 0.5)
                    if (text.isNotEmpty() && start.isFinite() && end.isFinite()) {
                        words.add(LyricWord(text, start, (end - start).coerceAtLeast(0.0)))
                    }
                }
            }

            val plain = body.replace(wordTagRe, "").replace(enhancedTagRe, "").trim()
            if (plain.isEmpty()) continue

            // 行首时间解析
            val time = parseTime(timeStr)
            if (!time.isFinite() || time < 0) continue
            result.add(LyricLine(time = time, text = plain, words = words.ifEmpty { null }))
            again.filter { it.isFinite() && it >= 0 }.forEach { at ->
                val shifted = words.map { it.copy(start = it.start + at - time) }
                result.add(LyricLine(time = at, text = plain, words = shifted.ifEmpty { null }))
            }
        }
        return result.sortedBy { it.time }
    }

    // 支持 [mm:ss.xx] 与 [start,dur]（逐字行首为两个数字）
    private fun parseTime(m: String): Double {
        if (m.contains(',')) {
            val p = m.split(',')
            return p.getOrNull(0)?.toDoubleOrNull()?.div(1000.0) ?: Double.NaN
        }
        val p = m.split(':')
        if (p.size == 2) {
            val min = p[0].toDoubleOrNull() ?: return Double.NaN
            val sec = p[1].toDoubleOrNull() ?: return Double.NaN
            if (min < 0 || sec < 0 || sec >= 60) return Double.NaN
            return min * 60 + sec
        }
        return Double.NaN
    }
}
