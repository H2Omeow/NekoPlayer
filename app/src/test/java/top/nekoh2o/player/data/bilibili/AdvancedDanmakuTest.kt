package top.nekoh2o.player.data.bilibili

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class AdvancedDanmakuTest {
    private fun parse(text: String) = AdvancedDanmaku.parse(text)!!

    @Test
    fun `reads what the web editor writes`() {
        val d = parse("""["0.1","0.2","1-0.5","4.5","第一行/n第二行","30","60","0.8",0.9,"1000","500",true,"SimHei",1]""")
        assertEquals("第一行\n第二行", d.text)
        assertEquals(StagePoint(0.1f, 0.2f), d.from)
        assertEquals(StagePoint(0.8f, 0.9f), d.to)
        assertEquals(listOf(4500L, 1000L, 500L), listOf(d.lifeMs, d.moveMs, d.delayMs))
        assertEquals(listOf(1f, 0.5f, 30f, 60f), listOf(d.alphaFrom, d.alphaTo, d.rotateZ, d.rotateY))
        assertTrue(d.outline && d.linear)
        assertEquals("SimHei", d.font)
    }

    @Test
    fun `whole numbers are pixels`() {
        val d = parse("""[446,"589","1",2,"a",0,0,"1.0",1]""")
        assertEquals(446 / 891f, d.from.x, 1e-4f)
        assertEquals(1f, d.from.y, 1e-4f)
        assertEquals("1.0 是最右边", 1f, d.to.x, 1e-4f)
        assertEquals("1 是第一个像素", 1 / 589f, d.to.y, 1e-4f)
    }

    @Test
    fun `missing fields have defaults and rubbish is refused`() {
        val d = parse("""[0,0,"","","短的"]""")
        assertEquals(4500L, d.lifeMs)
        assertEquals(d.from, d.to)
        assertEquals(1f, d.alphaTo, 0f)
        assertTrue(d.outline)
        assertFalse(parse("""[0,0,"1-1",1,"a",0,0,0,0,0,0,"false"]""").outline)
        for (bad in listOf("", "普通弹幕", "{}", "[]", "[1,2,3]", """[0,0,"1-1",1,""]""", """[0,0,"1-1",1,["a"]]""")) assertNull(bad, AdvancedDanmaku.parse(bad))
        assertEquals("别人写得再长也有个头", AdvancedDanmaku.MAX_LIFE_MS, parse("""[0,0,"1-1",99999,"a"]""").lifeMs)
    }

    @Test
    fun `moves after the delay and fades over its life`() {
        val d = AdvancedDanmaku("a", StagePoint(0f, 0f), StagePoint(1f, 0.5f), alphaFrom = 0f, alphaTo = 1f, lifeMs = 4000, moveMs = 1000, delayMs = 500)
        assertEquals(StagePoint(0f, 0f), d.positionAt(400))
        assertEquals(StagePoint(0.5f, 0.25f), d.positionAt(1000))
        assertEquals(StagePoint(1f, 0.5f), d.positionAt(3000))
        assertEquals(0.5f, d.alphaAt(2000), 1e-4f)
        assertEquals("不移动的直接在终点", StagePoint(1f, 0.5f), d.copy(moveMs = 0, delayMs = 0).positionAt(0))
    }

    @Test
    fun `follows a path at an even speed`() {
        val d = parse("""[0,0,"1-1",5,"a",0,0,0,0,1000,0,true,"",1,"M0,0L89.1,0L89.1,294.5"]""")
        assertEquals(3, d.path.size)
        assertEquals(StagePoint(0f, 0f), d.positionAt(0))
        val half = d.positionAt(500)
        assertEquals(0.1f, half.x, 1e-3f)
        assertEquals("第二段长得多，一半时间时早就在第二段上", true, half.y > 0.1f)
        assertEquals(0.5f, d.positionAt(1000).y, 1e-3f)
    }

    @Test
    fun `what is written can be read back`() {
        val d = AdvancedDanmaku(
            "带\"引号\"\n换行", StagePoint(0.25f, 0.5f), StagePoint(1.1f, 0.75f), 0.2f, 0.8f, 3200, 90f, 45f, 1500, 300, false, "SimSun", false,
            listOf(StagePoint(0.25f, 0.5f), StagePoint(0.5f, 0.6f), StagePoint(1.1f, 0.75f))
        )
        val back = parse(d.encode())
        assertEquals(d.copy(from = back.from, to = back.to, path = back.path), back)
        for ((a, b) in (listOf(d.from, d.to) + d.path).zip(listOf(back.from, back.to) + back.path)) {
            assertEquals(a.x, b.x, 2e-3f)
            assertEquals(a.y, b.y, 2e-3f)
        }
        assertTrue("超出右边要写成像素，不然会被当成比例", d.encode().startsWith("""["0.25","0.5","0.2-0.8","3.2""""))
    }

    @Test
    fun `the stage keeps its shape in any window`() {
        val wide = DanmakuStage(1782f, 589f)
        assertEquals(1f, wide.scale, 1e-4f)
        assertEquals(445.5f, wide.left, 1e-3f)
        assertEquals(445.5f + 891f, wide.x(1f), 1e-2f)
        assertEquals(0.3f, wide.ratioX(wide.x(0.3f)), 1e-4f)
    }
}
