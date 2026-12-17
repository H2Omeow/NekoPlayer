package top.nekoh2o.player.lyric

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import top.nekoh2o.player.data.model.LyricLine

/** 一句带时间的字幕（秒）。 */
data class SubtitleCue(val start: Double, val end: Double, val text: String)

/**
 * 用视频字幕给歌词对时间。
 *
 * 视频常有片头、现场说话、剪掉或多唱的段落，歌词原来的时间是按录音室版本写的。
 * 字幕是机器听出来的，错字多，所以只借它的时间：把歌词和字幕逐字对上，
 * 看每句差多少秒，再整体平移，或者一段一段地挪。
 *
 * 桌面端 `lib/domain/lyric_aligner.dart` 是同一套算法，改一边要一起改。
 */
object LyricAligner {
    /** [score] 越大越像同一首歌；[steady] 为真时整首只差一个固定的时间。 */
    data class Fit(val lines: List<LyricLine>, val score: Double, val covered: Double, val steady: Boolean) {
        /** 已经足够好，不用再试别的候选歌曲。 */
        val excellent: Boolean get() = steady && covered >= 0.6
    }

    private class Token(val text: String, val time: Double, val line: Int)
    private class Anchor(val line: Int, var shift: Double)

    private const val MIN_TOKENS = 20
    private const val MAX_TOKENS = 2500
    private const val MIN_LINES = 8

    private val tokenRe = Regex("""[a-z0-9']+|[぀-ヿ㐀-鿿가-힯]""")
    /** 「作词 : 某某」「歌名 - 歌手」这类不唱出来的行。 */
    private val creditRe = Regex("""^.{0,20}[:：].*|^.{1,40} - .{1,40}$""")

    fun align(lyrics: List<LyricLine>, cues: List<SubtitleCue>): Fit? {
        val sung = lyricTokens(lyrics)
        val heard = cueTokens(cues)
        if (sung.size !in MIN_TOKENS..MAX_TOKENS || heard.size !in MIN_TOKENS..MAX_TOKENS) return null
        val guess = roughShift(sung, heard) ?: return null
        val pairs = match(sung, heard, guess)

        val perLine = sung.groupingBy { it.line }.eachCount()
        val anchors = pairs.groupBy({ sung[it.first].line }) { heard[it.second].time - sung[it.first].time }
            .filter { (line, shifts) -> shifts.size >= max(2.0, perLine.getValue(line) * 0.5) }
            .map { (line, shifts) -> Anchor(line, median(shifts)) }
            .sortedBy { it.line }
        if (anchors.size < MIN_LINES) return null

        val covered = anchors.size.toDouble() / perLine.size
        val typical = median(anchors.map { it.shift })
        val together = anchors.count { abs(it.shift - typical) <= 1.0 }.toDouble() / anchors.size
        // 只对上一小部分时，除非这些句子的时间差都一样，否则很可能是碰巧
        if (covered < 0.3 && together < 0.8) return null

        val shifts = anchors.map { it.shift }
        anchors.forEachIndexed { i, anchor ->
            anchor.shift = median(shifts.subList(max(0, i - 2), min(shifts.size, i + 3)))
        }
        val steady = together >= 0.9 || anchors.maxOf { it.shift } - anchors.minOf { it.shift } <= 1.2
        val score = 2.0 * pairs.size / (sung.size + heard.size) * (0.6 + 0.4 * together)
        val moved = if (steady) shift(lyrics, typical) else warp(lyrics, anchors)
        return Fit(moved, score, covered, steady)
    }

    /** 整体平移，正数是往后。挪到开头之前的句子不要了。 */
    fun shift(lyrics: List<LyricLine>, seconds: Double): List<LyricLine> =
        if (seconds == 0.0) lyrics else trimStart(lyrics.map { it.movedTo(it.time + seconds) })

    internal fun LyricLine.movedTo(target: Double): LyricLine {
        val by = target - time
        return copy(time = target, words = words?.map { it.copy(start = it.start + by) })
    }

    private fun trimStart(lines: List<LyricLine>): List<LyricLine> =
        lines.filterIndexed { i, line -> line.time >= 0 || (lines.getOrNull(i + 1)?.time ?: 1.0) > 0 }
            .map { if (it.time < 0) it.copy(time = 0.0) else it }

    /** 分段挪：对上的句子用自己的时间差，中间没对上的按前后两句推算。 */
    private fun warp(lyrics: List<LyricLine>, anchors: List<Anchor>): List<LyricLine> {
        val points = mutableListOf<Pair<Double, Double>>()
        for (anchor in anchors) {
            val from = lyrics[anchor.line].time
            val to = from + anchor.shift
            if (points.isEmpty() || (from > points.last().first && to > points.last().second)) points += from to to
        }
        val out = mutableListOf<LyricLine>()
        val anchored = anchors.mapTo(HashSet()) { it.line }
        lyrics.forEachIndexed { i, line ->
            val next = points.indexOfFirst { it.first >= line.time }
            val target = when {
                next == 0 -> line.time + points.first().second - points.first().first
                next < 0 -> line.time + points.last().second - points.last().first
                else -> {
                    val (a, b) = points[next - 1] to points[next]
                    val speed = (b.second - a.second) / (b.first - a.first)
                    // 视频里剪掉了这一段，挤在一起闪过去不如不显示
                    if (speed < 0.4 && i !in anchored) return@forEachIndexed
                    a.second + (line.time - a.first) * speed
                }
            }
            out += line.movedTo(target)
        }
        return trimStart(out.sortedBy { it.time })
    }

    private fun lyricTokens(lyrics: List<LyricLine>): List<Token> {
        val out = mutableListOf<Token>()
        lyrics.forEachIndexed { i, line ->
            if (creditRe.matches(line.text)) return@forEachIndexed
            val words = split(line.text)
            val until = lyrics.getOrNull(i + 1)?.time ?: (line.time + 6)
            val span = min(until - line.time, max(1.0, words.size * 0.45))
            words.forEachIndexed { n, word -> out += Token(word, line.time + span * n / words.size, i) }
        }
        return out
    }

    private fun cueTokens(cues: List<SubtitleCue>): List<Token> = cues.filterNot { "♪ 音乐" in it.text }.flatMapIndexed { i, cue ->
        val words = split(cue.text)
        words.mapIndexed { n, word -> Token(word, cue.start + (cue.end - cue.start) * n / words.size, i) }
    }

    private fun split(text: String) = tokenRe.findAll(text.lowercase()).map { it.value }.toList()

    /** 大概差多少秒：每一处相同的两个字投一票，票最集中的地方就是。 */
    private fun roughShift(sung: List<Token>, heard: List<Token>): Double? {
        val places = HashMap<Pair<String, String>, MutableList<Double>>()
        heard.zipWithNext { a, b -> places.getOrPut(a.text to b.text) { mutableListOf() } += a.time }
        val votes = sung.zipWithNext().flatMap { (a, b) ->
            places[a.text to b.text].orEmpty().let { found -> found.map { (it - a.time) to 1.0 / found.size } }
        }.sortedBy { it.first }
        if (votes.isEmpty()) return null
        var best = 0.0; var result = 0.0; var sum = 0.0; var from = 0
        for (vote in votes) {
            sum += vote.second
            while (vote.first - votes[from].first > 2) sum -= votes[from++].second
            if (sum > best) { best = sum; result = (votes[from].first + vote.first) / 2 }
        }
        return result
    }

    /** 按先后顺序把相同的字对上（最长公共子序列），离 [guess] 越远越吃亏。 */
    private fun match(sung: List<Token>, heard: List<Token>, guess: Double): List<Pair<Int, Int>> {
        val width = heard.size
        var above = DoubleArray(width + 1)
        val steps = Array(sung.size) { ByteArray(width + 1) }
        for (i in sung.indices) {
            val row = DoubleArray(width + 1)
            val token = sung[i]
            for (k in 1..width) {
                var value = above[k]; var step: Byte = UP
                if (row[k - 1] > value) { value = row[k - 1]; step = LEFT }
                if (heard[k - 1].text == token.text) {
                    val both = above[k - 1] + 1 - min(0.6, abs(heard[k - 1].time - token.time - guess) * 0.02)
                    if (both > value) { value = both; step = BOTH }
                }
                row[k] = value; steps[i][k] = step
            }
            above = row
        }
        val out = mutableListOf<Pair<Int, Int>>()
        var i = sung.size; var k = width
        while (i > 0 && k > 0) when (steps[i - 1][k]) {
            BOTH -> out += --i to --k
            UP -> i--
            else -> k--
        }
        return out.asReversed()
    }

    private const val UP: Byte = 1
    private const val LEFT: Byte = 2
    private const val BOTH: Byte = 3

    private fun median(values: List<Double>): Double = values.sorted().let { it[it.size / 2] }
}
