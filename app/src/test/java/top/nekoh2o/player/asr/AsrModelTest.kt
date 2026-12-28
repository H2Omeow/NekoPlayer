package top.nekoh2o.player.asr

import android.app.Application
import android.app.ApplicationExitInfo
import android.content.Context
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** 借时间的几组和桌面端 `asr_models_test.dart` 是同样的。 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, application = Application::class, sdk = [34])
class AsrModelTest {
    // 「海风吹过旧码头」从第 10 秒起一秒一个字
    private val heard = AsrBorrow.heard(listOf(said(10.0, 17.0, "海风吹过旧码头", 10.0, 1.0)))

    private fun said(start: Double, end: Double, text: String, from: Double, step: Double) =
        AsrSegment(start, end, text.mapIndexed { index, char -> AsrToken(char.toString(), from + index * step) })

    private fun borrow(start: Double, end: Double, text: String, heard: List<HeardChar> = this.heard) =
        AsrBorrow.times(AsrSegment(start, end, listOf(AsrToken(text, start))), heard).tokens

    private fun assertTimes(expected: List<Double>, tokens: List<AsrToken>) {
        assertEquals(expected.size, tokens.size)
        expected.zip(tokens).forEach { (time, token) -> assertEquals(token.text, time, token.start, 0.001) }
    }

    @Test
    fun `same characters lend their time and marks follow the character before`() {
        val tokens = borrow(9.5, 17.5, "海风催着旧码头。")
        assertEquals(listOf("海", "风", "催", "着", "旧", "码", "头", "。"), tokens.map { it.text })
        assertTimes(listOf(10.0, 11.0, 12.0, 13.0, 14.0, 15.0, 16.0, 16.0), tokens)
    }

    @Test
    fun `extra characters at both ends stay inside the segment`() {
        val times = borrow(9.5, 17.0, "啊啊海风吹过旧码头呀呀呀呀").map { it.start }
        assertEquals(listOf(9.5, 9.75, 10.0), times.take(3))
        assertTrue(times.last() <= 17.0)
        assertEquals(times.sorted(), times)
    }

    @Test
    fun `nothing in common spreads evenly and no letters gives nothing`() {
        assertTimes(listOf(100.0, 101.0, 102.0, 103.0), borrow(100.0, 104.0, "完全不同"))
        assertTrue(borrow(100.0, 104.0, "……").isEmpty())
    }

    @Test
    fun `repeated lines match one by one`() {
        val twice = AsrBorrow.heard(listOf(said(0.0, 4.0, "你好吗", 0.0, 1.0), said(5.0, 9.0, "你好吗", 5.0, 1.0)))
        assertTimes(listOf(0.0, 1.0, 2.0, 5.0, 6.0, 7.0), borrow(0.0, 9.0, "你好吗你好吗", twice))
    }

    @Test
    fun `words are kept whole`() {
        val words = listOf(" I" to 0.0, " don" to 0.5, "'" to 0.6, "t" to 0.7, " know" to 1.0).map { (text, at) -> AsrToken(text, at) }
        val segment = AsrBorrow.times(
            AsrSegment(0.0, 5.0, listOf(AsrToken("I don't know, 3.5", 0.0))), AsrBorrow.heard(listOf(AsrSegment(0.0, 5.0, words)))
        )
        assertEquals(listOf(" I", " don't", " know", ",", " 3", ".", "5"), segment.tokens.map { it.text })
        assertTimes(listOf(0.0, 0.5, 1.0), segment.tokens.take(3))
        assertEquals(listOf("I don't know", "3.5"), AsrText.lines(listOf(segment)).map { it.text })
    }

    @Test
    fun `videos use the standard model and lyrics the most accurate one until chosen`() {
        val saved = RuntimeEnvironment.getApplication().getSharedPreferences("asr-test", Context.MODE_PRIVATE)
        val all = AsrModel.entries
        fun pick(ready: List<AsrModel>, video: Boolean) = AsrChoice.pick(ready, AsrChoice(saved).chosen.value, video)
        assertEquals(AsrModel.SENSE, pick(emptyList(), video = false))
        assertEquals(AsrModel.SENSE, pick(all, video = true))
        assertEquals(AsrModel.NANO, pick(all, video = false))
        assertEquals(AsrModel.QWEN, pick(listOf(AsrModel.SENSE, AsrModel.QWEN), video = false))
        AsrChoice(saved).choose(AsrModel.QWEN, video = true)
        AsrChoice(saved).choose(AsrModel.SENSE, video = false)
        assertEquals(AsrModel.QWEN, pick(all, video = true))
        assertEquals(AsrModel.SENSE, pick(all, video = false))
        assertEquals("删掉了先用别的", AsrModel.SENSE, pick(listOf(AsrModel.SENSE, AsrModel.NANO), video = true))
    }

    @Test
    fun `a request survives the trip to the other process`() {
        val request = AsrRequest(
            "歌", "https://a/b", mapOf("Referer" to "c"), "/d/e.lrc", AsrFiles(listOf("/x/1.so", "/x/2.so"), "/x", AsrModel.NANO, "/y")
        )
        assertEquals(request, AsrRequest.of(request.toBundle()))
    }

    @Test
    fun `only a crash is not blamed on memory`() {
        assertEquals(AsrOutcome.FAILED, AsrClient.outcomeOf(ApplicationExitInfo.REASON_CRASH_NATIVE))
        assertEquals(AsrOutcome.NO_MEMORY, AsrClient.outcomeOf(ApplicationExitInfo.REASON_LOW_MEMORY))
        assertEquals(AsrOutcome.NO_MEMORY, AsrClient.outcomeOf(ApplicationExitInfo.REASON_SIGNALED))
    }
}
