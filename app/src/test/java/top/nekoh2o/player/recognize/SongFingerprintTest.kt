package top.nekoh2o.player.recognize

import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.min
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** 只用整数算出来的一段声音，桌面的 recognize_test.dart 用同样的算法，两边的声纹要一模一样。 */
internal fun testSound(samples: Int): ShortArray {
    var noise = 12345L
    return ShortArray(samples) { index ->
        noise = (noise * 1103515245 + 12345) and 0x7FFFFFFF
        var value = (noise shr 16) % 801 - 400
        val note = index / 4000L
        for ((step, loud) in listOf(
            note * 37 % 23 * 90 + 300 to 5000, note * 53 % 31 * 110 + 700 to 3000, note * 71 % 17 * 200 + 1900 to 1800
        )) {
            // 三角波
            val phase = index * step % 16000
            value += (if (phase < 8000) phase * 2 - 8000 else 24000 - phase * 2) * loud / 8000
        }
        value.toShort()
    }
}

class SongFingerprintTest {
    @Test
    fun `声纹和桌面端算出来的一样`() {
        val sound = testSound(96000)
        val whole = SongFingerprint().apply { add(sound) }
        val parts = SongFingerprint()
        for (at in sound.indices step 777) parts.add(sound, at, min(at + 777, sound.size))
        val bytes = whole.encode()
        assertArrayEquals("分几次送进来结果一样", bytes, parts.encode())
        assertEquals(6000, whole.milliseconds)
        val header = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(0xCAFE2580.toInt(), header.getInt(0))
        assertEquals(bytes.size - 48, header.getInt(8))
        assertEquals(96000 + 3840, header.getInt(40))
        assertEquals(262, whole.peakCount)
        assertEquals(1404, bytes.size)
        assertEquals("66f3b5b0", Integer.toHexString(header.getInt(4)))
        assertTrue(whole.uri.startsWith("data:audio/vnd.shazam.sig;base64,gCX+y"))
    }
}
