package top.nekoh2o.player.asr

/** 标准版听到的一个字和它的时间（整段声音里的秒数）。 */
internal class HeardChar(val char: Int, val time: Double)

/**
 * 大模型只给一段话，不说每个字什么时候念。标准版听过同一段声音，两份文字按相同的字对上，
 * 就借它的时间；没对上的在前后两个字之间均分。桌面端是同样的做法，改动时两边一起改。
 */
internal object AsrBorrow {
    /** 两边切的段不一样，段外这么多秒以内的也拿来对。 */
    private const val SLACK = 1.5

    /** 前后都没有对上的字时，一个字最多算这么久。 */
    private const val PACE = 0.4

    fun heard(segments: List<AsrSegment>): List<HeardChar> = segments.flatMap { it.tokens }.flatMap { token ->
        points(token.text.lowercase()).filter(Character::isLetterOrDigit).map { HeardChar(it, token.start) }
    }

    fun times(segment: AsrSegment, heard: List<HeardChar>): AsrSegment {
        val (start, end) = segment
        val tokens = split(segment.tokens.joinToString("") { it.text })
        // 只拿字母和字去对，记下每个是哪个词里的
        val chars = ArrayList<Int>()
        val owners = ArrayList<Int>()
        tokens.forEachIndexed { index, token ->
            for (point in points(token.lowercase())) if (Character.isLetterOrDigit(point)) {
                chars += point
                owners += index
            }
        }
        if (chars.isEmpty()) return AsrSegment(start, end, emptyList())
        val times = fill(match(chars, heard.filter { it.time >= start - SLACK && it.time <= end + SLACK }), start, end)
        var at = 0
        var last = start
        return AsrSegment(start, end, tokens.mapIndexed { index, token ->
            // 标点跟着前一个字
            if (at < owners.size && owners[at] == index) {
                last = times[at]
                while (at < owners.size && owners[at] == index) at++
            }
            AsrToken(token, last)
        })
    }

    private fun points(text: String): List<Int> = buildList {
        var at = 0
        while (at < text.length) {
            val point = text.codePointAt(at)
            add(point)
            at += Character.charCount(point)
        }
    }

    private fun wide(point: Int) = point in 0x3040..0x30ff || point in 0x3400..0x9fff || point in 0xac00..0xd7a3 ||
        point in 0xf900..0xfaff || point in 0xff66..0xff9f

    /** 汉字一个一个分开，英文和数字按词；词前面有空格的带着，断行时认得出是新的词。标点单独算一个。 */
    private fun split(text: String): List<String> {
        val tokens = ArrayList<String>()
        val word = StringBuilder()
        var spaced = false
        fun close() {
            if (word.isNotEmpty()) tokens += word.toString()
            word.setLength(0)
        }
        val all = points(text)
        all.forEachIndexed { index, point ->
            when {
                Character.isWhitespace(point) || Character.isSpaceChar(point) -> {
                    close()
                    spaced = true
                }
                wide(point) -> {
                    close()
                    tokens += String(Character.toChars(point))
                    spaced = false
                }
                Character.isLetterOrDigit(point) ||
                    // don't、well-known 是一个词
                    point in JOINTS && word.isNotEmpty() && all.getOrNull(index + 1)?.let(Character::isLetterOrDigit) == true -> {
                    if (word.isEmpty() && (spaced || tokens.isEmpty())) word.append(' ')
                    word.appendCodePoint(point)
                    spaced = false
                }
                else -> {
                    close()
                    tokens += String(Character.toChars(point))
                    spaced = false
                }
            }
        }
        close()
        return tokens
    }

    private val JOINTS = setOf('\''.code, '’'.code, '-'.code)

    /** 找出两边最长的相同部分，连着对上的优先。返回 [mine] 里每个字借到的时间，没有就是 null。 */
    private fun match(mine: List<Int>, heard: List<HeardChar>): Array<Double?> {
        val width = heard.size + 1
        // best 是到这里为止最多几分，run 是正好以这一对收尾时的分数
        val best = IntArray((mine.size + 1) * width)
        val run = IntArray(best.size)
        for (i in 1..mine.size) for (j in 1 until width) {
            val at = i * width + j
            val before = at - width - 1
            if (mine[i - 1] == heard[j - 1].char) run[at] = maxOf(best[before] + 2, if (run[before] == 0) 0 else run[before] + 3)
            best[at] = maxOf(run[at], best[at - 1], best[at - width])
        }
        val times = arrayOfNulls<Double>(mine.size)
        var i = mine.size
        var j = heard.size
        var linked = false
        while (i > 0 && j > 0) {
            val at = i * width + j
            if (run[at] > 0 && (linked || run[at] == best[at])) {
                times[i - 1] = heard[j - 1].time
                val before = run[at - width - 1]
                linked = before > 0 && before + 3 == run[at]
                i--
                j--
            } else if (best[at - width] == best[at]) i-- else j--
        }
        return times
    }

    private fun fill(times: Array<Double?>, start: Double, end: Double): DoubleArray {
        val known = times.indices.filter { times[it] != null }
        val count = times.size
        if (known.isEmpty()) return DoubleArray(count) { start + (end - start) * it / count }
        val result = DoubleArray(count) { times[it]?.coerceIn(start, end) ?: 0.0 }
        val first = known.first()
        val last = known.last()
        val lead = if (first == 0) 0.0 else minOf(PACE, (result[first] - start) / first)
        for (index in 0 until first) result[index] = result[first] - lead * (first - index)
        known.zipWithNext { from, to ->
            for (index in from + 1 until to) result[index] = result[from] + (result[to] - result[from]) * (index - from) / (to - from)
        }
        val tail = minOf(PACE, (end - result[last]) / (count - last))
        for (index in last + 1 until count) result[index] = result[last] + tail * (index - last)
        return result
    }
}
