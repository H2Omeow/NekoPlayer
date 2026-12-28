package top.nekoh2o.player.asr

import kotlin.math.PI
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.sin

/** 任意采样率的单声道声音 → 16 kHz，边来边转。高于 8 kHz 的先滤掉，不然会混进人声里。 */
internal class Resampler(private val from: Int) {
    private val ratio = from.toDouble() / RATE
    private val cutoff = minOf(1.0, RATE.toDouble() / from) * 0.95
    private val half = ceil(12 / cutoff).toInt()

    /** 每个输出点落在两个输入点之间的哪里，分成 [PHASES] 份，滤波系数先算好。 */
    private val table = Array(PHASES + 1) { phase ->
        val offset = phase.toDouble() / PHASES
        val weights = DoubleArray(half * 2) { index ->
            val x = index - (half - 1) - offset
            val window = 0.5 + 0.5 * cos(PI * x / half)
            val sinc = if (x == 0.0) cutoff else sin(PI * x * cutoff) / (PI * x)
            sinc * window.coerceAtLeast(0.0)
        }
        val sum = weights.sum()
        FloatArray(weights.size) { (weights[it] / sum).toFloat() }
    }

    private var kept = FloatArray(half)
    private var size = half
    /** [kept] 的第一个是整段声音的第几个；开头垫了半个窗口的静音。 */
    private var first = -half.toLong()
    private var produced = 0L

    /** 返回这次能算出来的。 */
    fun add(sound: FloatArray, count: Int = sound.size): FloatArray {
        if (from == RATE) return sound.copyOf(count)
        if (size + count > kept.size) kept = kept.copyOf(maxOf(kept.size * 2, size + count))
        System.arraycopy(sound, 0, kept, size, count)
        size += count
        val end = first + size
        val out = FloatArray((((end - half) / ratio).toLong() - produced + 2).coerceAtLeast(0).toInt())
        var made = 0
        while (made < out.size) {
            val at = produced * ratio
            val base = at.toLong()
            if (base + half >= end) break
            val weights = table[((at - base) * PHASES + 0.5).toInt()]
            val start = (base - half + 1 - first).toInt()
            var sum = 0f
            for (index in weights.indices) sum += kept[start + index] * weights[index]
            out[made++] = sum
            produced++
        }
        // 下一个输出点用不到的丢掉
        val drop = ((produced * ratio).toLong() - half + 1 - first).coerceIn(0, size.toLong()).toInt()
        System.arraycopy(kept, drop, kept, 0, size - drop)
        size -= drop
        first += drop
        return out.copyOf(made)
    }

    companion object {
        const val RATE = 16_000
        private const val PHASES = 256
    }
}
