package top.nekoh2o.player.lyric

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.ui.manager.LyricManager

class LyricParserTest {

    /** 下载外语歌时原文和译文写成同一时间的两行，读回来还得是一句，不能只有译文高亮。 */
    @Test
    fun `saved translation comes back as the same line`() {
        val lines = listOf(LyricLine(12.34, "君の名前", translation = "你的名字"), LyricLine(20.0, "ありがとう", translation = "谢谢"), LyricLine(25.0, "間奏"))
        assertEquals(lines, LyricParser.parse(LyricManager.buildLrcText(lines)))
    }

    @Test
    fun `credits at the very start stay separate`() {
        val lines = LyricParser.parse("[00:00.00]作词：甲\n[00:00.00]作曲：乙\n[00:01.00]第一句")
        assertEquals(listOf("作词：甲", "作曲：乙", "第一句"), lines.map { it.text })
        assertNull(lines[0].translation)
    }

    @Test
    fun `a chorus line with several times is shown each time`() {
        val lines = LyricParser.parse("[00:10.00][01:05.50]副歌\n[00:20.00]主歌")
        assertEquals(listOf(10.0 to "副歌", 20.0 to "主歌", 65.5 to "副歌"), lines.map { it.time to it.text })
    }

    @Test
    fun `a separate translation still wins`() {
        val lines = LyricParser.parse("[00:10.00]a\n[00:10.00]b", "[00:10.10]译")
        assertEquals(listOf("a", "b"), lines.map { it.text })
        assertEquals(listOf("译", "译"), lines.map { it.translation })
    }
}
