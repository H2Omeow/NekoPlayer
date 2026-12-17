package top.nekoh2o.player.playback

import org.junit.Assert.assertEquals
import org.junit.Test

class TransferMeterTest {
    @Test
    fun `speed follows the last two seconds only`() {
        var now = 10_000L
        val meter = TransferMeter { now }
        assertEquals(0, meter.bytesPerSecond())
        repeat(10) { meter.add(100_000); now += 200 }
        now -= 200
        assertEquals(500_000, meter.bytesPerSecond())
        now += 1_000
        assertEquals("一半已经过期", 250_000, meter.bytesPerSecond())
        now += 5_000
        assertEquals("断流后归零", 0, meter.bytesPerSecond())
    }
}
