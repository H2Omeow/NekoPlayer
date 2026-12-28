package top.nekoh2o.player.audio

import android.os.SystemClock
import androidx.media3.common.C
import androidx.media3.common.Format
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackParameters
import androidx.media3.common.util.UnstableApi
import androidx.media3.exoplayer.audio.AudioSink
import androidx.media3.exoplayer.audio.ForwardingAudioSink
import java.nio.ByteBuffer

/**
 * 最近两三秒送去播放的声音，留给播放页的频谱看。
 *
 * 声音送进来的时刻比真正出声早（声卡那边有缓冲），所以每段都记着它在歌里的时间，看的人按「现在出声到哪」去取。
 * 播放线程写、界面线程读，不加锁：环比要读的长得多，读到的都是早就写完的部分。没人看时一点都不记。
 */
object SpectrumTap {
    private const val CAPACITY = 1 shl 17
    private const val STALE_MS = 1000L
    private val ring = ShortArray(CAPACITY)

    /** 有没有人在看。 */
    @Volatile var watched = false
        private set
    private var watchers = 0

    /** 开始看、不看了，成对地叫；都在界面线程。 */
    fun watch(on: Boolean) {
        watchers += if (on) 1 else -1
        watched = watchers > 0
    }

    // 写到哪里、那里是歌里的什么时间。两个数要配套，改之前之后各加一次版本，读的时候版本变了就重读
    @Volatile private var version = 0
    private var written = 0L
    private var writtenUs = 0L
    /** 声音的采样率；0 是这种声音读不了，-1 是还没放过。 */
    @Volatile var sampleRate = -1
        private set

    // 出声到哪了，播放线程每十几毫秒更新一次，中间按走过的时间推算
    @Volatile private var anchor = 0
    private var heardUs = 0L
    private var heardAt = 0L
    @Volatile private var speed = 1f
    @Volatile private var playing = false

    internal fun format(rate: Int) {
        if (rate != sampleRate) clear()
        sampleRate = rate
    }

    internal fun clear() {
        version++
        written = 0
        version++
    }

    internal fun playing(on: Boolean) {
        playing = on
    }

    internal fun speed(value: Float) {
        speed = value
    }

    internal fun heard(positionUs: Long, nowMs: Long = SystemClock.elapsedRealtime()) {
        anchor++
        heardUs = positionUs
        heardAt = nowMs
        anchor++
    }

    /** 记下一段声音；[buffer] 的位置不动。[startUs] 是第一个采样在歌里的时间。 */
    internal fun write(buffer: ByteBuffer, channels: Int, float: Boolean, startUs: Long) {
        val rate = sampleRate
        val frameBytes = channels * if (float) 4 else 2
        if (!watched || rate <= 0 || channels <= 0) return
        val frames = buffer.remaining() / frameBytes
        val from = buffer.position()
        var at = written
        for (frame in 0 until frames) {
            val offset = from + frame * frameBytes
            // 取左右两个声道的平均，更多声道也只看前两个
            val left = if (float) (buffer.getFloat(offset) * 32767f).toInt() else buffer.getShort(offset).toInt()
            val value = if (channels == 1) left else {
                val right = if (float) (buffer.getFloat(offset + 4) * 32767f).toInt() else buffer.getShort(offset + 2).toInt()
                (left + right) / 2
            }
            ring[(at and (CAPACITY - 1L)).toInt()] = value.coerceIn(-32768, 32767).toShort()
            at++
        }
        version++
        written = at
        writtenUs = startUs + frames * 1_000_000L / rate
        version++
    }

    /** 现在正在出声的那一小段，填满 [out]；没在放、还没有就是 false。 */
    fun read(out: ShortArray, nowMs: Long = SystemClock.elapsedRealtime()): Boolean {
        if (!playing) return false
        var end: Long
        var endUs: Long
        do {
            val seen = version
            end = written
            endUs = writtenUs
        } while (seen != version || (seen and 1) != 0)
        var positionUs: Long
        var since: Long
        do {
            val seen = anchor
            positionUs = heardUs
            since = nowMs - heardAt
        } while (seen != anchor || (seen and 1) != 0)
        // 播放线程很久没说话了，多半是停了
        if (since > STALE_MS) return false
        positionUs += (since.coerceAtLeast(0) * 1000 * speed).toLong()
        val last = end - (endUs - positionUs) * sampleRate / 1_000_000L
        val first = last - out.size
        if (last > end || first < 0 || first < end - CAPACITY * 3L / 4) return false
        for (index in out.indices) out[index] = ring[((first + index) and (CAPACITY - 1L)).toInt()]
        return true
    }
}

/** 包在真正的输出外面，把经过的声音抄一份给 [SpectrumTap]。声音本身原样往下送。 */
@UnstableApi
class SpectrumAudioSink(sink: AudioSink, private val tap: SpectrumTap = SpectrumTap) : ForwardingAudioSink(sink) {
    private var channels = 0
    private var float = false
    private var readable = false

    // 送不下时同一块会再送来一次，只记第一次
    private var lastBuffer: ByteBuffer? = null
    private var lastTimeUs = C.TIME_UNSET

    override fun configure(inputFormat: Format, specifiedBufferSize: Int, outputChannels: IntArray?) {
        float = inputFormat.pcmEncoding == C.ENCODING_PCM_FLOAT
        readable = inputFormat.sampleMimeType == MimeTypes.AUDIO_RAW && (float || inputFormat.pcmEncoding == C.ENCODING_PCM_16BIT)
        channels = inputFormat.channelCount
        tap.format(if (readable) inputFormat.sampleRate else 0)
        super.configure(inputFormat, specifiedBufferSize, outputChannels)
    }

    override fun handleBuffer(buffer: ByteBuffer, presentationTimeUs: Long, encodedAccessUnitCount: Int): Boolean {
        if (readable && tap.watched && (buffer !== lastBuffer || presentationTimeUs != lastTimeUs)) {
            tap.write(buffer, channels, float, presentationTimeUs)
            lastBuffer = buffer
            lastTimeUs = presentationTimeUs
        }
        val taken = super.handleBuffer(buffer, presentationTimeUs, encodedAccessUnitCount)
        if (taken) lastBuffer = null
        return taken
    }

    override fun getCurrentPositionUs(sourceEnded: Boolean): Long {
        val position = super.getCurrentPositionUs(sourceEnded)
        if (tap.watched && position != AudioSink.CURRENT_POSITION_NOT_SET) tap.heard(position)
        return position
    }

    override fun setPlaybackParameters(playbackParameters: PlaybackParameters) {
        tap.speed(playbackParameters.speed)
        super.setPlaybackParameters(playbackParameters)
    }

    override fun play() {
        tap.playing(true)
        super.play()
    }

    override fun pause() {
        tap.playing(false)
        super.pause()
    }

    override fun flush() {
        forget()
        super.flush()
    }

    override fun reset() {
        forget()
        tap.playing(false)
        super.reset()
    }

    private fun forget() {
        lastBuffer = null
        lastTimeUs = C.TIME_UNSET
        tap.clear()
    }
}
