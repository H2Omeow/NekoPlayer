package top.nekoh2o.player.ui.screens.video.live

import android.os.Looper
import java.time.Duration
import okhttp3.mockwebserver.MockResponse
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.bilibili.FakeBiliServer
import top.nekoh2o.player.data.bilibili.LiveEvent
import top.nekoh2o.player.data.bilibili.LiveSamples
import top.nekoh2o.player.data.bilibili.LiveStatus
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.store.DanmakuSettings
import top.nekoh2o.player.ui.screens.video.BiliTarget
import top.nekoh2o.player.ui.screens.video.VideoNow
import top.nekoh2o.player.ui.screens.video.VideoStart
import top.nekoh2o.player.ui.screens.video.biliTarget

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class LiveSessionTest {
    private val fake = FakeBiliServer()
    private var status = 1
    private val app get() = RuntimeEnvironment.getApplication()

    init {
        val samples = LiveSamples({ status })
        for (path in listOf(
            "/xlive/web-room/v2/index/getRoomPlayInfo", "/xlive/web-room/v1/index/getInfoByRoom", "/xlive/web-room/v1/index/getDanmuInfo",
            "/room/v1/Danmu/getConf", "/live/getRoundPlayVideo"
        )) fake.on(path) { MockResponse().setBody(samples.answer(it.requestUrl!!)!!) }
    }

    @After
    fun tearDown() { VideoNow.close(); fake.close() }

    private fun until(done: () -> Boolean) {
        val limit = System.nanoTime() + 10_000_000_000
        while (!done()) {
            check(System.nanoTime() < limit) { "等太久了" }
            shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(20))
            Thread.sleep(5)
        }
    }

    private fun open(): LiveSession = VideoNow.openLive(app, 6, VideoRepository(fake.client)).also { live -> until { !live.loading } }

    @Test
    fun `falling behind speeds up and far behind starts over`() {
        assertEquals(1f, catchUpSpeed(5_000, 1f))
        assertEquals(1.1f, catchUpSpeed(9_000, 1f))
        assertEquals(1.1f, catchUpSpeed(5_000, 1.1f))
        assertEquals(1f, catchUpSpeed(3_000, 1.1f))
        assertNull(catchUpSpeed(31_000, 1f))
        assertEquals(listOf(0L, 1_000L, 2_000L, 4_000L, 8_000L, 15_000L, 15_000L), (0..6).map(::reconnectDelay))
    }

    @Test
    fun `live rooms and videos never play at the same time`() {
        val live = open()
        assertSame("同一个房间接着用", live, VideoNow.openLive(app, 5001, VideoRepository(fake.client)))
        VideoNow.open(app, "BV1", VideoStart(), VideoRepository(fake.client))
        assertNull(VideoNow.live)
        assertNotNull(VideoNow.session)
        open()
        assertNull(VideoNow.session)
        assertNotNull(VideoNow.live)
        VideoNow.onMusicPlaying()
        assertNull("页面没开着时音乐一放直播就关", VideoNow.live)
    }

    @Test
    fun `leaving a room that is not on air closes it`() {
        status = 0
        val live = open()
        until { live.status == LiveStatus.OFFLINE }
        VideoNow.enterPage()
        VideoNow.leavePage(live)
        assertNull(VideoNow.live)
        status = 1
        val on = open()
        until { on.play != null }
        VideoNow.enterPage()
        VideoNow.leavePage(on)
        assertSame(on, VideoNow.miniLive)
    }

    @Test
    fun `leaving a page does not close what was opened after it`() {
        val repo = VideoRepository(fake.client)
        val live = open()
        VideoNow.enterPage()
        val video = VideoNow.open(app, "BV1", VideoStart(), repo)
        VideoNow.leavePage(live)
        assertSame(video, VideoNow.session)
        VideoNow.enterPage()
        // 自己没打开成功，离开时还是要关
        VideoNow.leavePage(video)
        assertNull(VideoNow.session)
        assertFalse(VideoNow.pageVisible)
    }

    @Test
    fun `messages update the room`() {
        val live = open()
        until { live.play != null }
        live.receive(listOf(
            LiveEvent.Watched("3万人看过"), LiveEvent.Online(9), LiveEvent.Likes(50_000), LiveEvent.RoomChanged("换个标题", "", ""), LiveEvent.Notice("注意言行", false)
        ))
        assertEquals("3万人看过", live.watched)
        assertEquals(50_000, live.likes)
        assertEquals("换个标题", live.room!!.title)
        assertEquals("编程", live.room!!.area)
        assertEquals("注意言行", live.notice)
        live.receive(listOf(LiveEvent.Stopped(round = false)))
        assertEquals(LiveStatus.OFFLINE, live.status)
        assertFalse(live.watchable)
    }

    // ==================== 聊天和弹幕 ====================

    private fun say(text: String, mode: Int = 1, color: Int = 0xFFFFFF) = LiveEvent.Danmaku(0, "甲", text, color, mode)

    @Test
    fun `the chat keeps only the recent part`() {
        val log = LiveChatLog()
        log.add(List(500) { say("$it") })
        assertEquals(LiveChatLog.KEEP, log.lines.size)
        log.add(listOf(say("有广告")), listOf("广告"))
        assertEquals(499L, log.lines.last().id)
        log.following = false
        log.add(List(300) { say("$it") })
        assertEquals("往上翻着时多留一些", 500, log.lines.size)
        log.following = true
        log.add(listOf(LiveEvent.Gift("甲", "小花花", 1), LiveEvent.Gift("甲", "小花花", 2), LiveEvent.Gift("乙", "小花花", 1), LiveEvent.Enter("丙")))
        assertEquals(3, (log.lines[LiveChatLog.KEEP - 2].event as LiveEvent.Gift).count)
        assertEquals("丙", log.entered)
    }

    @Test
    fun `super chats stay pinned until their time or removal`() {
        val log = LiveChatLog()
        log.add(listOf(LiveEvent.SuperChat(1, 0, "甲", "", 30, "一", 100), LiveEvent.SuperChat(2, 0, "乙", "", 50, "二", 200)))
        assertEquals(listOf(2L, 1L), log.pinned.map { it.id })
        log.unpinExpired(100)
        assertEquals(listOf(2L), log.pinned.map { it.id })
        log.add(listOf(LiveEvent.SuperChatRemoved(listOf(2))))
        assertTrue(log.pinned.isEmpty())
        assertEquals(1, log.lines.size)
    }

    @Test
    fun `waiting danmaku are limited and follow the settings`() {
        val settings = DanmakuSettings(mergeDuplicate = false)
        val queue = LiveDanmakuQueue()
        queue.offer(say("没人看"), settings, 0)
        assertNull(queue.peek())
        queue.active = true
        repeat(200) { queue.offer(say("$it"), settings, it.toLong()) }
        assertEquals("140", queue.peek()!!.content)
        queue.clear()
        queue.offer(say("有广告"), settings.copy(blockWords = listOf("广告")), 0)
        assertNull(queue.peek())
        val merging = settings.copy(mergeDuplicate = true)
        queue.offer(say("哈哈"), merging, 0)
        queue.offer(say("哈哈"), merging, 1_000)
        assertNotNull(queue.take())
        assertNull("刚飞过一样的就不再飞", queue.take())
        queue.offer(say("哈哈"), merging, 10_000)
        assertNotNull(queue.take())
    }

    @Test
    fun `a danmaku never runs into the one before it`() {
        val lanes = LiveDanmakuLanes(2, 1000f, 8000, 16f)
        assertEquals(listOf(0, 1, -1), listOf(0L, 100L, 200L).map { lanes.scroll(it, 200f) })
        assertEquals("长得多的会追上", -1, lanes.scroll(2000, 1500f))
        assertEquals(0, lanes.scroll(2000, 200f))
        assertEquals(listOf(0, 1, -1), List(3) { lanes.fixed(0, bottom = false) })
        assertEquals(0, lanes.fixed(0, bottom = true))
        assertEquals(0, lanes.fixed(60_000, bottom = false))
    }

    @Test
    fun `links open where they belong`() {
        assertEquals(BiliTarget.Video("BV1xx411c7mD"), biliTarget("https://www.bilibili.com/video/BV1xx411c7mD?p=2"))
        assertEquals(BiliTarget.Read(123), biliTarget("https://www.bilibili.com/read/mobile/123"))
        assertEquals(BiliTarget.Room(5001), biliTarget("https://live.bilibili.com/5001?from=x"))
        assertTrue(biliTarget("https://bilibili.com.example.test/video/BV1xx411c7mD") is BiliTarget.Web)
    }
}
