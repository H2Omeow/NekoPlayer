package top.nekoh2o.player.ui.screens.video

import android.os.Looper
import java.time.Duration
import java.util.Calendar
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.bilibili.SteinChoice
import top.nekoh2o.player.data.bilibili.SteinNode
import top.nekoh2o.player.data.bilibili.SteinQuestion
import top.nekoh2o.player.data.bilibili.SteinVariable
import top.nekoh2o.player.data.repo.VideoRepository

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class VideoLogicTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    @After
    fun tearDown() = scope.cancel()

    /** 主线程用虚拟时钟，倒计时不用真的等。 */
    private fun runCurrent() = shadowOf(Looper.getMainLooper()).idle()
    private fun advance(millis: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(millis))

    // ==================== 历史记录 ====================

    @Test
    fun `history is grouped by local calendar day`() {
        fun at(month: Int, day: Int, hour: Int, minute: Int, second: Int = 0) =
            Calendar.getInstance().apply { clear(); set(2027, month, day, hour, minute, second) }.timeInMillis
        val now = at(Calendar.JANUARY, 1, 0, 30)
        assertEquals(Day.TODAY, dayOf(at(Calendar.JANUARY, 1, 0, 0) / 1000, now))
        assertEquals(Day.YESTERDAY, dayOf(at(Calendar.JANUARY, 0, 23, 59, 59) / 1000, now))
        assertEquals(Day.YESTERDAY, dayOf(at(Calendar.JANUARY, 0, 0, 0) / 1000, now))
        assertEquals(Day.EARLIER, dayOf(at(Calendar.JANUARY, -1, 23, 59, 59) / 1000, now))
    }

    // ==================== 正在看的视频 ====================

    /** 零点的视频要从头放，白天看了一半、留在底部小播放器里的那个不能接着用。 */
    @Test
    fun `opening a video afresh does not continue the one already open`() {
        val app = RuntimeEnvironment.getApplication()
        val repo = VideoRepository()
        val half = VideoNow.open(app, "BV1", VideoStart(), repo)
        assertSame("平时接着用同一个", half, VideoNow.open(app, "BV1", VideoStart(), repo))
        val fresh = VideoNow.reopen(app, "BV1", VideoStart(page = 1), repo)
        assertNotSame(half, fresh)
        assertSame("页面打开时用的就是新的这个", fresh, VideoNow.open(app, "BV1", VideoStart(page = 1), repo))
        VideoNow.close()
        assertNull(VideoNow.session)
    }

    // ==================== 小脚本 ====================

    @Test
    fun `conditions follow normal precedence and broken ones count as true`() {
        val vars = mapOf("a" to 2.0, "b" to 0.0)
        assertTrue(SteinScript.test("", vars))
        assertTrue(SteinScript.test("\$a>=2 && \$b==0", vars))
        assertFalse(SteinScript.test("\$a>2 || !(\$b==0)", vars))
        assertTrue(SteinScript.test("\$a+1*3 == 5", vars))
        assertFalse("没见过的变量当 0", SteinScript.test("\$missing>0", vars))
        assertTrue("写坏的条件不能挡住剧情", SteinScript.test("\$a >= ", vars))
        assertTrue(SteinScript.test("alert(1)", vars))
    }

    @Test
    fun `actions run in order and skip broken statements`() {
        val next = SteinScript.apply("\$a=\$a+1; 乱写 ;\$b=\$a*2;\$c=1/0", mapOf("a" to 1.0))
        assertEquals(2.0, next["a"])
        assertEquals(4.0, next["b"])
        assertNull("无穷大不写进变量", next["c"])
    }

    // ==================== 互动视频 ====================

    private fun choice(edge: Long, text: String, condition: String = "", action: String = "", default: Boolean = false) =
        SteinChoice(edge, edge * 100, text, condition, action, default)

    private fun node(edge: Long, question: SteinQuestion?, vars: List<SteinVariable> = emptyList()) =
        SteinNode(edge, "n$edge", question == null, question, vars, 0, 0)

    private val likes = SteinVariable("a", "好感度", 0.0, random = false, shown = true)
    private val played = mutableListOf<Pair<Long, Long>>()
    private var pauses = 0

    private fun story(vararg nodes: SteinNode) = SteinPlay(
        scope = scope, fetch = { edge -> nodes.first { it.edgeId == edge } },
        play = { cid, at -> played += cid to at }, pause = { pauses++ }
    ).also { it.start(10); runCurrent() }

    @Test
    fun `choices appear before the end hide unmet ones and carry variables over`() {
        val first = SteinQuestion(
            listOf(choice(1, "帮忙", action = "\$a=\$a+1"), choice(2, "隐藏", condition = "\$a>5")),
            startBeforeEndMs = 3000, pause = true
        )
        val story = story(node(0, first, listOf(likes)), node(1, null, listOf(likes)))
        story.onProgress(5000, 10_000)
        assertTrue(story.choices.isEmpty())
        story.onProgress(7200, 10_000)
        assertEquals(listOf("帮忙"), story.choices.map { it.text })
        assertEquals(1, pauses)
        story.choose(story.choices[0]); runCurrent()
        assertEquals(listOf(10L to 0L, 100L to 0L), played)
        assertEquals(listOf("好感度" to 1.0), story.shownVars)
        story.onEnded(9000)
        assertTrue("结局要提示", story.finished)
        assertTrue(story.canGoBack)

        story.back()
        assertEquals("回到选择前 3 秒", 10L to 4200L, played.last())
        assertEquals("变量也要退回去", listOf("好感度" to 0.0), story.shownVars)
        assertFalse(story.canGoBack)
    }

    @Test
    fun `the countdown picks the default and a manual choice cancels it`() {
        val timed = SteinQuestion(listOf(choice(1, "左"), choice(2, "右", default = true)), durationMs = 1000)
        val story = story(node(0, timed), node(1, timed), node(2, null))
        story.onProgress(10_000, 10_000)
        advance(500)
        story.choose(story.choices[0]); runCurrent()
        advance(3000)
        assertEquals("手动选过就不再自动选", 100L, played.last().first)
        story.onProgress(10_000, 10_000)
        advance(3000)
        assertEquals(200L, played.last().first)
    }

    @Test
    fun `segments without visible text continue on their own`() {
        val silent = SteinQuestion(listOf(choice(1, "")), silent = true)
        val story = story(node(0, silent), node(1, null))
        story.onProgress(10_000, 10_000)
        assertTrue(story.choices.isEmpty())
        story.onEnded(10_000); runCurrent()
        assertEquals(100L, played.last().first)
    }

    @Test
    fun `a story node arriving after its clip ended still continues`() {
        val silent = SteinQuestion(listOf(choice(1, "")), silent = true)
        var ready = false
        val story = SteinPlay(
            scope = scope,
            fetch = { edge -> if (edge == 0L && !ready) error("断网") else if (edge == 0L) node(0, silent) else node(1, null) },
            play = { cid, at -> played += cid to at }, pause = {}
        )
        story.start(10); runCurrent()
        story.onEnded(10_000); runCurrent()
        assertEquals(1, played.size)
        ready = true
        story.retry(); runCurrent()
        assertEquals(100L, played.last().first)
        assertFalse("新的一段不能沿用上一段的播完", story.finished)
    }

    @Test
    fun `a failed story request can be retried without restarting the part`() {
        var failures = 1
        val story = SteinPlay(
            scope = scope,
            fetch = { if (failures-- > 0) error("断网") else node(0, null) },
            play = { cid, at -> played += cid to at }, pause = {}
        )
        story.start(10); runCurrent()
        assertNotNull(story.error)
        story.retry(); runCurrent()
        assertNull(story.error)
        assertEquals(1, played.size)
    }

    // ==================== 评论正文和接着看 ====================

    @Test
    fun `comment text splits into emotes and seekable times`() {
        val tokens = commentTokens("[doge]曲目单：1:23 和01:02:03，比分3:75 [没有这个]", mapOf("[doge]" to "https://x"))
        assertEquals(
            listOf(
                CommentToken.Emote("[doge]", "https://x"), CommentToken.Plain("曲目单："), CommentToken.Time("1:23", 83_000),
                CommentToken.Plain(" 和"), CommentToken.Time("01:02:03", 3_723_000), CommentToken.Plain("，比分3:75 [没有这个]")
            ), tokens
        )
    }

    @Test
    fun `resuming skips the very start and the last seconds`() {
        assertFalse(worthResuming(4_000, 100))
        assertTrue(worthResuming(50_000, 100))
        assertFalse(worthResuming(95_000, 100))
        assertTrue("时长未知时照样接着放", worthResuming(95_000, 0))
    }
}
