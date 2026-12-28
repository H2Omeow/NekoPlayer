package top.nekoh2o.player.asr

import android.content.Context
import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import android.os.Build
import androidx.annotation.RequiresApi
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** 解码一个音频（或视频里的声音），变成 16 kHz 单声道，一点点交出去。 */
@RequiresApi(21)
internal object SoundDecoder {
    private const val WAIT_US = 10_000L
    /** 解码器这么多次都没动静，就是卡死了。 */
    private const val MAX_IDLE = 1_000

    /** [sink] 收到声音和进度（0～1，不知道总长时是 null）。[stopped] 变成 true 就停下。 */
    fun decode(context: Context, uri: Uri, stopped: () -> Boolean, sink: (FloatArray, Float?) -> Unit) {
        val extractor = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            extractor.setDataSource(context, uri, null)
            val track = (0 until extractor.trackCount).firstOrNull {
                extractor.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: throw IOException("里面没有声音")
            extractor.selectTrack(track)
            val format = extractor.getTrackFormat(track)
            val duration = if (format.containsKey(MediaFormat.KEY_DURATION)) format.getLong(MediaFormat.KEY_DURATION) else 0
            try {
                codec = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
                codec.configure(format, null, null, 0)
                codec.start()
            } catch (e: IllegalArgumentException) {
                throw IOException("系统解不了这种声音", e)
            } catch (e: IllegalStateException) {
                throw IOException("系统解不了这种声音", e)
            }
            pump(extractor, codec, format, duration, stopped, sink)
        } finally {
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            extractor.release()
        }
    }

    private fun pump(
        extractor: MediaExtractor, codec: MediaCodec, source: MediaFormat, durationUs: Long,
        stopped: () -> Boolean, sink: (FloatArray, Float?) -> Unit
    ) {
        val info = MediaCodec.BufferInfo()
        var layout = Layout.of(source)
        var resampler = Resampler(layout.rate)
        var sent = false
        var idle = 0
        while (!stopped()) {
            if (!sent) {
                val index = codec.dequeueInputBuffer(WAIT_US)
                if (index >= 0) {
                    val size = extractor.readSampleData(codec.getInputBuffer(index)!!, 0)
                    if (size < 0) {
                        sent = true
                        codec.queueInputBuffer(index, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                    } else {
                        codec.queueInputBuffer(index, 0, size, extractor.sampleTime.coerceAtLeast(0), 0)
                        extractor.advance()
                    }
                    idle = 0
                }
            }
            val index = codec.dequeueOutputBuffer(info, WAIT_US)
            if (index == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                val next = Layout.of(codec.outputFormat)
                if (next.rate != layout.rate) resampler = Resampler(next.rate)
                layout = next
            } else if (index >= 0) {
                idle = 0
                if (info.size > 0) {
                    val buffer = codec.getOutputBuffer(index)!!
                    buffer.position(info.offset).limit(info.offset + info.size)
                    val sound = resampler.add(layout.mono(buffer))
                    sink(sound, if (durationUs > 0) (info.presentationTimeUs.toFloat() / durationUs).coerceIn(0f, 1f) else null)
                }
                codec.releaseOutputBuffer(index, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
            } else if (++idle > MAX_IDLE) throw IOException("解码器没有反应")
        }
    }

    /** 解出来的声音是怎么排的。 */
    internal class Layout(val rate: Int, private val channels: Int, private val float: Boolean) {
        /** 几个声道平均成一个。 */
        fun mono(buffer: ByteBuffer): FloatArray {
            buffer.order(ByteOrder.nativeOrder())
            if (float) {
                val sound = buffer.asFloatBuffer()
                return FloatArray(sound.remaining() / channels) { at ->
                    var sum = 0f
                    for (channel in 0 until channels) sum += sound.get(at * channels + channel)
                    sum / channels
                }
            }
            val sound = buffer.asShortBuffer()
            return FloatArray(sound.remaining() / channels) { at ->
                var sum = 0f
                for (channel in 0 until channels) sum += sound.get(at * channels + channel)
                sum / channels / 32768f
            }
        }

        companion object {
            fun of(format: MediaFormat) = Layout(
                format.getInteger(MediaFormat.KEY_SAMPLE_RATE),
                format.getInteger(MediaFormat.KEY_CHANNEL_COUNT).coerceAtLeast(1),
                Build.VERSION.SDK_INT >= 24 && format.containsKey(MediaFormat.KEY_PCM_ENCODING) &&
                    format.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
            )
        }
    }
}
