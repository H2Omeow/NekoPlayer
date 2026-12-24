package top.nekoh2o.player.data.festival

import android.app.Application
import android.os.SystemClock
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonObject
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.cloud.CloudApi
import top.nekoh2o.player.data.cloud.CloudState
import top.nekoh2o.player.data.model.Song
import java.io.IOException
import java.util.Calendar
import java.util.GregorianCalendar
import java.util.TimeZone

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28], application = Application::class)
class FestivalTest {
    private fun utc(year: Int, month: Int, day: Int, hour: Int = 0, minute: Int = 0, second: Int = 0, ms: Int = 0): Long =
        GregorianCalendar(TimeZone.getTimeZone("UTC")).apply {
            clear()
            set(year, month - 1, day, hour, minute, second)
            set(Calendar.MILLISECOND, ms)
        }.timeInMillis

    private fun left(moment: NewYearMoment?) = moment?.let { "${it.days} ${it.clock}" }

    @Test fun `the festival runs from december 24 to january 3 every year`() {
        for (year in listOf(2026, 2027, 2028, 2031, 2099)) {
            assertNull(NewYear.at(utc(year, 12, 23, 23, 59, 59, 999)))
            assertEquals(year + 1, NewYear.at(utc(year, 12, 24))!!.year)
            assertEquals("8 00:00:00", left(NewYear.at(utc(year, 12, 24))))
            assertFalse(NewYear.at(utc(year, 12, 31, 23, 59, 59, 999))!!.arrived)
            val first = NewYear.at(utc(year + 1, 1, 1))!!
            assertTrue(first.arrived)
            assertEquals("到了一月还是同一个新年", year + 1, first.year)
            assertTrue(NewYear.at(utc(year + 1, 1, 3, 23, 59, 59, 999))!!.arrived)
            assertNull(NewYear.at(utc(year + 1, 1, 4)))
            assertNull(NewYear.at(utc(year + 1, 7, 1)))
        }
    }

    @Test fun `the clock counts whole seconds down to one`() {
        assertEquals("7 03:45:10", left(NewYear.at(utc(2026, 12, 24, 20, 14, 50))))
        assertEquals("最后一天不写天数", "0 23:59:59", left(NewYear.at(utc(2026, 12, 31, 0, 0, 1))))
        assertEquals("整点整分时正好是那个数", 10L, NewYear.at(utc(2026, 12, 31, 23, 59, 50))!!.secondsLeft)
        assertEquals("这一秒里不提前跳", 10L, NewYear.at(utc(2026, 12, 31, 23, 59, 50, 999))!!.secondsLeft)
        assertEquals("最后一秒是 1，不是 0", 1L, NewYear.at(utc(2026, 12, 31, 23, 59, 59, 999))!!.secondsLeft)
    }

    @Test fun `refreshes land on whole seconds and then on midnights`() {
        assertEquals(1_000L, NewYear.untilTick(utc(2026, 12, 31, 10)))
        assertEquals(1L, NewYear.untilTick(utc(2026, 12, 31, 10, 0, 0, 999)))
        assertEquals("到了以后每天零点才换一句话", 3_600_000L, NewYear.untilTick(utc(2027, 1, 1, 23)))
    }

    @Test fun `stage changes are the start, the new year and the end`() {
        val hour = 3_600_000L
        assertEquals(hour, NewYear.untilStage(utc(2026, 12, 23, 23)))
        assertEquals(hour, NewYear.untilStage(utc(2026, 12, 31, 23)))
        assertEquals(hour, NewYear.untilStage(utc(2027, 1, 3, 23)))
        assertEquals("节日刚结束就等下一个冬天", 354 * 24 * hour, NewYear.untilStage(utc(2027, 1, 4)))
        assertTrue(NewYear.isNear(utc(2026, 12, 1)) && NewYear.isNear(utc(2027, 1, 31)))
        assertFalse(NewYear.isNear(utc(2027, 2, 1)) || NewYear.isNear(utc(2026, 11, 30)))
    }

    @Test fun `the last ten seconds start on time`() {
        assertEquals(1_000L, NewYear.untilCountdown(utc(2026, 12, 31, 23, 59, 49)))
        assertEquals("已经在数了", 0L, NewYear.untilCountdown(utc(2026, 12, 31, 23, 59, 55)))
        assertEquals("过了零点就等明年", 365 * 86_400_000L - 10_000, NewYear.untilCountdown(utc(2027, 1, 1)))
        assertEquals(-1L, NewYear.left(2027, utc(2027, 1, 1, ms = 1)))
        assertEquals("2026-12-31", NewYear.at(utc(2026, 12, 31, 23))!!.date)
        assertEquals("2027-01-02", NewYear.at(utc(2027, 1, 2))!!.date)
    }

    @Test fun `gifts are only called received once the server says so`() {
        fun cloud(cards: String) = Result.success(CloudState(Json.parseToJsonElement("""{"cards":{$cards}}""").jsonObject))
        fun card(kind: String, year: Int = 2027) = """{"kind":"$kind","source":"gift:newyear$year"}"""
        val both = cloud(""""items":[${card("five")},${card("week")}],"gifts":["newyear2027"]""")
        fun gifts(loggedIn: Boolean = true, frames: List<String>? = listOf("newyear2027"), cloud: Result<CloudState>? = both) =
            NewYearGifts.of(2027, loggedIn, frames, cloud)
        fun refused(needSkland: Boolean) = Result.failure<CloudState>(CloudApi.CloudException(403, "", needSkland))
        assertEquals(NewYearGifts(GiftStatus.ARRIVED, GiftStatus.ARRIVED, GiftStatus.ARRIVED), gifts())
        assertEquals(NewYearGifts(GiftStatus.LOGIN, GiftStatus.LOGIN, GiftStatus.LOGIN), gifts(loggedIn = false))
        assertEquals(NewYearGifts(GiftStatus.ARRIVED, GiftStatus.CLOUD, GiftStatus.CLOUD), gifts(cloud = refused(true)))
        assertEquals(NewYearGifts(GiftStatus.ARRIVED, GiftStatus.UNKNOWN, GiftStatus.UNKNOWN), gifts(cloud = refused(false)))
        assertEquals("还在问", NewYearGifts(GiftStatus.ASKING, GiftStatus.ASKING, GiftStatus.ASKING), gifts(frames = null, cloud = null))
        assertEquals(
            "去年的不算", NewYearGifts(GiftStatus.MISSING, GiftStatus.MISSING, GiftStatus.MISSING),
            gifts(frames = listOf("newyear2026"), cloud = cloud(""""items":[${card("five", 2026)}],"gifts":["newyear2026"]"""))
        )
        assertEquals(
            "送到过、手里没有了，就是用掉了", NewYearGifts(GiftStatus.ARRIVED, GiftStatus.USED, GiftStatus.ARRIVED),
            gifts(cloud = cloud(""""items":[${card("week")}],"gifts":["newyear2027"]"""))
        )
        assertEquals(
            "老服务器分不清是用掉了还是没送到", NewYearGifts(GiftStatus.ARRIVED, GiftStatus.GONE, GiftStatus.ARRIVED),
            gifts(cloud = cloud(""""items":[${card("week")}]"""))
        )
    }

    @Test fun `a lot comes with a favorite song, or a recent one, or none`() {
        val liked = Song(1, "夜曲", "周杰伦")
        val played = Song(2, "晴天", "周杰伦")
        assertEquals(liked, NewYearLots.draw("2027-01-01", listOf(liked), listOf(played)).song)
        assertEquals(played, NewYearLots.draw("2027-01-01", emptyList(), listOf(played)).song)
        val empty = NewYearLots.draw("2027-01-02", emptyList(), emptyList())
        assertNull(empty.song)
        assertEquals("2027-01-02", empty.day)
        assertTrue(empty.level to empty.line in NewYearLots.all)
    }

    @Test fun `zones are labelled and in order`() {
        assertEquals("UTC+8", FestivalZone.label(480))
        assertEquals("UTC+5:45", FestivalZone.label(345))
        assertEquals("UTC-3:30", FestivalZone.label(-210))
        assertEquals("UTC+0", FestivalZone.label(0))
        val minutes = FestivalZone.all.map { it.first }
        assertEquals(minutes.distinct().sorted(), minutes)
        assertEquals(-720 to 840, minutes.first() to minutes.last())
    }

    /** 准确时间是北京 2026-12-31 23:00，服务器猜在北京；本机时区是东京，时钟比准确时间快 [ahead] 毫秒。 */
    private fun time(
        network: NetworkTime?, useNetwork: Boolean = true, zone: String = FestivalZone.AUTO, ahead: Long = 0
    ) = FestivalTime(
        network, useNetwork, zone,
        ticks = { 5_000 }, clock = { utc(2026, 12, 31, 15) + ahead }, device = { TimeZone.getTimeZone("Asia/Tokyo") }
    )

    @Test fun `local time follows the chosen source and zone`() {
        val network = NetworkTime(utc(2026, 12, 31, 15) - 5_000, 480)
        val hour = 3_600_000L
        assertEquals("自动，按本机时区", utc(2027, 1, 1), time(network).local())
        assertFalse(time(network).fromDevice)
        assertEquals("网络时间，跟随本机时区", utc(2027, 1, 1), time(network, zone = FestivalZone.DEVICE).local())
        assertEquals("网络时间，手动选伦敦", utc(2026, 12, 31, 15), time(network, zone = "0").local())
        assertEquals("手动选新德里，差半小时", utc(2026, 12, 31, 20, 30), time(network, zone = "330").local())
        assertEquals("自己选了本机时间，和手机上显示的一样", utc(2026, 12, 31, 23), time(network, useNetwork = false, ahead = -hour).local())
        assertTrue(time(network, useNetwork = false).fromDevice)
        assertEquals("存坏了的时区也用本机的", 540, time(network, zone = "火星").offset())
    }

    /** 很多人开着代理，网络位置是别的国家，所以只有本机的钟明显不对才看它。 */
    @Test fun `the network location only counts when the device clock is wrong`() {
        val network = NetworkTime(utc(2026, 12, 31, 15) - 5_000, 480)
        val ten = 10 * 60_000L
        assertEquals("差得不多，本机时区是对的", 540, time(network, ahead = ten - 1).offset())
        assertEquals(540, time(network, ahead = 1 - ten).offset())
        assertEquals("时区设错了、钟是手动拨的", 480, time(network, ahead = ten).offset())
        assertEquals(480, time(network, ahead = -ten).offset())
        assertEquals("猜不出位置只好用本机的", 540, time(network.copy(offset = null), ahead = -ten).offset())
        assertEquals("说了跟随本机就跟随本机", 540, time(network, zone = FestivalZone.DEVICE, ahead = -ten).offset())
    }

    @Test fun `without a network answer everything falls back to the device`() {
        val time = time(null, ahead = -3_600_000)
        assertTrue("卡片上要写本机时间", time.fromDevice)
        assertEquals(utc(2026, 12, 31, 23), time.local())
        assertEquals(1, time.moment()!!.secondsLeft / 3600)
    }

    @Test fun `the server answer is turned into the current time`() = runBlocking {
        val server = MockWebServer()
        val client = OkHttpClient()
        suspend fun ask(body: String, code: Int = 200): Result<NetworkTime> {
            server.enqueue(MockResponse().setResponseCode(code).setBody(body))
            return attempt { fetchNetworkTime(client, server.url("/festival/time")) }
        }
        val now = utc(2026, 12, 31, 15, 59, 30)
        val time = ask("""{"code":0,"now":$now,"offset":480}""").getOrThrow()
        assertEquals("/festival/time", server.takeRequest().path)
        assertEquals(480, time.offset)
        val error = time.bootedAt + SystemClock.elapsedRealtime() - now
        assertTrue("差 $error 毫秒", error in 0..2_000)

        assertNull("猜不出时区", ask("""{"code":0,"now":$now,"offset":null}""").getOrThrow().offset)
        assertNull("没有这个偏移", ask("""{"code":0,"now":$now,"offset":9999}""").getOrThrow().offset)

        suspend fun video(field: String) = ask("""{"code":0,"now":$now,"offset":480$field}""").getOrThrow().video
        assertEquals(
            MidnightVideo("BV1xx411c7mD", "恭喜发财", "刘德华", 30_000),
            video(""","video":{"bvid":"BV1xx411c7mD","title":"恭喜发财","artist":"刘德华","at":30000}""")
        )
        assertNull("明说没有，入口都要藏起来", video(""","video":null"""))
        assertEquals("没有这一项，用自带的", MidnightVideo.Default, video(""))
        assertEquals("写坏了，也用自带的", MidnightVideo.Default, video(""","video":{"bvid":""}"""))

        assertTrue("老服务器没有这个接口", ask("""{"code":404,"msg":"没有这个接口"}""", 404).isFailure)
        assertTrue("被网页接走了", ask("<!doctype html><title>NekoPlayer</title>").isFailure)
        assertTrue(ask("""{"code":0}""").isFailure)
        server.shutdown()
        assertTrue("断网", attempt { fetchNetworkTime(client, server.url("/festival/time")) }.isFailure)
    }

    @Test fun `asks again only when the answer is old`() = runBlocking {
        var ticks = 0L
        var asked = 0
        var answer: () -> NetworkTime = { throw IOException("断网") }
        val clock = FestivalClock(fetch = { asked++; answer() }, ticks = { ticks })
        clock.refresh(FestivalClock.RESUMED)
        assertNull("没问到就用本机时间", clock.network.value)

        answer = { NetworkTime(1, 480) }
        clock.refresh(FestivalClock.RESUMED)
        assertEquals("上次没问到，马上可以再问", 2, asked)
        assertEquals(1L, clock.network.value!!.bootedAt)

        ticks = 9 * 60_000L
        clock.refresh(FestivalClock.RESUMED)
        assertEquals("不到十分钟回来不用问", 2, asked)

        ticks = 10 * 60_000L
        answer = { throw IOException("断网") }
        clock.refresh(FestivalClock.RESUMED)
        assertEquals(3, asked)
        assertEquals("这次没问到，接着用上次的", 1L, clock.network.value!!.bootedAt)
    }
}
