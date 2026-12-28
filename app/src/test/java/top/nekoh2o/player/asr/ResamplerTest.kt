package top.nekoh2o.player.asr

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlin.math.sqrt
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ResamplerTest {
    private fun run(rate: Int, pitch: Double, piece: Int): FloatArray {
        val resampler = Resampler(rate)
        val sound = FloatArray(rate) { sin(2 * PI * pitch * it / rate).toFloat() }
        return sound.toList().chunked(piece).flatMap { resampler.add(it.toFloatArray()).toList() }.toFloatArray()
    }

    @Test
    fun `speech stays the same at every rate and piece size`() {
        for (rate in listOf(8_000, 22_050, 44_100, 48_000, 96_000)) for (piece in listOf(100, 1024, 5000)) {
            val out = run(rate, 440.0, piece)
            assertTrue("$rate/$piece：${out.size}", out.size in 15_900..16_000)
            // 开头垫的静音还没过去，结尾也不看
            for (i in 200 until out.size - 200) assertEquals("$rate/$piece 第 $i 个", sin(2 * PI * 440 * i / 16_000), out[i].toDouble(), 0.02)
        }
    }

    @Test
    fun `sound above the new range is removed instead of folding back`() {
        val out = run(44_100, 12_000.0, 1024).drop(200)
        assertTrue(sqrt(out.sumOf { (it * it).toDouble() } / out.size) < 0.01)
    }

    @Test
    fun `16 kHz passes through`() = assertTrue(run(16_000, 440.0, 512).withIndex().all { (i, v) -> abs(v - sin(2 * PI * 440 * i / 16_000)) < 1e-4 })
}
