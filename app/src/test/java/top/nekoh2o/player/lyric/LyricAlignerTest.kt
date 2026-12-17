package top.nekoh2o.player.lyric

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.LyricWord

class LyricAlignerTest {
    /** 每句 7 个字、5 秒一句，字按固定规律生成。 */
    private fun line(song: Int, i: Int) = kotlin.random.Random(song * 1000 + i).let { r -> (0 until 7).map { (0x4e00 + r.nextInt(3000)).toChar() }.joinToString("") }
    private fun lyrics(count: Int = 30, song: Int = 1) =
        listOf(LyricLine(0.0, "作词 : 某人")) + (0 until count).map { LyricLine(20.0 + it * 5, line(song, it)) }
    /** 听出来的字幕：每句错一个字。 */
    private fun cue(start: Double, text: String) = SubtitleCue(start, start + 3.15, "♪ 错${text.drop(1)} ♪")

    @Test
    fun `an intro in the video shifts the whole song`() {
        val lyrics = lyrics()
        val cues = listOf(SubtitleCue(1.0, 5.0, "大家好欢迎来到今天的现场")) + lyrics.drop(1).map { cue(it.time + 13.4, it.text) }
        val fit = LyricAligner.align(lyrics, cues)!!
        assertTrue(fit.steady && fit.excellent)
        assertEquals(33.4, fit.lines[1].time, 0.1)
        assertEquals("整首只差一个固定的时间", 5.0, fit.lines[9].time - fit.lines[8].time, 1e-6)
    }

    @Test
    fun `an extra passage in the middle only moves what follows`() {
        val lyrics = lyrics()
        val cues = lyrics.drop(1).mapIndexed { i, it -> cue(it.time + if (i < 18) 2.0 else 23.0, it.text) }
        val fit = LyricAligner.align(lyrics, cues)!!
        assertFalse(fit.steady)
        assertEquals(lyrics[5].time + 2, fit.lines[5].time, 0.2)
        assertEquals(lyrics[28].time + 23, fit.lines[28].time, 0.2)
        assertTrue(fit.lines.zipWithNext().all { (a, b) -> a.time <= b.time })
    }

    @Test
    fun `a slower live version is stretched along`() {
        val lyrics = lyrics()
        val fit = LyricAligner.align(lyrics, lyrics.drop(1).map { cue(it.time * 1.1 + 4, it.text) })!!
        for (i in 1..30) assertEquals(lyrics[i].time * 1.1 + 4, fit.lines[i].time, 1.2)
    }

    @Test
    fun `lines cut out of the video do not flash by`() {
        val lyrics = lyrics()
        val kept = lyrics.drop(1).filterIndexed { i, _ -> i !in 10..17 }
        val cues = kept.mapIndexed { i, it -> cue(if (i < 10) it.time else it.time - 40, it.text) }
        val fit = LyricAligner.align(lyrics, cues)!!
        assertEquals(kept.map { it.text }, fit.lines.drop(1).map { it.text })
    }

    @Test
    fun `another song or wordless subtitles are not trusted`() {
        val lyrics = lyrics()
        assertNull(LyricAligner.align(lyrics, lyrics(song = 50).drop(1).map { cue(it.time, it.text) }))
        assertNull(LyricAligner.align(lyrics, (0 until 40).map { SubtitleCue(it * 5.0, it * 5.0 + 4, "♪ 音乐 ♪") }))
        assertNull(LyricAligner.align(emptyList(), emptyList()))
    }

    @Test
    fun `word timing moves with its line and credits before zero are dropped`() {
        val timed = listOf(LyricLine(0.0, "作词 : 某人"), LyricLine(1.0, "作曲 : 某人"), LyricLine(10.0, "ab", listOf(LyricWord("a", 10.0, 0.5), LyricWord("b", 10.5, 0.5))))
        val moved = LyricAligner.shift(timed, -8.0)
        assertEquals(listOf("作曲 : 某人", "ab"), moved.map { it.text })
        assertEquals(0.0, moved[0].time, 0.0)
        assertEquals(2.5, moved[1].words!![1].start, 1e-9)
    }

    /** 本地对照用：NEKO_ALIGN_DATA 指向抓下来的真实字幕和歌词，平时跳过。 */
    @Test
    fun `real videos`() {
        val path = System.getenv("NEKO_ALIGN_DATA") ?: return
        fun JsonElement.track() = jsonArray.map { c -> c.jsonArray.map { it.jsonPrimitive.content }.let { SubtitleCue(it[0].toDouble(), it[1].toDouble(), it[2]) } }
        val report = Json.parseToJsonElement(java.io.File(path).readText()).jsonObject.map { (name, item) ->
            val tracks = listOf(item.jsonObject.getValue("subs").track()) + item.jsonObject["subs2"]?.jsonArray.orEmpty().map { it.track() }
            val best = item.jsonObject.getValue("cands").jsonArray.mapNotNull { c ->
                val lines = LyricParser.parse(c.jsonObject["lrc"]?.jsonPrimitive?.content)
                tracks.mapNotNull { LyricAligner.align(lines, it) }.maxByOrNull { it.score }
                    ?.let { Triple(c.jsonObject.getValue("name").jsonPrimitive.content, it, lines) }
            }.maxByOrNull { it.second.score }
            "$name: " + (best?.let { (song, fit, lines) ->
                val middle = fit.lines[fit.lines.size / 3]
                "$song score=%.2f cov=%.2f steady=${fit.steady} ${LyricFormat.clock(lines.first { it.text == middle.text }.time)} → ${LyricFormat.clock(middle.time)}".format(fit.score, fit.covered)
            } ?: "没对上（字幕 ${tracks[0].size} 句）")
        }
        java.io.File("$path.txt").writeText(report.joinToString("\n"))
    }
}
