package top.nekoh2o.player.lyric

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.LyricWord

class LyricDraftTest {
    private val lines = listOf(
        LyricLine(1.0, "一", listOf(LyricWord("一", 1.0, 0.5)), "one"),
        LyricLine(5.0, "二"), LyricLine(9.0, "三")
    )
    private fun LyricDraft.times() = lines.map { it.time }

    @Test
    fun `stamping a line takes the following ones along unless told not to`() {
        val draft = LyricDraft.of(lines)
        assertEquals(listOf(1.0, 7.0, 11.0), draft.stamp(1, 7.0, following = true).times())
        assertEquals(listOf(1.0, 7.0, 9.0), draft.stamp(1, 7.0, following = false).times())
        assertEquals("不会跑到开头之前", listOf(0.0, 4.0, 8.0), draft.move(0, -3.0, following = true).times())
        assertEquals(1.5, draft.move(0, 0.5, following = false).lines[0].words!![0].start, 1e-9)
    }

    @Test
    fun `changing the words of a line drops its word timing only`() {
        val draft = LyricDraft.of(lines).edit(0, "改")
        assertNull(draft.lines[0].words)
        assertEquals("one", draft.toLines()[0].translation)
    }

    @Test
    fun `lines can be added and removed and come out sorted`() {
        var draft = LyricDraft.of(lines).insertAfter(0, 99.0)
        val added = draft.lines[1]
        assertEquals(3.0, added.time, 0.0)
        assertEquals("空句子不保存", 3, draft.toLines().size)
        draft = draft.edit(added.id, "新").remove(2).stamp(added.id, 20.0, following = false)
        assertEquals(listOf("一", "二", "新"), draft.toLines().map { it.text })
        assertEquals("又加一句不会撞编号", draft.insertAfter(null, 0.0).lines.size, draft.insertAfter(null, 0.0).lines.map { it.id }.toSet().size)
    }

    @Test
    fun `pasted text keeps its times or gets placeholders`() {
        assertEquals(listOf(12.5), LyricDraft.paste("[00:12.50]你好", 3.0).times())
        assertEquals(listOf(3.0, 6.0), LyricDraft.paste("你好\n\n再见\n", 3.0).times())
    }

    @Test
    fun `saved text reads back the same`() {
        val source = lines + LyricLine(83.4567, "没有逐字 [现场]")
        val back = LyricFormat.decode(LyricFormat.encode(source))
        assertEquals(source.map { it.text }, back.map { it.text })
        assertEquals("one", back[0].translation)
        assertEquals(LyricWord("一", 1.0, 0.5), back[0].words!![0])
        assertEquals(83.457, back[3].time, 1e-9)
        assertEquals("01:23.5", LyricFormat.clock(83.4567))
    }
}
