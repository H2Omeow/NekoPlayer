package top.nekoh2o.player.recognize

import android.app.Application
import java.io.IOException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.yield
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** 每来读一次给十分之一秒的声音；[sound] 返回 null 是设备断开了。 */
private class FakeRecorder(private val sound: (Int) -> ShortArray?) : SoundRecorder {
    private var turn = 0
    @Volatile var closed = false
    override fun read() = sound(turn++)
    override fun close() { closed = true }
}

private val music = testSound(16000 * 20)
private fun playing(turn: Int) = (turn * 1600 % music.size).let { music.copyOfRange(it, it + 1600) }

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34], application = Application::class)
class SongListenerTest {
    private var recorder = FakeRecorder(::playing)
    private val lengths = mutableListOf<Int>()
    private val stored = mutableListOf<String>()
    private var hushed = 0
    private var resumed = 0

    /** [answers] 依次回答，用完以后一直重复最后一个；null 是连不上。 */
    private fun CoroutineScope.listener(vararg answers: Pair<Int, String>?, saved: String? = null, sound: (Int) -> ShortArray? = ::playing): SongListener {
        recorder = FakeRecorder(sound)
        lengths.clear()
        val waiting = answers.toMutableList()
        return SongListener(
            this,
            SongRecognizer { _, _, body ->
                lengths += Json.parseToJsonElement(body).jsonObject.getValue("signature").jsonObject.getValue("samplems").jsonPrimitive.content.toInt()
                (if (waiting.size > 1) waiting.removeAt(0) else waiting.first()) ?: throw IOException("x")
            },
            hush = { hushed++; { resumed++ } },
            load = { saved }, save = { stored += it },
            rest = { yield() }
        )
    }

    private suspend fun SongListener.hear(open: suspend () -> SoundRecorder? = { recorder }): ListenState {
        val done = CompletableDeferred<ListenState>()
        start(done::complete, open)
        return withTimeout(30_000) { done.await() }
    }

    private fun test(body: suspend CoroutineScope.() -> Unit) = runBlocking { body() }

    @Test
    fun `第一次没认出来就接着听，认出来马上停`() = test {
        val listener = listener(200 to NOTHING, 200 to answer())
        listener.choose(SoundSource.PHONE)
        val state = listener.hear()
        assertEquals(ListenStage.FOUND, state.stage)
        assertEquals("海边的夏天", state.song?.title)
        assertEquals(listOf(4000, 8000), lengths)
        assertTrue(recorder.closed)
        assertEquals("听手机放的声音不用让自己安静", 0, hushed)
        assertEquals(listOf("海边的夏天"), state.history.map { it.title })
        assertTrue(stored.last().contains("海边的夏天"))
        assertEquals(0f, listener.level)
    }

    @Test
    fun `三次都没有就说没认出来`() = test {
        val state = listener(200 to NOTHING).hear()
        assertEquals(ListenStage.MISSED, state.stage)
        assertEquals(listOf(4000, 8000, 12000), lengths)
        assertTrue(state.history.isEmpty())
        assertEquals("麦克风：先让自己安静，听完接着放", 1 to 1, hushed to resumed)
    }

    @Test
    fun `一直没有声音会停下来说明`() = test {
        var turns = 0
        val quiet = { _: Int -> turns++; ShortArray(1600) }
        val microphone = listener(200 to answer(), sound = quiet).hear()
        assertEquals(ListenStage.FAILED, microphone.stage)
        assertTrue(microphone.message, microphone.message.contains("麦克风"))
        assertEquals("等 10 秒", 100, turns)
        assertTrue(lengths.isEmpty() && recorder.closed)

        turns = 0
        val listener = listener(200 to answer(), sound = quiet)
        listener.choose(SoundSource.PHONE)
        val phone = listener.hear()
        assertTrue(phone.message, phone.message.contains("不让录"))
        assertEquals("要留出切到别的软件的时间", 600, turns)
    }

    @Test
    fun `放到一半停了，用听到的那些问最后一次`() = test {
        val state = listener(200 to NOTHING, sound = { if (it < 60) playing(it) else ShortArray(0) }).hear()
        assertEquals(ListenStage.MISSED, state.stage)
        assertEquals(listOf(4000, 6000), lengths)
    }

    @Test
    fun `断网一次还会接着试，问得太勤就不再问`() = test {
        assertEquals(ListenStage.FOUND, listener(null, 200 to answer()).hear().stage)

        val limited = listener(429 to "").hear()
        assertEquals(ListenStage.FAILED, limited.stage)
        assertTrue(limited.message, limited.message.contains("太频繁"))
        assertEquals(listOf(4000), lengths)

        val offline = listener(null).hear()
        assertTrue(offline.message, offline.message.contains("网络"))
        assertEquals(3, lengths.size)
    }

    @Test
    fun `打不开、录到一半断开都说清楚`() = test {
        val closed = listener(200 to answer()).hear { null }
        assertEquals(ListenStage.FAILED, closed.stage)
        assertTrue(closed.message, closed.message.contains("打不开麦克风"))
        assertEquals("没打开也要接着放", 1 to 1, hushed to resumed)

        val broken = listener(200 to answer(), sound = { if (it < 10) playing(it) else null }).hear()
        assertEquals(ListenStage.FAILED, broken.stage)
        assertTrue(broken.message, broken.message.contains("中断"))
    }

    @Test
    fun `中途停下：收好录音，接着放，不报结果`() = test {
        val opened = CompletableDeferred<Unit>()
        var reported = false
        val listener = listener(200 to answer(), sound = { ShortArray(1600) })
        listener.start({ reported = true }) { recorder.also { opened.complete(Unit) } }
        assertTrue(listener.state.busy)
        opened.await()
        listener.stop()
        assertEquals(ListenStage.IDLE, listener.state.stage)
        withTimeout(30_000) { while (resumed == 0) yield() }
        assertTrue(recorder.closed)
        assertFalse(reported)

        // 停下以后马上再来一次，不会和上一次的搅在一起
        recorder = FakeRecorder(::playing)
        listener.start({}) { recorder }
        assertEquals(ListenStage.FOUND, listener.hear().stage)
        assertEquals(hushed, resumed)
    }

    @Test
    fun `认出过的歌：同一首只留最新的，能删、能清空，下次打开还在`() = test {
        val first = listener(200 to answer())
        first.hear()
        recorder = FakeRecorder(::playing)
        assertEquals("再认出同一首不会多一条", 1, first.hear().history.size)
        first.choose(SoundSource.PHONE)

        val again = listener(200 to answer(title = "另一首"), saved = stored.last())
        assertEquals(SoundSource.PHONE, again.state.source)
        assertEquals(listOf("海边的夏天"), again.state.history.map { it.title })
        again.hear()
        assertEquals(listOf("另一首", "海边的夏天"), again.state.history.map { it.title })
        again.remove(again.state.history.last())
        assertEquals(listOf("另一首"), again.state.history.map { it.title })
        again.restore(emptyList())
        assertTrue(listener(200 to answer(), saved = stored.last()).state.history.isEmpty())
        assertTrue("存坏了当成没有", listener(200 to answer(), saved = "{坏了").state.history.isEmpty())
    }
}
