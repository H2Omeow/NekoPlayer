package top.nekoh2o.player.audio

import androidx.media3.common.C
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.audio.AudioProcessingPipeline
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import com.google.common.collect.ImmutableList
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.model.AudioEffectEngine
import top.nekoh2o.player.data.model.AudioEffectSettings
import java.nio.ByteBuffer
import java.nio.ByteOrder

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class TempoProcessorTest {
    /** 不变速，只像真的那样扣着最后两帧，放完时才给。 */
    private class Backend : TempoBackend {
        val calls = mutableListOf<String>()
        private val samples = ArrayDeque<Short>()
        private var channels = 0
        private var drained = false
        override fun create(sampleRate: Int, channelCount: Int, speech: Boolean): Long {
            calls += "建 $sampleRate/$channelCount"
            channels = channelCount
            samples.clear()
            return 7
        }

        override fun setSpeed(handle: Long, speed: Double) { calls += "速度 $speed" }
        override fun push(handle: Long, buffer: ByteBuffer, offset: Int, frames: Int) {
            assertEquals(7, handle)
            assertTrue(buffer.isDirect)
            drained = false
            for (i in 0 until frames * channels) samples += buffer.order(ByteOrder.nativeOrder()).getShort(offset + i * 2)
        }

        override fun drain(handle: Long) { calls += "放完"; drained = true }
        override fun clear(handle: Long) { calls += "清空"; samples.clear(); drained = false }
        override fun available(handle: Long) = (samples.size / channels - if (drained) 0 else 2).coerceAtLeast(0)
        override fun pull(handle: Long, buffer: ByteBuffer, frames: Int) {
            for (i in 0 until frames * channels) buffer.order(ByteOrder.nativeOrder()).putShort(i * 2, samples.removeFirst())
        }

        override fun release(handle: Long) { calls += "扔掉" }
    }

    /** 真的那个也会数建了几次，这里只管数。 */
    private class Effects : NativeEffectBackend {
        var created = 0
        var released = 0
        override fun create(sampleRate: Int, channelCount: Int): Long = (++created).toLong()
        override fun configure(handle: Long, settings: AudioEffectSettings) {}
        override fun process(handle: Long, buffer: ByteBuffer, sampleCount: Int) {}
        override fun reset(handle: Long) {}
        override fun release(handle: Long) { released++ }
    }

    private val backend = Backend()
    private val effects = Effects()
    private val native = NativeAudioProcessor(effects) {}.apply { applySettings(AudioEffectSettings(engine = AudioEffectEngine.NATIVE_CPP)) }
    private val chain = TempoChain(TempoProcessor(speech = false, backend), native)
    private val pipeline = AudioProcessingPipeline(ImmutableList.copyOf(chain.audioProcessors))

    private fun open(rate: Int = 44_100, channels: Int = 2) {
        pipeline.configure(AudioFormat(rate, channels, C.ENCODING_PCM_16BIT))
        chain.applyPlaybackParameters(PlaybackParameters.DEFAULT)
        pipeline.flush()
    }

    private fun input(values: IntRange, direct: Boolean = true): ByteBuffer {
        val size = values.count() * 2
        return (if (direct) ByteBuffer.allocateDirect(size) else ByteBuffer.allocate(size)).order(ByteOrder.nativeOrder())
            .apply { values.forEach { putShort(it.toShort()) }; flip() }
    }

    private fun take(): List<Int> = buildList {
        while (true) {
            val buffer = pipeline.output
            if (!buffer.hasRemaining()) break
            while (buffer.hasRemaining()) add(buffer.short.toInt())
        }
    }

    private fun send(values: IntRange, direct: Boolean = true): List<Int> {
        val buffer = input(values, direct)
        return buildList {
            while (buffer.hasRemaining()) {
                val before = buffer.remaining()
                pipeline.queueInput(buffer)
                val out = take()
                addAll(out)
                assertTrue("卡住了", buffer.remaining() < before || out.isNotEmpty())
            }
        }
    }

    /** 像 DefaultAudioSink 那样：先放完，再定倍速，再 flush。 */
    private fun change(speed: Float): List<Int> {
        pipeline.queueEndOfStream()
        val rest = take()
        assertTrue(pipeline.isEnded)
        chain.applyPlaybackParameters(PlaybackParameters(speed))
        pipeline.flush()
        return rest
    }

    @Test fun changingTheSpeedLosesNothingAndKeepsBothEngines() {
        open()
        val heard = mutableListOf<Int>()
        heard += send(1..12)
        assertEquals((1..8).toList(), heard)
        backend.calls.clear()
        heard += change(2f)
        assertEquals((1..12).toList(), heard)
        heard += send(13..40, direct = false)
        heard += change(1f)
        assertEquals((1..40).toList(), heard)
        assertEquals(listOf("放完", "速度 2.0", "放完", "速度 1.0"), backend.calls)
        assertEquals(1, effects.created)
        assertEquals(0, effects.released)
    }

    @Test fun seekingForgetsWhatWasThere() {
        open()
        send(1..12)
        backend.calls.clear()
        pipeline.flush()
        assertEquals(listOf("清空", "速度 1.0"), backend.calls)
        assertEquals(1, effects.released)
        assertEquals((100..107).toList(), send(100..111))
        assertEquals(2, effects.created)
    }

    @Test fun anotherSongAfterTheEndStartsAfresh() {
        open()
        send(1..12)
        pipeline.queueEndOfStream()
        take()
        backend.calls.clear()
        pipeline.flush() // 播放器先清空，拿到新的声音时再定一次倍速
        chain.applyPlaybackParameters(PlaybackParameters.DEFAULT)
        pipeline.flush()
        assertTrue("清空" in backend.calls)
        assertEquals(1, effects.released)
    }

    @Test fun anotherFormatGetsItsOwnEngines() {
        open()
        send(1..12)
        backend.calls.clear()
        pipeline.configure(AudioFormat(48_000, 1, C.ENCODING_PCM_16BIT))
        assertEquals((9..12).toList(), change(1.5f))
        assertEquals((1..8).toList(), send(1..10))
        assertEquals(listOf("放完", "扔掉", "建 48000/1", "速度 1.5"), backend.calls)
        assertEquals(2, effects.created)
        pipeline.reset()
        assertEquals("扔掉", backend.calls.last())
        assertEquals(2, effects.released)
    }

    @Test fun positionsFollowTheSpeed() {
        assertEquals(PlaybackParameters(1.5f), chain.applyPlaybackParameters(PlaybackParameters(1.5f, 1.2f)))
        assertEquals(1_500_000, chain.getMediaDuration(1_000_000))
        assertEquals(0, chain.skippedOutputFrameCount)
        assertFalse(chain.applySkipSilenceEnabled(true))
    }
}
