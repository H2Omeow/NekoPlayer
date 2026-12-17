package top.nekoh2o.player.lyric

import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.LyricWord

/** 正在修改的一句歌词；[id] 在增删之后也不变，界面靠它认出是哪一句。 */
data class DraftLine(
    val id: Int,
    val time: Double,
    val text: String,
    val translation: String = "",
    /** 逐字时间；改了这句的字就对不上了，会去掉。 */
    val words: List<LyricWord>? = null
)

/** 修正歌词时的草稿，每次修改都返回新的一份。 */
data class LyricDraft(val lines: List<DraftLine> = emptyList(), private val nextId: Int = 0) {

    /** 这一句从 [now] 秒开始；[following] 为真时后面的句子跟着一起移动。 */
    fun stamp(id: Int, now: Double, following: Boolean): LyricDraft {
        val line = lines.firstOrNull { it.id == id } ?: return this
        return move(id, now - line.time, following)
    }

    fun move(id: Int, seconds: Double, following: Boolean): LyricDraft {
        val at = lines.indexOfFirst { it.id == id }
        if (at < 0) return this
        // 不让它跑到开头之前
        val by = maxOf(seconds, -lines[at].time)
        return copy(lines = lines.mapIndexed { i, line ->
            if (i == at || following && i > at) line.copy(
                time = (line.time + by).coerceAtLeast(0.0),
                words = line.words?.map { it.copy(start = it.start + by) }
            ) else line
        })
    }

    fun edit(id: Int, text: String): LyricDraft = copy(lines = lines.map {
        if (it.id == id && it.text != text) it.copy(text = text, words = null) else it
    })

    fun editTranslation(id: Int, text: String): LyricDraft =
        copy(lines = lines.map { if (it.id == id) it.copy(translation = text) else it })

    /** 在这一句后面插入空行；[id] 为 null 时加在最后。 */
    fun insertAfter(id: Int?, now: Double): LyricDraft {
        val at = lines.indexOfFirst { it.id == id }.let { if (it < 0) lines.size else it + 1 }
        val before = lines.getOrNull(at - 1)
        val after = lines.getOrNull(at)
        val time = when {
            before == null -> now
            after == null -> maxOf(now, before.time + 2)
            else -> (before.time + after.time) / 2
        }
        return copy(lines = lines.toMutableList().apply { add(at, DraftLine(nextId, time, "")) }, nextId = nextId + 1)
    }

    fun remove(id: Int): LyricDraft = copy(lines = lines.filterNot { it.id == id })

    fun toLines(): List<LyricLine> = lines.filter { it.text.isNotBlank() }.sortedBy { it.time }
        .map { LyricLine(it.time, it.text.trim(), it.words, it.translation.trim().ifEmpty { null }) }

    companion object {
        fun of(lines: List<LyricLine>): LyricDraft = LyricDraft(
            lines.mapIndexed { i, it -> DraftLine(i, it.time.coerceAtLeast(0.0), it.text, it.translation.orEmpty(), it.words) },
            lines.size
        )

        /** 粘贴来的歌词：带时间的照用；只有文字时从 [now] 起先按 3 秒一句排好，再一句句定时间。 */
        fun paste(source: String, now: Double): LyricDraft {
            val timed = LyricParser.parse(source)
            if (timed.isNotEmpty()) return of(timed)
            return of(source.lines().map { it.trim() }.filter { it.isNotEmpty() }.mapIndexed { i, text -> LyricLine(now + i * 3, text) })
        }
    }
}
