package top.nekoh2o.player.playback

import android.app.Application
import kotlinx.coroutines.CancellableContinuation
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.festival.FestivalStore
import top.nekoh2o.player.data.festival.FestivalTime
import top.nekoh2o.player.data.festival.FestivalZone
import top.nekoh2o.player.data.festival.MidnightPlan
import top.nekoh2o.player.data.festival.MidnightTiming
import top.nekoh2o.player.data.festival.MidnightVideo
import top.nekoh2o.player.data.festival.NetworkTime
import top.nekoh2o.player.data.festival.NewYear
import top.nekoh2o.player.data.model.Song
import kotlin.coroutines.resume
import kotlin.math.abs
import kotlin.math.max

/** 自己拨的钟：[wait] 停在那里，走到时间才继续。 */
private class Timeline {
    var now = 0L
        private set
    private class Wake(val at: Long, val order: Int, val then: CancellableContinuation<Unit>)
    private val wakes = mutableListOf<Wake>()
    private var order = 0

    suspend fun wait(ms: Long) = suspendCancellableCoroutine { then ->
        val wake = Wake(now + ms, order++, then)
        wakes += wake
        then.invokeOnCancellation { wakes -= wake }
    }

    fun runTo(target: Long) {
        while (true) {
            val next = wakes.filter { it.at <= target }.minWithOrNull(compareBy({ it.at }, { it.order })) ?: break
            wakes -= next
            now = next.at
            next.then.resume(Unit)
        }
        now = target
    }
}

/** 和真的播放器一样有延迟：跳转要缓冲，点了播放过一会儿才动。 */
private class SlowSide(private val time: Timeline, override val speed: Float) : SoundSide {
    var buffering = 300L
    private var from = 0L
    private var since: Long? = null
    private var readyAt = 0L

    override val positionMs get() = since?.let { from + (max(0, time.now - it) * speed).toLong() } ?: from
    override val durationMs = 240_000L
    override val playing get() = since != null
    override val ready get() = time.now >= readyAt
    override fun play() { if (since == null) since = max(time.now + 100, readyAt) }
    override fun pause() { from = positionMs; since = null }
    override fun seekTo(ms: Long) {
        from = ms
        readyAt = time.now + buffering
        if (since != null) since = readyAt
    }
    override fun setGain(gain: Float) = Unit
}

private class FakePlayer(
    private val time: Timeline, override val early: Long = 0, override val speed: Float = 1f,
    /** 像视频页那样一打开就自己放。 */
    private val plays: Boolean = false
) : MidnightPlayer {
    val log = mutableListOf<String>()
    val side = SlowSide(time, speed)
    var loading = 700L
    var broken = false
    var saved = false
    override var mine = true

    override suspend fun prepare() { log += "prepare" }

    override suspend fun open(startMs: Long): SoundSide? {
        log += "open $startMs"
        time.wait(loading)
        if (broken) return null
        side.seekTo(startMs)
        if (plays) side.play()
        return side
    }

    override suspend fun rescue(): Boolean {
        log += "rescue"
        return saved
    }
}

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28], application = Application::class)
class MidnightShowTest {
    private val time = Timeline()
    private val scope = CoroutineScope(Dispatchers.Unconfined + Job())
    private val store = FestivalStore(RuntimeEnvironment.getApplication())
    private val troubles = mutableListOf<MidnightPlan>()
    private val video = MidnightPlan(2027)
    private val song = MidnightPlan(2027, Song(1, "夜曲", "周杰伦"), at = 93_000, line = "为你弹奏")

    @After fun stop() = scope.cancel()

    /** 离北京时间 2027 年零点还有 [seconds] 秒时打开软件。 */
    private fun clock(seconds: Long) =
        FestivalTime(NetworkTime(MIDNIGHT - seconds * 1_000, 480), true, FestivalZone.AUTO, { time.now }, { 0 })

    private fun show(player: MidnightPlayer?) =
        MidnightShow(scope, store, { _, _ -> player }, { troubles += it }, time::wait)

    private fun MidnightShow.start(clock: FestivalTime): Job = scope.launch { follow(clock, MidnightVideo.Default) }

    /** 零点那一刻离该放到的地方差多少。 */
    private fun FakePlayer.missAt(clock: FestivalTime, at: Long): Long {
        time.runTo(time.now + NewYear.left(2027, clock.local()))
        return abs(side.positionMs - at)
    }

    @Test fun `the video waits at its first frame and lands on midnight`() {
        val player = FakePlayer(time, early = 3_000, plays = true)
        val clock = clock(3_600)
        val show = show(player)
        show.start(clock)
        show.choose(video)
        val open = 3_600_000L - 25_400 - 3_000
        time.runTo(open - 120_001)
        assertEquals(emptyList<String>(), player.log)
        time.runTo(open - 1)
        assertEquals("提前两分钟取好地址", listOf("prepare"), player.log)
        assertFalse(show.showing.value)
        time.runTo(open)
        assertEquals("open 0", player.log.last())
        assertTrue(show.showing.value)
        time.runTo(open + 2_800)
        assertEquals("开早了就停在开头等", 0L, player.side.positionMs)
        assertFalse(player.side.playing)

        val miss = player.missAt(clock, 25_400)
        assertTrue("零点差了 $miss 毫秒", miss <= 150)
        assertTrue(show.showing.value)
        time.runTo(3_600_000 + 20_000)
        assertFalse(show.showing.value)
        assertNull("过了零点就清掉", store.plan)
        assertEquals(emptyList<MidnightPlan>(), troubles)
    }

    @Test fun `a chosen song starts early enough for its line`() {
        val player = FakePlayer(time, early = 1_500)
        val clock = clock(600)
        val show = show(player)
        show.start(clock)
        show.choose(song)
        time.runTo(600_000L - 93_000)
        assertEquals(listOf("prepare", "open 0"), player.log)
        val miss = player.missAt(clock, 93_000)
        assertTrue("零点差了 $miss 毫秒", miss <= 150)
    }

    @Test fun `choosing late or loading slowly still lands on midnight`() {
        for (loading in listOf(200L, 2_500L, 6_000L)) {
            val start = time.now
            val player = FakePlayer(time, early = 3_000, plays = true).also { it.loading = loading }
            val clock = FestivalTime(NetworkTime(MIDNIGHT - 20_000 - start, 480), true, FestivalZone.AUTO, { time.now }, { 0 })
            val show = show(player)
            val job = show.start(clock)
            show.choose(video)
            assertEquals("已经晚了，直接从该放的地方打开", "open 5400", player.log.first { it.startsWith("open") })
            val miss = player.missAt(clock, 25_400)
            assertTrue("加载 $loading 毫秒时，零点差了 $miss 毫秒", miss <= 150)
            job.cancel()
            time.runTo(time.now + 20_000)
        }
    }

    @Test fun `playback speed moves the start`() {
        val player = FakePlayer(time, speed = 1.5f)
        val clock = clock(600)
        val show = show(player)
        show.start(clock)
        show.choose(song)
        time.runTo(600_000L - 62_001)
        assertEquals(listOf("prepare"), player.log)
        val miss = player.missAt(clock, 93_000)
        assertTrue("零点差了 $miss 毫秒", miss <= 225)
    }

    @Test fun `tells the user once when it cannot be played`() {
        val player = FakePlayer(time).also { it.broken = true }
        val clock = clock(300)
        val show = show(player)
        show.start(clock)
        show.choose(song)
        time.runTo(300_000L - 90_000)
        assertEquals(listOf("prepare", "open 0", "rescue"), player.log)
        assertEquals(listOf(song), troubles)
        assertFalse(show.showing.value)

        time.runTo(400_000)
        assertEquals("只试一次", 1, player.log.count { it.startsWith("open") })
        assertNull(store.plan)
    }

    @Test fun `a video that is gone can be replaced without a message`() {
        val player = FakePlayer(time).also { it.broken = true; it.saved = true }
        val show = show(player)
        show.start(clock(60))
        show.choose(video)
        time.runTo(55_000)
        assertTrue(show.showing.value)
        assertEquals(emptyList<MidnightPlan>(), troubles)
    }

    @Test fun `closing it while it waits is not a failure`() {
        val player = FakePlayer(time, early = 3_000)
        val show = show(player)
        show.start(clock(60))
        show.choose(video)
        time.runTo(60_000L - 25_400 - 2_000)
        player.mine = false
        time.runTo(60_000L - 25_400 + 500)
        assertFalse("不看了就不要再放出来", player.side.playing)
        assertEquals(emptyList<MidnightPlan>(), troubles)
    }

    @Test fun `cancelling stops the wait and a new clock does not restart the show`() {
        val player = FakePlayer(time, early = 3_000, plays = true)
        val show = show(player)
        val first = show.start(clock(600))
        show.choose(video)
        assertEquals(video, store.plan)
        show.choose(null)
        assertNull(store.plan)
        time.runTo(500_000)
        assertEquals(emptyList<String>(), player.log)

        show.choose(video)
        time.runTo(600_000L - 20_000)
        assertTrue(show.showing.value)
        // 重新问了一次时间：已经开场的接着放，不重新打开
        first.cancel()
        show.start(clock(600))
        time.runTo(599_000)
        assertEquals(1, player.log.count { it.startsWith("open") })
        assertTrue(player.side.playing)
    }

    @Test fun `a plan is kept across restarts until its midnight has passed`() {
        store.plan = song
        val show = show(FakePlayer(time))
        assertEquals(song, show.plan.value)
        show.start(FestivalTime(NetworkTime(MIDNIGHT + 1, 480), true, FestivalZone.AUTO, { time.now }, { 0 }))
        assertNull(show.plan.value)
        assertNull(store.plan)
    }

    @Test fun `a phone that slept through midnight does not start halfway`() {
        var slept = 0L
        val player = FakePlayer(time, early = 3_000, plays = true)
        val show = show(player)
        show.start(FestivalTime(NetworkTime(MIDNIGHT - 3_600_000, 480), true, FestivalZone.AUTO, { time.now + slept }, { 0 }))
        show.choose(video)
        time.runTo(60_000)
        slept = 2 * 3_600_000L
        time.runTo(3_600_000)
        assertEquals(emptyList<String>(), player.log)
        assertFalse(show.showing.value)
        assertNull(store.plan)
        assertEquals(emptyList<MidnightPlan>(), troubles)
    }

    /** 手机睡着时等待的计时是停着的；回到前台会重新开始等，按醒来的时间算。 */
    @Test fun `waiting again after a nap still lands on midnight`() {
        var slept = 0L
        val player = FakePlayer(time, early = 3_000, plays = true)
        val clock = FestivalTime(NetworkTime(MIDNIGHT - 600_000, 480), true, FestivalZone.AUTO, { time.now + slept }, { 0 })
        val show = show(player)
        val before = show.start(clock)
        show.choose(video)
        time.runTo(60_000)
        slept = 500_000
        before.cancel()
        show.start(clock)
        time.runTo(60_000 + 40_000 - 25_400 - 3_000)
        assertEquals("open 0", player.log.last())
        val miss = player.missAt(clock, 25_400)
        assertTrue("零点差了 $miss 毫秒", miss <= 150)
    }

    @Test fun `the start time is written the way people read it`() {
        assertEquals("23:59:34", MidnightTiming.startsAt(25_400, 1f))
        assertEquals("23:58:27", MidnightTiming.startsAt(93_000, 1f))
        assertEquals("放得快就晚点开始", "23:59:47", MidnightTiming.startsAt(25_400, 2f))
        assertEquals("00:00:00", MidnightTiming.startsAt(0, 1f))
    }

    private companion object {
        /** 北京时间 2027-01-01 零点。 */
        const val MIDNIGHT = 1_798_761_600_000 - 480 * 60_000
    }
}
