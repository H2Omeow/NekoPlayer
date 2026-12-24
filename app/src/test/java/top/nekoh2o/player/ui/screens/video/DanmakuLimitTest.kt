package top.nekoh2o.player.ui.screens.video

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.store.DanmakuSettings

class DanmakuLimitTest {
    private fun every(gapMs: Long, minutes: Int, mode: Int = 1) = List((minutes * 60_000L / gapMs).toInt()) {
        DanmakuItem(it.toLong(), it * gapMs, mode, 25, 0xFFFFFF, "弹幕$it", 10)
    }

    /** 以前把上限当成整个视频的总数，放一会儿滚动弹幕就全没了。 */
    @Test
    fun `the limit is about one moment, not the whole video`() {
        val shown = prepareDanmaku(every(1000, minutes = 60), DanmakuSettings(density = 20), laneCount = 24)
        assertEquals("一秒一条，根本没到上限", 3600, shown.size)
        assertTrue(shown.last().progressMs > 59 * 60_000)
    }

    @Test
    fun `no more than the limit fly at the same time`() {
        val settings = DanmakuSettings(density = 20)
        val shown = prepareDanmaku(every(50, minutes = 2), settings, laneCount = 24)
        val most = shown.maxOf { p -> shown.count { it.progressMs <= p.progressMs && p.progressMs < it.progressMs + it.durationMs } }
        assertEquals(20, most)
        assertTrue("到了上限以后，飞完一批又能接着出", shown.last().progressMs > 110_000)
    }
}
