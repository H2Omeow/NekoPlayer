package top.nekoh2o.player.data.model

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import top.nekoh2o.player.ui.components.colorHex
import top.nekoh2o.player.ui.components.parseHex

class LyricStyleTest {
    @Test
    fun `外观能存能读`() {
        LyricPreset.ALL.forEach { assertEquals(it.style, LyricStyle.fromJson(it.style.toJson())) }
        val mine = LyricStyle(
            preset = "", idleEnd = 0xFF00FF00.toInt(), sungEnd = null, weight = 800, font = LyricFont.SERIF,
            align = LyricAlign.RIGHT, width = 0.5f, size = 31.5f, opacity = 0.4f
        )
        assertEquals(mine, LyricStyle.fromJson(mine.toJson()))
    }

    @Test
    fun `坏掉的项用默认值`() {
        assertEquals(LyricStyle(), LyricStyle.fromJson(null))
        assertEquals(LyricStyle(), LyricStyle.fromJson("不是 json"))
        assertEquals(LyricStyle(), LyricStyle.fromJson("[1]"))
        val repaired = LyricStyle.fromJson("""{"sung":"红","strokeWidth":99,"radius":"x","font":"KAI","align":{},"size":1,"opacity":0,"weight":440}""")
        assertEquals(LyricStyle().sung, repaired.sung)
        assertEquals(LyricStyle.MAX_STROKE, repaired.strokeWidth)
        assertEquals(LyricStyle().radius, repaired.radius)
        assertEquals(LyricFont.APP, repaired.font)
        assertEquals(LyricAlign.CENTER, repaired.align)
        assertEquals(LyricStyle.MIN_SIZE, repaired.size)
        assertEquals("整个看不见就找不回来了", LyricStyle.MIN_OPACITY, repaired.opacity)
        assertEquals(400, repaired.weight)
    }

    @Test
    fun `换配色不动字号这些`() {
        val mine = LyricStyle(size = 30f, width = 0.6f, align = LyricAlign.LEFT, weight = 900, opacity = 0.7f, font = LyricFont.SERIF)
        val neon = LyricPreset.ALL.first { it.id == "neon" }
        val changed = mine.withPreset(neon)
        assertEquals("neon", changed.preset)
        assertEquals(neon.style.sung, changed.sung)
        assertEquals(mine.copy(preset = "", sung = 0), changed.copy(preset = "", sung = 0, sungEnd = mine.sungEnd, idle = mine.idle,
            stroke = mine.stroke, strokeWidth = mine.strokeWidth, shadow = mine.shadow, shadowColor = mine.shadowColor,
            background = mine.background, backgroundAlpha = mine.backgroundAlpha, radius = mine.radius))
    }

    @Test
    fun `颜色代码几种写法都认`() {
        assertEquals(0xFFF0546E.toInt(), parseHex(" #f0546e "))
        assertEquals(0xFFFF5566.toInt(), parseHex("F56"))
        assertNull(parseHex("#12345"))
        assertNull(parseHex("粉色"))
        assertEquals("#00FF0A", colorHex(0xFF00FF0A.toInt()))
    }
}
