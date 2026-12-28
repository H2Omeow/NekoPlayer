package top.nekoh2o.player.audio

import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/**
 * 让频谱动得好看：升得快、落得慢，鼓点单独算，音量小的歌也撑得起来。
 * 按真实时间算，60Hz 和 144Hz 的屏幕上快慢一样。桌面端的 spectrum_motion.dart 是同一套算法。
 */
class SpectrumMotion {
    val levels = DoubleArray(SPECTRUM_BANDS)
    val peaks = DoubleArray(SPECTRUM_BANDS)
    private val hold = DoubleArray(SPECTRUM_BANDS)
    private val target = DoubleArray(SPECTRUM_BANDS)

    /** 这首歌现在大概有多响，用来把小声的歌放大一些。 */
    var loudness = 0.7
        private set

    /** 鼓点，0 到 1，敲一下就跳起来再落下。 */
    var pulse = 0.0
        private set
    private var bass = 0.0

    /** 转了多少，弧度。 */
    var rotation = 0.0

    /** 全都落下来了，不用再画。 */
    val resting: Boolean
        get() {
            if (pulse >= 0.004) return false
            for (band in 0 until SPECTRUM_BANDS) if (levels[band] >= 0.004 || peaks[band] >= 0.004) return false
            return true
        }

    fun reset() {
        levels.fill(0.0)
        peaks.fill(0.0)
        pulse = 0.0
        bass = 0.0
    }

    /** 往前走 [seconds] 秒。[bands] 是现在的声音，没有声音（暂停）是 null；[smooth] 0 到 1，越大越柔和。 */
    fun step(bands: DoubleArray?, seconds: Double, smooth: Double) {
        val elapsed = seconds.coerceIn(0.0, 0.1)
        if (bands == null) {
            target.fill(0.0)
            bass *= exp(-elapsed / 0.35)
        } else {
            var loudest = 0.0
            for (band in bands) if (band > loudest) loudest = band
            loudness += (loudest - loudness) * (1 - exp(-elapsed / if (loudest > loudness) 0.3 else 6.0))
            val gain = 0.95 / max(loudness, 0.45)
            var now = 0.0
            for (band in 0 until BASS_BANDS) now += bands[band] * gain
            now /= BASS_BANDS
            // 比刚才的平均响出一截才算一下鼓点
            pulse = max(pulse, ((now - bass) * 4 - 0.12).coerceIn(0.0, 1.0))
            bass += (now - bass) * (1 - exp(-elapsed / 0.35))
            for (band in 0 until SPECTRUM_BANDS) {
                val before = bands[max(band - 1, 0)]
                val after = bands[min(band + 1, SPECTRUM_BANDS - 1)]
                val value = ((before + bands[band] * 2 + after) / 4 * gain).coerceIn(0.0, 1.0)
                // 弱的更弱，起伏才分明
                target[band] = value * value
            }
        }
        val rise = 1 - exp(-elapsed / (0.015 + 0.06 * smooth))
        val fall = 1 - exp(-elapsed / (0.05 + 0.35 * smooth))
        for (band in 0 until SPECTRUM_BANDS) {
            val gap = target[band] - levels[band]
            levels[band] += gap * if (gap > 0) rise else fall
            if (levels[band] >= peaks[band]) {
                peaks[band] = levels[band]
                hold[band] = 0.3
            } else if (hold[band] > 0) {
                hold[band] -= elapsed
            } else {
                peaks[band] = max(levels[band], peaks[band] - 0.7 * elapsed)
            }
        }
        pulse *= exp(-elapsed / 0.16)
    }

    companion object {
        /** 低音是前多少段（约 200 赫兹以下）。 */
        private const val BASS_BANDS = 18

        /** 从低音 0 到高音 1 之间某个位置有多高。 */
        fun at(values: DoubleArray, t: Double): Double {
            val place = t.coerceIn(0.0, 1.0) * (SPECTRUM_BANDS - 1)
            val whole = min(place.toInt(), SPECTRUM_BANDS - 2)
            return values[whole] + (values[whole + 1] - values[whole]) * (place - whole)
        }

        /** 拿不到声音时用的：慢慢起伏，像在呼吸，不假装跟着鼓点。 */
        fun soft(seconds: Double, out: DoubleArray) {
            for (band in 0 until SPECTRUM_BANDS) {
                val wave = sin(seconds * 1.7 + band * 0.21) * 0.5 + sin(seconds * 2.6 - band * 0.13) * 0.3 + sin(seconds * 0.9 + band * 0.05) * 0.2
                out[band] = (0.5 + 0.16 * wave) * (1 - 0.35 * band / SPECTRUM_BANDS)
            }
        }
    }
}
