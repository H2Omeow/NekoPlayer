package top.nekoh2o.player.recognize

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.zip.CRC32
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.sin
import okio.ByteString.Companion.toByteString

/**
 * 把声音变成 Shazam 认得的声纹：只留下每一小段里最突出的那些音，原来的声音还原不出来。
 *
 * 桌面的 song_fingerprint.dart 是同一套算法，两边用同一份测试数据核对，改一边要一起改。
 */
internal class SongFingerprint {
    private class Peak(val frame: Int, val strength: Int, val pitch: Int)

    private val recent = ShortArray(SIZE)
    private val real = DoubleArray(SIZE)
    private val imaginary = DoubleArray(SIZE)
    private val power = Array(64) { DoubleArray(BINS) }
    private val spread = Array(128) { DoubleArray(BINS) }
    private val peaks = Array(4) { ArrayList<Peak>() }
    private var samples = 0
    private var frames = 0

    /** 已经收了多少毫秒。 */
    val milliseconds: Int get() = (samples * 1000L / SAMPLE_RATE).toInt()

    val peakCount: Int get() = peaks.sumOf { it.size }

    fun add(sound: ShortArray, from: Int = 0, to: Int = sound.size) {
        for (index in from until to) {
            recent[samples and (SIZE - 1)] = sound[index]
            samples++
            if (samples % STEP == 0) frame()
        }
    }

    private fun frame() {
        for (index in 0 until SIZE) {
            val from = ORDER[index]
            real[index] = recent[(samples + from) and (SIZE - 1)] * WINDOW[from]
            imaginary[index] = 0.0
        }
        transform()
        val power = power[frames and 63]
        for (bin in 0 until BINS) {
            power[bin] = max(1e-10, (real[bin] * real[bin] + imaginary[bin] * imaginary[bin]) / (1 shl 17))
        }
        // 往低音方向抹两格，再往前抹几帧，后面只有比周围都响的才算峰
        val spreading = spread[frames and 127]
        val one = spread[(frames - 1) and 127]
        val three = spread[(frames - 3) and 127]
        val six = spread[(frames - 6) and 127]
        for (bin in 0 until BINS) {
            var top = power[bin]
            if (bin + 2 < BINS) top = max(top, max(power[bin + 1], power[bin + 2]))
            spreading[bin] = top
            if (one[bin] > top) top = one[bin] else one[bin] = top
            if (three[bin] > top) top = three[bin] else three[bin] = top
            if (six[bin] <= top) six[bin] = top
        }
        frames++
        if (frames > BEHIND) findPeaks()
    }

    private fun transform() {
        var half = 1
        while (half < SIZE) {
            val stride = SIZE / (half * 2)
            var start = 0
            while (start < SIZE) {
                for (offset in 0 until half) {
                    val a = start + offset
                    val b = a + half
                    val c = COS[offset * stride]
                    val s = SIN[offset * stride]
                    val r = real[b] * c - imaginary[b] * s
                    val i = real[b] * s + imaginary[b] * c
                    real[b] = real[a] - r
                    imaginary[b] = imaginary[a] - i
                    real[a] += r
                    imaginary[a] += i
                }
                start += half * 2
            }
            half *= 2
        }
    }

    private fun findPeaks() {
        val newest = frames - 1
        val frame = newest - BEHIND
        val power = power[frame and 63]
        val middle = newest - COMPARE
        val around = spread[middle and 127]
        for (bin in 10 until 1015) {
            val value = power[bin]
            if (value < 1.0 / 64 || value < around[bin - 1] || anyHigher(value, bin, middle, around)) continue
            val strength = strength(value)
            val left = strength(power[bin - 1])
            val right = strength(power[bin + 1])
            val curve = strength * 2 - left - right
            val pitch = bin * 64 + if (curve > 0) ((right - left) * 32 / curve).toInt() else 0
            val hertz = pitch * (SAMPLE_RATE / 2.0) / 1024 / 64
            if (hertz < 250 || hertz > 5500) continue
            val band = when {
                hertz < 520 -> 0
                hertz < 1450 -> 1
                hertz < 3500 -> 2
                else -> 3
            }
            peaks[band].add(Peak(frame, strength.toInt().coerceIn(0, 65535), pitch))
        }
    }

    private fun anyHigher(value: Double, bin: Int, middle: Int, around: DoubleArray): Boolean {
        for (away in NEAR_PITCH) if (around[bin - 1 - away] >= value || around[bin - 1 + away] >= value) return true
        for (away in NEAR_TIME) {
            if (spread[(middle - away) and 127][bin - 1] >= value || spread[(middle + away) and 127][bin - 1] >= value) return true
        }
        return false
    }

    private fun strength(power: Double) = max(ln(power), 1.0 / 64) * 1477.3 + 6144

    /** 到目前为止的声纹。 */
    fun encode(): ByteArray {
        val body = ByteArrayOutputStream()
        peaks.forEachIndexed { band, found ->
            if (found.isEmpty()) return@forEachIndexed
            val data = ByteArrayOutputStream()
            var last = 0
            for (peak in found) {
                if (peak.frame - last >= 255) {
                    data.write(0xFF)
                    data.write(words(peak.frame))
                    last = peak.frame
                }
                data.write(peak.frame - last)
                data.write(peak.strength)
                data.write(peak.strength shr 8)
                data.write(peak.pitch)
                data.write(peak.pitch shr 8)
                last = peak.frame
            }
            body.write(words(0x60030040 + band, data.size()))
            body.write(data.toByteArray())
            repeat(-data.size() and 3) { body.write(0) }
        }
        val length = body.size() + 8
        val result = words(
            0xCAFE2580.toInt(), 0, length, 0x94119C00.toInt(), 0, 0, 0, 3 shl 27, 0, 0,
            samples + SAMPLE_RATE * 24 / 100, 0x007C0000, 0x40000000, length
        ) + body.toByteArray()
        val check = CRC32().apply { update(result, 8, result.size - 8) }.value.toInt()
        ByteBuffer.wrap(result).order(ByteOrder.LITTLE_ENDIAN).putInt(4, check)
        return result
    }

    val uri: String get() = "data:audio/vnd.shazam.sig;base64," + encode().toByteString().base64()

    private fun words(vararg values: Int): ByteArray =
        ByteBuffer.allocate(values.size * 4).order(ByteOrder.LITTLE_ENDIAN).apply { values.forEach(::putInt) }.array()

    companion object {
        /** 只收单声道、每秒 16000 个采样的声音。 */
        const val SAMPLE_RATE = 16000

        private const val BITS = 11
        private const val SIZE = 1 shl BITS
        private const val STEP = 128
        private const val BINS = SIZE / 2 + 1

        /** 找峰要往回看多少帧：先看 45 帧前的，和它前后几十帧比。 */
        private const val BEHIND = 45
        private const val COMPARE = 48
        private val NEAR_PITCH = intArrayOf(2, 3, 6, 9)
        private val NEAR_TIME = intArrayOf(4, 7, 14, 21, 28, 35, 42)

        private val WINDOW = DoubleArray(SIZE) { sin(PI * (it + 1) / (SIZE + 1)).let { wave -> wave * wave } }
        private val COS = DoubleArray(SIZE / 2) { cos(2 * PI * it / SIZE) }
        private val SIN = DoubleArray(SIZE / 2) { -sin(2 * PI * it / SIZE) }
        private val ORDER = IntArray(SIZE) { Integer.reverse(it) ushr (32 - BITS) }
    }
}
