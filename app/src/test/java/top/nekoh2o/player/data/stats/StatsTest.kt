package top.nekoh2o.player.data.stats

import java.io.File
import java.util.Calendar
import java.util.Locale
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.int
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class StatsTest {
    @get:Rule val folder = TemporaryFolder()

    // ==================== 和桌面端对一遍 ====================

    private fun list(vararg values: Any): JsonElement =
        JsonArray(values.map { if (it is Number) JsonPrimitive(it) else if (it is JsonElement) it else JsonPrimitive(it.toString()) })

    private fun plain(totals: StatTotals?): JsonElement = totals?.run { list(seconds, plays, finished, items, artists, activeDays) } ?: JsonPrimitive("none")

    private fun plain(ranks: List<StatRank>) = JsonArray(ranks.map { list(it.name, it.detail, it.seconds, it.plays) })

    private fun plain(report: StatsReport) = buildJsonObject {
        put("from", JsonPrimitive(report.range.from))
        put("to", JsonPrimitive(report.range.to))
        put("totals", plain(report.totals))
        put("previous", plain(report.previous))
        put("partial", JsonPrimitive(report.partial))
        put("streak", JsonPrimitive(report.streak))
        put("step", JsonPrimitive(report.step.name.lowercase(Locale.ROOT)))
        put("bars", JsonArray(report.bars.map { list(it.date, it.seconds) }))
        put("hours", JsonArray(report.hours.map { JsonPrimitive(it) }))
        put("items", plain(report.topItems))
        put("artists", plain(report.topArtists))
        put("albums", plain(report.topAlbums))
        put("sources", JsonArray(report.sources.map { list(it.first, it.second) }))
        put("busiest", report.busiest?.let { list(it.date, it.seconds) } ?: JsonPrimitive("none"))
        put("weekend", report.weekend?.let { JsonPrimitive(Math.round(it * 10000)) } ?: JsonPrimitive("none"))
    }

    @Test
    fun `统计和桌面端算出来的一样`() {
        val shared = Json.parseToJsonElement(File("../shared_assets/test_data/stats.json").readText()).jsonObject
        val data = StatsData()
        shared.getValue("items").jsonArray.forEach { json -> Json.decodeFromJsonElement<StatItem>(json).let { data.items[it.key] = it } }
        shared.getValue("events").jsonArray.map { it.jsonArray }.forEach { event ->
            fun number(at: Int) = event[at].jsonPrimitive.int
            data.day(number(0)).add(event[2].jsonPrimitive.content, number(1), number(3), number(4), number(5))
        }
        val first = data.days.firstKey()
        val reports = shared.getValue("reports").jsonObject
        assertEquals(14, reports.size)
        reports.forEach { (name, expected) ->
            val (kind, span, back) = name.split(' ')
            val range = StatRange.of(StatSpan.valueOf(span.uppercase(Locale.ROOT)), back.toInt(), TODAY, first)
            val report = statsReport(data, StatKind.valueOf(kind.uppercase(Locale.ROOT)), range, TODAY)
            assertEquals(name, expected.jsonObject.toSortedMap().toString(), plain(report).toSortedMap().toString())
        }
    }

    @Test
    fun `这一段没过完时只和上一段的同样天数比`() {
        val week = StatRange.of(StatSpan.WEEK, 0, TODAY)
        assertEquals(StatRange(StatSpan.WEEK, 20261214, 20261220), week)
        assertEquals(StatRange(StatSpan.WEEK, 20261207, 20261211), week.before(TODAY))
        assertEquals(StatRange(StatSpan.WEEK, 20261130, 20261206), StatRange.of(StatSpan.WEEK, 1, TODAY).before(TODAY))
        assertEquals(StatRange(StatSpan.MONTH, 20260201, 20260228), StatRange.of(StatSpan.MONTH, 0, 20260330).before(20260330))
        assertEquals(20251101, StatRange.of(StatSpan.MONTH, 2, 20260115).from)
        assertNull(StatRange.of(StatSpan.ALL, 0, TODAY, 20250101).before(TODAY))
    }

    // ==================== 计时 ====================

    private var clock = 0L
    private var wall = time(2026, 12, 18, 20)
    private val saved = mutableListOf<List<Any>>()
    private val recorder = PlayRecorder({ item, _, seconds, plays, finished -> saved += listOf(item.name, seconds, plays, finished) }, { clock }, { wall })
    private val a = StatItem("m:a", "a", "甲")
    private val b = StatItem("v:b", "b")

    private fun time(year: Int, month: Int, day: Int, hour: Int, minute: Int = 0) =
        Calendar.getInstance().apply { clear(); set(year, month - 1, day, hour, minute) }.timeInMillis

    private fun pass(seconds: Int) {
        var left = seconds
        while (left > 0) {
            val step = minOf(left, 60) * 1000L
            clock += step
            wall += step
            recorder.tick()
            left -= 60
        }
    }

    private fun on(item: StatItem?, playing: Boolean = true, speed: Float = 1f) = recorder.update(item, playing, speed, 200_000)

    @Test
    fun `暂停不算，听完九成算听完`() {
        on(a)
        pass(100)
        on(a, playing = false)
        pass(3600)
        on(a)
        pass(90)
        on(b)
        assertEquals(listOf(listOf("a", 100, 1, 0), listOf("a", 90, 0, 1)), saved)
    }

    @Test
    fun `倍速按真实时间算，内容放完了就算听完`() {
        on(a, speed = 2f)
        pass(100)
        on(null, playing = false)
        assertEquals(listOf(listOf<Any>("a", 100, 1, 1)), saved)
    }

    @Test
    fun `划过去的不记，单曲循环每一遍都算，拖到最后不算听完`() {
        on(a)
        pass(9)
        on(b)
        pass(200)
        recorder.ended()
        on(b)
        pass(20)
        recorder.ended()
        on(null, playing = false)
        assertEquals(listOf(listOf<Any>("b", 200, 1, 1), listOf<Any>("b", 20, 1, 0)), saved)
    }

    @Test
    fun `很长的隔几分钟记一段，跨过整点分开记，睡着的不算`() {
        recorder.update(a, true, 1f, 7_200_000)
        pass(1200)
        assertEquals(4, saved.size)
        wall = time(2026, 12, 18, 20, 59)
        pass(120)
        assertEquals(5, saved.size)
        clock += 8 * 3_600_000L
        recorder.update(null, false)
        assertEquals(1320 + 150, saved.sumOf { it[1] as Int })
        assertEquals(1, saved.sumOf { it[2] as Int })
    }

    // ==================== 存储 ====================

    private var now = time(2026, 12, 18, 21)
    private val dir get() = File(folder.root, "stats")
    private fun store() = StatsStore(dir) { now }

    @Test
    fun `写进去读得出来，断电只丢最后一行`() {
        store().apply {
            add(a, now, 100, 1, 0)
            add(a, now, 50, 0, 1)
            add(b, now, 30, 1, 0)
        }
        val log = File(dir, "2026-12.log")
        assertEquals("名字只存一次", 1, Regex(""""n":"a"""").findAll(log.readText()).count())
        log.appendText("""{"t":17""")
        val again = store().apply { add(a, now, 40, 1, 0) }
        val day = again.read().days.getValue(20261218)
        assertEquals(190, day.items.getValue("m:a").seconds)
        assertEquals(2, day.items.getValue("m:a").plays)
        assertEquals(1, day.items.getValue("m:a").finished)
        assertEquals(190, day.hours(StatKind.MUSIC)[21])
        assertEquals(30, day.hours(StatKind.VIDEO)[21])
        assertEquals(now, again.since)
    }

    @Test
    fun `两个月前的按天汇总，加起来不变，没删干净也不会算两遍`() {
        now = time(2026, 10, 5, 8)
        val store = store()
        repeat(50) { store.add(if (it % 2 == 0) a else b, now + it * 5 * 3_600_000L, 60, 1, 1) }
        val log = File(dir, "2026-10.log")
        val old = log.readBytes()
        fun plain(data: StatsData) = data.days.map { (date, day) ->
            Triple(date, day.items.mapValues { it.value.run { listOf(seconds, plays, finished) } }, day.hours(StatKind.MUSIC).toList() + day.hours(StatKind.VIDEO).toList())
        }
        val before = plain(store.read())
        now = time(2026, 12, 1, 8)
        store.add(a, now, 60, 1, 1)
        assertFalse(log.exists())
        assertEquals(before, plain(store.read(to = 20261031)))
        log.writeBytes(old)
        assertEquals(before, plain(store.read(to = 20261031)))
    }

    @Test
    fun `补上的专辑不会被空的盖掉，清空以后什么都不剩`() {
        val store = store()
        store.add(a, now, 100, 1, 0)
        store.describe(listOf(a.copy(album = "专辑")))
        store.add(a, now, 100, 1, 0)
        assertEquals("专辑", store.read().items.getValue("m:a").album)
        store.clear()
        assertNull(store.since)
        assertTrue(store.read().days.isEmpty())
        store.add(a, now, 20, 1, 0)
        assertEquals("a", store.read().items.getValue("m:a").name)
    }

    private companion object {
        const val TODAY = 20261218
    }
}
