package top.nekoh2o.player.audio

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import top.nekoh2o.player.data.model.SpectrumSettings
import top.nekoh2o.player.data.model.SpectrumStyle
import top.nekoh2o.player.data.model.SpectrumTheme
import top.nekoh2o.player.data.model.coverColors
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.sin

class SpectrumTest {
    /** 和桌面端共用的结果，由 desktop_flutter/test/spectrum_test.dart 生成。 */
    private val shared = Json.parseToJsonElement(File("../shared_assets/test_data/spectrum.json").readText()).jsonObject

    /** 和桌面端测试里同一段声音。 */
    private fun sample(index: Int, rate: Int): Short {
        val t = index / rate.toDouble()
        val value = 0.5 * sin(2 * PI * 60 * t) * exp(-(t % 0.5) * 8) + 0.2 * sin(2 * PI * 440 * t) +
            0.1 * sin(2 * PI * 3000 * t) + 0.05 * sin(2 * PI * 9000 * t)
        return floor(value * 32767 + 0.5).coerceIn(-32768.0, 32767.0).toInt().toShort()
    }

    private fun window(size: Int, rate: Int, end: Double): ShortArray {
        val last = Math.round(end * rate).toInt()
        return ShortArray(size) { sample(last - size + it, rate) }
    }

    private fun JsonElement.numbers() = (this as JsonArray).map { it.jsonPrimitive.double }.toDoubleArray()

    @Test
    fun `和桌面端算出来的一样`() {
        val bands = DoubleArray(SPECTRUM_BANDS)
        shared.getValue("analysis").jsonObject.forEach { (rate, expected) ->
            val analyzer = SpectrumAnalyzer(rate.toInt())
            analyzer.analyze(window(analyzer.size, rate.toInt(), 1.02), bands)
            assertArrayEquals(rate, expected.jsonArray.numbers(), bands, 1e-4)
        }
        val motion = SpectrumMotion()
        val analyzer = SpectrumAnalyzer(44100)
        fun state() = motion.levels + motion.peaks + motion.pulse + motion.loudness
        for (frame in 0 until 62) {
            analyzer.analyze(window(analyzer.size, 44100, 0.1 + frame / 60.0), bands)
            motion.step(bands, 1 / 60.0, 0.5)
        }
        assertArrayEquals(shared.getValue("playing").numbers(), state(), 1e-4)
        repeat(30) { motion.step(null, 1 / 60.0, 0.5) }
        assertArrayEquals(shared.getValue("paused").numbers(), state(), 1e-4)
        SpectrumMotion.soft(12.5, bands)
        assertArrayEquals(shared.getValue("soft").numbers(), bands, 1e-6)
    }

    @Before
    fun fresh() {
        SpectrumTap.format(1000)
        SpectrumTap.clear()
        SpectrumTap.speed(1f)
        SpectrumTap.watch(true)
        SpectrumTap.playing(true)
    }

    @After
    fun done() {
        SpectrumTap.watch(false)
        SpectrumTap.playing(false)
    }

    /** 双声道，两边的平均正好是 [from] 起的连续数字。 */
    private fun stereo(from: Int, frames: Int) = ByteBuffer.allocateDirect(frames * 4).order(ByteOrder.nativeOrder()).apply {
        for (index in 0 until frames) {
            putShort((from + index - 1).toShort())
            putShort((from + index + 1).toShort())
        }
        flip()
    }

    @Test
    fun `取的是现在出声的那一段，不是刚送进去的`() {
        val start = 1_000_000_000_000L // 播放器的时间从很大的数开始
        for (part in 0 until 10) {
            val buffer = stereo(part * 100, 100)
            SpectrumTap.write(buffer, 2, false, start + part * 100_000)
            assertEquals("声音还要接着送去播放，不能动它", 400, buffer.remaining())
        }
        val out = ShortArray(50)
        SpectrumTap.heard(start + 500_000, nowMs = 1000)
        assertTrue(SpectrumTap.read(out, nowMs = 1000))
        assertEquals(450, out[0].toInt())
        assertEquals(499, out[49].toInt())
        // 两次报告之间按时间推算，倍速走得更快
        assertTrue(SpectrumTap.read(out, nowMs = 1100))
        assertEquals(599, out[49].toInt())
        SpectrumTap.speed(2f)
        assertTrue(SpectrumTap.read(out, nowMs = 1100))
        assertEquals(699, out[49].toInt())
    }

    @Test
    fun `暂停、拖动、没人看的时候都没有`() {
        val out = ShortArray(50)
        SpectrumTap.write(stereo(0, 500), 2, false, 0)
        SpectrumTap.heard(300_000, nowMs = 0)
        assertTrue(SpectrumTap.read(out, nowMs = 0))
        assertFalse("还没送到那里", SpectrumTap.read(out, nowMs = 400))
        assertFalse("播放线程早就没消息了", SpectrumTap.read(out, nowMs = 5000))
        SpectrumTap.playing(false)
        assertFalse(SpectrumTap.read(out, nowMs = 0))
        SpectrumTap.playing(true)
        SpectrumTap.clear()
        assertFalse(SpectrumTap.read(out, nowMs = 0))
        SpectrumTap.watch(false)
        SpectrumTap.write(stereo(0, 500), 2, false, 0)
        assertFalse(SpectrumTap.read(out, nowMs = 0))
        SpectrumTap.watch(true)
    }

    @Test
    fun `浮点和单声道也认得`() {
        val floats = ByteBuffer.allocateDirect(400).order(ByteOrder.nativeOrder())
        repeat(100) { floats.putFloat(0.5f) }
        floats.flip()
        SpectrumTap.write(floats, 1, true, 0)
        SpectrumTap.heard(100_000, nowMs = 0)
        val out = ShortArray(100)
        assertTrue(SpectrumTap.read(out, nowMs = 0))
        assertEquals(16383, out[50].toInt())
    }

    @Test
    fun `设置能存能读，坏的项用默认值`() {
        val mine = SpectrumSettings(
            enabled = false, style = SpectrumStyle.WAVE, theme = SpectrumTheme.CUSTOM, color = 0xFF123456.toInt(), height = 1.4f,
            smooth = 0.2f, bars = 100, rotate = false, beat = false, peaks = true, glow = false
        )
        assertEquals(mine, SpectrumSettings.fromJson(mine.toJson()))
        assertEquals(SpectrumSettings(), SpectrumSettings.fromJson("坏的"))
        assertEquals(
            SpectrumSettings(bars = SpectrumSettings.MAX_BARS),
            SpectrumSettings.fromJson("""{"bars":9999,"height":"x","style":3,"theme":"none","enabled":"no"}""")
        )
    }

    @Test
    fun `从封面取颜色：彩色的取两种，黑白的用浅灰`() {
        fun image(vararg parts: Pair<Long, Int>) = parts.flatMap { (color, count) -> List(count) { color.toInt() } }.toIntArray()
        val (red, blue) = coverColors(image(0xFFC02040 to 60, 0xFF2040A0 to 40, 0xFFEEEEEE to 300))
        assertEquals(0xFF, red shr 16 and 0xFF)
        assertEquals(0xFF, blue and 0xFF)
        val (one, other) = coverColors(image(0xFF108040 to 100))
        assertNotEquals(one, other)
        assertEquals(0xFFE8E6EE.toInt(), coverColors(image(0xFF777777 to 100)).first)
        assertEquals(0xFFE8E6EE.toInt(), coverColors(IntArray(0)).first)
    }
}
