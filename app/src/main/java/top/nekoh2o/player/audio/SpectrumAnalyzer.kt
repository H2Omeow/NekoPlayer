package top.nekoh2o.player.audio

import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.ln
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

/** 频谱分成多少段。段数固定，画多少条由外面在这些段之间取。 */
const val SPECTRUM_BANDS = 64

/** 一小段声音里高低音各有多响。桌面端的 spectrum_analyzer.dart 是同一套算法，两边用同一份测试数据核对，改一边要一起改。 */
class SpectrumAnalyzer(private val sampleRate: Int) {
    /** 一次要多少个采样，约 43 毫秒。 */
    val size = when {
        sampleRate > 96000 -> 8192
        sampleRate > 48000 -> 4096
        sampleRate > 32000 -> 2048
        else -> 1024
    }
    private val window = DoubleArray(size) { 0.5 - 0.5 * cos(2 * PI * it / size) }
    private val cosines = DoubleArray(size / 2) { cos(2 * PI * it / size) }
    private val sines = DoubleArray(size / 2) { -sin(2 * PI * it / size) }
    private val order = IntArray(size) { Integer.reverse(it) ushr (32 - Integer.numberOfTrailingZeros(size)) }
    private val real = DoubleArray(size)
    private val imaginary = DoubleArray(size)
    private val loudness = DoubleArray(size / 2)

    /** [samples] 是单声道，正好 [size] 个；结果写进 [out]，每段 0 到 1。 */
    fun analyze(samples: ShortArray, out: DoubleArray) {
        for (index in 0 until size) {
            val from = order[index]
            real[index] = samples[from] / 32768.0 * window[from]
            imaginary[index] = 0.0
        }
        var half = 1
        while (half < size) {
            val stride = size / (half * 2)
            var start = 0
            while (start < size) {
                for (offset in 0 until half) {
                    val a = start + offset
                    val b = a + half
                    val c = cosines[offset * stride]
                    val s = sines[offset * stride]
                    val re = real[b] * c - imaginary[b] * s
                    val im = real[b] * s + imaginary[b] * c
                    real[b] = real[a] - re
                    imaginary[b] = imaginary[a] - im
                    real[a] += re
                    imaginary[a] += im
                }
                start += half * 2
            }
            half *= 2
        }
        val bins = size / 2
        // 满音量的正弦波正好是 1
        for (bin in 0 until bins) loudness[bin] = sqrt(real[bin] * real[bin] + imaginary[bin] * imaginary[bin]) * 4 / size
        val width = sampleRate.toDouble() / size
        for (band in 0 until SPECTRUM_BANDS) {
            val low = EDGES[band]
            val high = EDGES[band + 1]
            val middle = sqrt(low * high)
            val at = middle / width
            if (at >= bins - 1) {
                out[band] = 0.0
                continue
            }
            // 低音那几段比一格还窄，在两格之间取
            val whole = at.toInt()
            var peak = loudness[whole] + (loudness[whole + 1] - loudness[whole]) * (at - whole)
            var bin = ceil(low / width).toInt()
            while (bin * width < high && bin < bins) {
                if (loudness[bin] > peak) peak = loudness[bin]
                bin++
            }
            // 音乐里音越高越弱，每高八度补 3 分贝，高音才看得见
            val decibels = 20 * log10(peak + 1e-9) + 3 * ln(middle / 1000) / ln(2.0)
            out[band] = ((decibels + 66) / 60).coerceIn(0.0, 1.0)
        }
    }

    companion object {
        private const val LOWEST = 40.0
        private const val HIGHEST = 12000.0

        /** 每一段从多少赫兹开始；低音分得细，高音分得粗，和耳朵听到的差不多。 */
        val EDGES = DoubleArray(SPECTRUM_BANDS + 1) { LOWEST * (HIGHEST / LOWEST).pow(it / SPECTRUM_BANDS.toDouble()) }
    }
}
