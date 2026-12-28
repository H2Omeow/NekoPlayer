package top.nekoh2o.player.asr

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.lyric.LyricParser
import top.nekoh2o.player.lyric.SubtitleCue

class AsrTextTest {
    /** 每个字隔 [step] 秒；英文按单词拆，后面的单词带空格。 */
    private fun chars(text: String, from: Double = 0.0, step: Double = 0.2) =
        text.mapIndexed { index, char -> AsrToken(char.toString(), from + index * step) }

    private fun words(text: String, step: Double = 0.2) =
        text.split(' ').mapIndexed { index, word -> AsrToken(if (index == 0) word else " $word", index * step) }

    private fun texts(tokens: List<AsrToken>, start: Double = 0.0, end: Double = 100.0) =
        AsrText.lines(listOf(AsrSegment(start, end, tokens))).map { it.text }

    @Test
    fun `punctuation ends a line and only question and exclamation marks stay`() {
        assertEquals(listOf("你好", "在吗？", "太好了！", "走吧"), texts(chars("你好，在吗？太好了！走吧。")))
    }

    @Test
    fun `numbers keep their marks and words are not cut`() {
        // 真实识别结果里的一段
        val tokens = listOf("H", "ello", " it", " costs", " ", "$", "3", ".", "5", ".", " I", "s", " it").mapIndexed { i, t -> AsrToken(t, i * 0.2) }
        assertEquals(listOf("Hello it costs $3.5", "Is it"), texts(tokens))
    }

    @Test
    fun `a long pause starts a new line`() {
        val lines = AsrText.lines(listOf(AsrSegment(0.0, 9.0, chars("前半句") + chars("后半句", from = 5.0))))
        assertEquals(listOf("前半句", "后半句"), lines.map { it.text })
        assertEquals("唱完就收，不一直挂到下一句", 1.3, lines[0].end, 0.001)
        assertEquals("提前 0.25 秒", 4.75, lines[1].start, 0.001)
    }

    @Test
    fun `long lines break at the longest recent pause`() {
        val text = "一二三四五六七八九十甲乙丙丁戊己庚辛壬癸子丑寅卯"
        val tokens = chars(text).mapIndexed { i, t -> if (i >= 14) t.copy(start = t.start + 0.5) else t }
        assertEquals(listOf(text.take(14), text.drop(14)), texts(tokens))
        assertEquals("正好 20 个字不用拆", listOf(text.take(20)), texts(chars(text.take(20))))
        val english = texts(words("the quick brown fox jumps over the lazy dog and then it runs away from here"))
        assertTrue(english.toString(), english.size == 2 && english.all { it.length <= 42 })
        assertEquals("the quick brown fox jumps over the lazy dog and then it runs away from here", english.joinToString(" "))
    }

    @Test
    fun `empty segments and endless repeats are dropped`() {
        fun line(text: String, at: Double) = AsrSegment(at, at + 1, chars(text, at))
        val three = AsrText.lines((0 until 3).map { line("啦啦啦", it * 3.0) })
        assertEquals("唱三遍是正常的", 3, three.size)
        val many = AsrText.lines(listOf(line("。", 0.0), AsrSegment(1.0, 2.0, emptyList())) + (0 until 6).map { line("谢谢观看", 3 + it * 3.0) } + line("真的歌词", 40.0))
        assertEquals(listOf("谢谢观看", "真的歌词"), many.map { it.text })
        assertTrue(AsrText.tooFew(many))
        assertFalse(AsrText.tooFew(many + SubtitleCue(50.0, 51.0, "再多两个字")))
    }

    @Test
    fun `lrc clears the line during gaps and reads back as subtitles and lyrics`() {
        val lines = listOf(SubtitleCue(1.0, 2.5, "第一句"), SubtitleCue(3.0, 4.0, "第二句"), SubtitleCue(70.25, 72.0, "第三句"))
        val lrc = AsrText.toLrc(lines)
        assertEquals("[00:01.00]第一句\n[00:03.00]第二句\n[00:04.00]\n[01:10.25]第三句\n[01:12.00]\n", lrc)
        assertEquals(listOf(SubtitleCue(1.0, 3.0, "第一句"), lines[1], lines[2]), AsrText.toCues(lrc))
        assertEquals(listOf("第一句", "第二句", "第三句"), LyricParser.parse(lrc).map { it.text })
    }

    @Test
    fun `songs named as having no voice are not offered`() {
        fun offered(name: String) = LyricGenerator.offered(Song(1, name, ""))
        listOf("晴天（伴奏）", "Lemon (Instrumental)", "夜に駆ける Off Vocal", "残酷な天使 カラオケ").forEach { assertFalse(it, offered(it)) }
        assertTrue(offered("晴天"))
    }

    @Test
    fun `corrected lyrics used as subtitles do not hang forever`() {
        val cues = ExtraSubtitles.cues(listOf(LyricLine(1.0, "一"), LyricLine(3.0, "二", translation = "two"), LyricLine(60.0, "三")))
        assertEquals(listOf(SubtitleCue(1.0, 3.0, "一"), SubtitleCue(3.0, 11.0, "二\ntwo"), SubtitleCue(60.0, 68.0, "三")), cues)
    }
}
