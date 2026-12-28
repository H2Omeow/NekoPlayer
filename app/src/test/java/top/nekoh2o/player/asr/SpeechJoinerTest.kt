package top.nekoh2o.player.asr

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class SpeechJoinerTest {
    private val rate = 100

    /** 喂 [seconds] 秒声音（每个点的值就是它的位置），人声说完 0.3 秒后才知道；返回送去识别的 [开始, 结束]。 */
    private fun join(seconds: Int, vararg speech: Pair<Double, Double>): List<Pair<Double, Double>> {
        val found = ArrayList<Pair<Double, Double>>()
        val joiner = SpeechJoiner(rate, 15f) { start, sound ->
            sound.forEachIndexed { i, value -> assertEquals("声音对得上位置", (start + i).toFloat(), value) }
            found += start / 100.0 to (start + sound.size) / 100.0
        }
        val waiting = ArrayDeque(speech.toList())
        for (at in 0 until seconds * rate step 10) {
            joiner.add(FloatArray(10) { (at + it).toFloat() })
            while (waiting.isNotEmpty() && waiting.first().second + 0.3 <= (at + 10) / 100.0) {
                waiting.removeFirst().let { joiner.speech((it.first * rate).toLong(), (it.second * rate).toLong()) }
            }
        }
        waiting.forEach { joiner.speech((it.first * rate).toLong(), (it.second * rate).toLong()) }
        joiner.flush()
        return found
    }

    @Test
    fun `each piece keeps a little sound around it`() {
        assertEquals(listOf(4.7 to 6.3), join(20, 5.0 to 6.0))
        assertEquals("不超出开头和结尾", listOf(0.0 to 10.0), join(10, 0.1 to 9.9))
    }

    @Test
    fun `near pieces are joined and far ones are not`() {
        assertEquals(listOf(0.7 to 6.3), join(20, 1.0 to 2.0, 5.0 to 6.0))
        assertEquals("加上前后留的，正好隔 3 秒就不并", listOf(0.7 to 2.3, 5.3 to 7.3), join(20, 1.0 to 2.0, 5.6 to 7.0))
    }

    @Test
    fun `joined pieces never go over the limit and never overlap`() {
        val found = join(40, 1.0 to 8.0, 8.4 to 15.0, 15.2 to 20.0)
        assertEquals(listOf(0.7 to 15.3, 15.3 to 20.3), found)
        assertTrue(found.all { it.second - it.first <= 15.0 })
    }

    @Test
    fun `very short sounds are dropped`() = assertEquals(emptyList<Any>(), join(10, 1.0 to 1.2))

    @Test
    fun `long songs stay in order after the buffer wraps`() {
        val speech = (0 until 20).map { it * 30.0 + 5 to it * 30.0 + 15 }
        assertEquals(speech.map { it.first - 0.3 to it.second + 0.3 }.toString(), join(600, *speech.toTypedArray()).toString())
    }

    @Test
    fun `lines start a little earlier but not before the previous one`() {
        fun segment(text: String, at: Double) = AsrSegment(at, at + 1, listOf(AsrToken(text, at)))
        val lines = AsrText.lines(listOf(segment("一", 0.1), segment("二", 0.2), segment("三", 5.0)))
        assertEquals(listOf(0.0, 0.0, 4.75), lines.map { it.start })
        assertTrue(lines.zipWithNext().all { (a, b) -> a.end <= b.start })
    }
}
