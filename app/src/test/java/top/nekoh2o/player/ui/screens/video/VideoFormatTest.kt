package top.nekoh2o.player.ui.screens.video

import org.junit.Assert.assertEquals
import org.junit.Test

class VideoFormatTest {
    @Test
    fun countsSwitchToYiAtOneHundredMillion() {
        assertEquals("9999", formatCount(9_999))
        assertEquals("1.2万", formatCount(12_345))
        assertEquals("1234.6万", formatCount(12_345_678))
        assertEquals("1.2亿", formatCount(123_456_789))
        assertEquals("12.3亿", formatCount(1_234_567_890))
    }
}
