package top.nekoh2o.player.audio

import android.content.Context
import android.util.Log
import androidx.media3.common.C
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import androidx.media3.common.audio.AudioProcessorChain
import androidx.media3.common.util.UnstableApi
import androidx.media3.common.util.Util
import androidx.media3.exoplayer.DefaultRenderersFactory
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.DefaultAudioSink
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** 变速的实现，见 time-stretch.h；一个实例只在播放线程用。 */
internal interface TempoBackend {
    fun create(sampleRate: Int, channelCount: Int, speech: Boolean): Long
    fun setSpeed(handle: Long, speed: Double)
    fun push(handle: Long, buffer: ByteBuffer, offset: Int, frames: Int)
    fun drain(handle: Long)
    fun clear(handle: Long)
    fun available(handle: Long): Int
    fun pull(handle: Long, buffer: ByteBuffer, frames: Int)
    fun release(handle: Long)
}

internal object JniTempoBackend : TempoBackend {
    /** 有的系统上原生库加载不了。 */
    val usable: Boolean by lazy {
        try {
            release(create(44_100, 2, speech = false))
            true
        } catch (error: LinkageError) {
            Log.e("TempoProcessor", "变速组件不可用，改用系统播放器自带的", error)
            false
        }
    }

    override fun create(sampleRate: Int, channelCount: Int, speech: Boolean) =
        NativeAudioEffectsController.tempoCreate(sampleRate, channelCount, speech)

    override fun setSpeed(handle: Long, speed: Double) = NativeAudioEffectsController.tempoSpeed(handle, speed)
    override fun push(handle: Long, buffer: ByteBuffer, offset: Int, frames: Int) =
        NativeAudioEffectsController.tempoPush(handle, buffer, offset, frames)

    override fun drain(handle: Long) = NativeAudioEffectsController.tempoDrain(handle)
    override fun clear(handle: Long) = NativeAudioEffectsController.tempoClear(handle)
    override fun available(handle: Long) = NativeAudioEffectsController.tempoAvailable(handle)
    override fun pull(handle: Long, buffer: ByteBuffer, frames: Int) = NativeAudioEffectsController.tempoPull(handle, buffer, frames)
    override fun release(handle: Long) = NativeAudioEffectsController.tempoRelease(handle)
}

/** 变速不变调；原速时一个采样都不改。[speech]：以说话为主（视频），快放时先保证字听得清。 */
@UnstableApi
internal class TempoProcessor(private val speech: Boolean, private val backend: TempoBackend = JniTempoBackend) : SeamlessProcessor() {
    /** 下一次 flush 起生效。 */
    var speed = 1f

    private var handle = 0L
    private var format = AudioFormat.NOT_SET
    private var copy: ByteBuffer = AudioProcessor.EMPTY_BUFFER

    override fun onConfigure(inputAudioFormat: AudioFormat): AudioFormat =
        if (inputAudioFormat.encoding == C.ENCODING_PCM_16BIT) inputAudioFormat else AudioFormat.NOT_SET

    override fun queueInput(inputBuffer: ByteBuffer) {
        if (!inputBuffer.hasRemaining() || hasPendingOutput()) return
        if (handle == 0L) {
            handle = backend.create(inputAudioFormat.sampleRate, inputAudioFormat.channelCount, speech)
            backend.setSpeed(handle, speed.toDouble())
            format = inputAudioFormat
        }
        val frames = inputBuffer.remaining() / inputAudioFormat.bytesPerFrame
        if (inputBuffer.isDirect) {
            backend.push(handle, inputBuffer, inputBuffer.position(), frames)
            inputBuffer.position(inputBuffer.limit())
        } else {
            if (copy.capacity() < inputBuffer.remaining()) {
                copy = ByteBuffer.allocateDirect(inputBuffer.remaining()).order(ByteOrder.nativeOrder())
            }
            copy.clear()
            copy.put(inputBuffer)
            backend.push(handle, copy, 0, frames)
        }
        collect()
    }

    override fun getOutput(): ByteBuffer {
        if (!hasPendingOutput()) collect()
        return super.getOutput()
    }

    override fun isEnded(): Boolean = super.isEnded() && left() == 0

    private fun left(): Int = if (handle == 0L) 0 else backend.available(handle)

    private fun collect() {
        val frames = left()
        if (frames == 0) return
        val bytes = frames * format.bytesPerFrame
        val output = replaceOutputBuffer(bytes)
        backend.pull(handle, output, frames)
        output.limit(bytes)
    }

    override fun onDrain() {
        if (handle != 0L) backend.drain(handle)
    }

    override fun onRestart(continuing: Boolean) {
        if (handle == 0L) return
        if (format != inputAudioFormat) {
            release()
            return
        }
        if (!continuing) backend.clear(handle)
        backend.setSpeed(handle, speed.toDouble())
    }

    override fun onReset() {
        release()
        speed = 1f
        copy = AudioProcessor.EMPTY_BUFFER
    }

    private fun release() {
        if (handle != 0L) backend.release(handle)
        handle = 0L
        format = AudioFormat.NOT_SET
    }
}

/** 先变速再加音效：混响不会被拉长，2 倍速时音效也只用算一半。 */
@UnstableApi
internal class TempoChain(private val tempo: TempoProcessor, vararg effects: AudioProcessor) : AudioProcessorChain {
    private val processors = arrayOf(tempo, *effects)

    override fun getAudioProcessors(): Array<AudioProcessor> = processors

    override fun applyPlaybackParameters(playbackParameters: PlaybackParameters): PlaybackParameters {
        for (processor in processors) (processor as? SeamlessProcessor)?.beforeFlush()
        tempo.speed = playbackParameters.speed
        return PlaybackParameters(playbackParameters.speed)
    }

    override fun applySkipSilenceEnabled(skipSilenceEnabled: Boolean) = false
    override fun getMediaDuration(playoutDuration: Long) = Util.getMediaDurationForPlayoutDuration(playoutDuration, tempo.speed)
    override fun getSkippedOutputFrameCount() = 0L
}

/** 出声的那一头：变速用自己的算法，[effects] 接在后面。[speech] 见 [TempoProcessor]。 */
@UnstableApi
fun audioSink(context: Context, speech: Boolean, vararg effects: AudioProcessor): AudioSink {
    val builder = DefaultAudioSink.Builder(context)
    return (if (JniTempoBackend.usable) builder.setAudioProcessorChain(TempoChain(TempoProcessor(speech), *effects))
    else builder.setAudioProcessors(effects)).build()
}

/** 放视频的播放器用这个，换倍速才不会有电音。 */
@UnstableApi
class TempoRenderersFactory(context: Context) : DefaultRenderersFactory(context) {
    override fun buildAudioSink(context: Context, enableFloatOutput: Boolean, enableAudioTrackPlaybackParams: Boolean): AudioSink =
        audioSink(context, speech = true)
}
