package top.nekoh2o.player.ui.screens.video

import android.net.Uri
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.delay
import okhttp3.mockwebserver.MockResponse
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.bilibili.*
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.store.HiddenVideos
import top.nekoh2o.player.data.store.VideoLocalStore

/** 评论草稿、楼中楼定位、私信页面状态和本机隐藏记录。 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class VideoInteractStateTest {
    private val server = FakeBiliServer()
    private val repo = VideoRepository(server.client)
    private val scope = CoroutineScope(Dispatchers.Unconfined)
    private val app get() = RuntimeEnvironment.getApplication()

    @Before
    fun setUp() {
        BiliSession.init(app)
        BiliSession.logout()
        BiliSession.importCookie("SESSDATA=s; bili_jct=token; DedeUserID=42")
    }

    @After
    fun tearDown() {
        BiliSession.logout()
        server.close()
    }

    private fun until(what: String, test: () -> Boolean) = runBlocking {
        repeat(300) { if (test()) return@runBlocking; delay(10) }
        throw AssertionError("没等到：$what")
    }

    private val gif = "GIF89a".toByteArray() + byteArrayOf(1, 0, 1, 0, 0, 0, 0) + ByteArray(0).let {
        val frame = byteArrayOf(0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 0)
        frame + frame + 0x3B
    }
    private val jpeg = byteArrayOf(-1, -40, -1, 0)

    private class Draft(scope: CoroutineScope, read: (Uri) -> ByteArray, upload: suspend (ByteArray) -> UploadedPicture, sent: CommentItem?) {
        val said = mutableListOf<String>()
        val posts = mutableListOf<List<String>>()
        val draft = CommentDraft(
            scope, { read(it) }, upload,
            { text, _, _, pictures -> posts += listOf(text) + pictures.map { it.url }; sent },
            { said += it }, { it.message.orEmpty() }
        )
    }

    private fun comment(id: Long, pictures: Int = 0, replies: Int = 0) =
        CommentItem(id, "u$id", "", "c$id", ctime = 1000 + id, replyCount = replies, pictures = List(pictures) { BiliPicture("p") })

    @Test
    fun `moving pictures need a membership`() {
        val it = Draft(scope, { gif }, { UploadedPicture("u", 1, 1, 1.0) }, comment(1, pictures = 1))
        it.draft.start(null, null)
        it.draft.add(listOf(Uri.parse("a://1")), vip = false)
        assertTrue(it.draft.pictures.isEmpty())
        assertTrue("大会员" in it.said.single())
        it.draft.add(listOf(Uri.parse("a://1")), vip = true)
        assertTrue(it.draft.pictures.single().animated)
    }

    @Test
    fun `at most nine pictures and unreadable ones are explained`() {
        val it = Draft(scope, { uri -> if (uri.toString() == "a://2") throw PictureProblem("读不出来") else jpeg }, { UploadedPicture("u", 1, 1, 1.0) }, null)
        it.draft.start(null, null)
        it.draft.add((1..12).map { i -> Uri.parse("a://$i") }, vip = false)
        assertEquals(8, it.draft.pictures.size)
        assertEquals(2, it.said.size)
    }

    @Test
    fun `a failed upload keeps everything and retries only the rest`() {
        var broken = true
        val uploads = mutableListOf<Int>()
        val it = Draft(scope, { uri -> jpeg + uri.toString().last().code.toByte() }, { bytes ->
            val id = bytes.last() - '0'.code
            uploads += id
            if (id == 2 && broken) throw PictureProblem("网断了")
            UploadedPicture("u$id", 1, 1, 1.0)
        }, comment(1, pictures = 2))
        it.draft.start(null, null)
        it.draft.text = "看图"
        it.draft.add(listOf(Uri.parse("a://1"), Uri.parse("a://2")), vip = false)
        it.draft.submit()
        assertTrue(it.posts.isEmpty())
        assertEquals("网断了", it.said.last())
        assertTrue(it.draft.open && it.draft.pictures.size == 2 && it.draft.text == "看图")
        broken = false
        it.draft.submit()
        assertEquals(listOf(listOf("看图", "u1", "u2")), it.posts)
        assertEquals(listOf(1, 2, 2), uploads)
        assertFalse(it.draft.open)
        assertTrue(it.draft.pictures.isEmpty() && it.draft.text.isEmpty())
    }

    @Test
    fun `cancelling while uploading sends nothing`() {
        val gate = CompletableDeferred<UploadedPicture>()
        val it = Draft(scope, { jpeg }, { gate.await() }, null)
        it.draft.start(null, null)
        it.draft.add(listOf(Uri.parse("a://1")), vip = false)
        it.draft.submit()
        assertEquals(1, it.draft.uploading)
        it.draft.cancel()
        gate.complete(UploadedPicture("u", 1, 1, 1.0))
        assertTrue(it.posts.isEmpty())
        assertTrue(it.draft.open && !it.draft.sending && it.draft.pictures.size == 1)
    }

    @Test
    fun `other formats are converted but moving ones are not`() {
        assertEquals(jpeg.toList(), uploadable(jpeg) { throw AssertionError("不用转") }.toList())
        assertEquals(jpeg.toList(), uploadable("heic".toByteArray()) { jpeg }.toList())
        val big = jpeg + ByteArray(PICTURE_MAX_BYTES)
        assertEquals(jpeg.toList(), uploadable(big) { jpeg }.toList())
        fun problem(block: () -> Unit) = runCatching(block).exceptionOrNull()!!.message!!
        assertTrue("太大" in problem { uploadable(gif + ByteArray(PICTURE_MAX_BYTES)) { null } })
        assertTrue("不是图片" in problem { uploadable("text".toByteArray()) { null } })
    }

    @Test
    fun `a thread can start from the reply that was tapped`() {
        val all = (1L..100L).map { comment(it) }
        var fetched = 0
        val list = CommentList(scope) { page ->
            fetched++
            CommentPage(all.drop((page - 1) * 20).take(20), 100, page + 1, page * 20 < 100)
        }
        list.refreshFrom(comment(50), 100) { throw AssertionError() }
        assertEquals(50L, list.items.first().rpid)
        assertEquals(60L, list.items.last().rpid)
        assertTrue(list.hasEarlier && list.hasMore)
        val before = fetched
        list.loadEarlier()
        assertEquals("同一页前面的已经在手上", before, fetched)
        assertEquals(41L, list.items.first().rpid)
        list.loadEarlier(); list.loadEarlier()
        assertEquals(1L, list.items.first().rpid)
        assertFalse(list.hasEarlier)
        list.loadMore()
        assertEquals((1L..80L).toList(), list.items.map { it.rpid })
        var missing = false
        list.refreshFrom(CommentItem(5000, "", "", "", ctime = 1030), 100) { missing = true }
        assertTrue(missing)
        assertEquals("找不到就从头开始", 1L, list.items.first().rpid)
        assertFalse(list.hasEarlier)
    }

    private val chatPath = "/svr_sync/v1/svr_sync/fetch_session_msgs"
    private fun message(seq: Int, sender: Int, time: Long = seq.toLong()) =
        """{"sender_uid":$sender,"msg_type":1,"content":"{\"content\":\"m$seq\"}","msg_seqno":$seq,"timestamp":$time,"msg_key":$seq}"""

    private fun page(vararg seqs: Int, more: Int = 0) =
        """{"code":0,"data":{"has_more":$more,"min_seqno":${seqs.minOrNull() ?: 0},"messages":[${seqs.sortedDescending().joinToString(",") { message(it, 7) }}]}}"""

    @Test
    fun `a chat pages back polls forward and marks read`() {
        server.on(chatPath) { request ->
            val url = request.requestUrl!!
            MockResponse().setBody(when {
                url.queryParameter("end_seqno") != null -> page(1, 2)
                url.queryParameter("begin_seqno") != null -> page(4, 5)
                else -> page(3, 4, more = 1)
            })
        }
        val chat = ChatState(MessageSession(7, name = "小七"), repo, scope, { jpeg })
        chat.open()
        until("第一页") { chat.loaded && !chat.loading }
        assertEquals(listOf(3L, 4L), chat.messages.map { it.seq })
        until("标记已读") { server.count("/session_svr/v1/session_svr/update_ack") == 1 }
        chat.loadOlder()
        until("往上翻") { chat.messages.size == 4 }
        assertFalse(chat.hasMore)
        runBlocking { chat.poll() }
        assertEquals(listOf(1L, 2L, 3L, 4L, 5L), chat.messages.map { it.seq })
        until("新消息也标记已读") { server.count("/session_svr/v1/session_svr/update_ack") == 2 }
        assertEquals("5", server.form("/session_svr/v1/session_svr/update_ack")["ack_seqno"])
    }

    @Test
    fun `text stays in the box until it is sent`() {
        server.json(chatPath, page(3))
        val send = "/web_im/v1/web_im/send_msg"
        server.json(send, """{"code":25003,"message":"x"}""")
        val chat = ChatState(MessageSession(7, name = "小七"), repo, scope, { jpeg })
        chat.open()
        until("打开") { chat.loaded && !chat.loading }
        val errors = java.util.concurrent.CopyOnWriteArrayList<String>()
        chat.draft = "你好"
        chat.sendText { errors += it.message.orEmpty() }
        until("报错") { errors.size == 1 && !chat.sending }
        assertTrue("隐私" in errors[0])
        assertEquals("你好", chat.draft)
        server.json(send, """{"code":0,"data":{"msg_key":4}}""")
        chat.sendText { errors += it.message.orEmpty() }
        until("发出去") { chat.draft.isEmpty() && !chat.sending }
        chat.draft = "长".repeat(700)
        chat.sendText { errors += it.message.orEmpty() }
        assertTrue("太长" in errors.last())
        assertEquals(2, server.count(send))
    }

    @Test
    fun `only recent messages of mine can be recalled`() {
        val chat = ChatState(MessageSession(7), repo, scope, { jpeg }, now = { 1000 })
        fun message(sender: Long, time: Long, recalled: Boolean = false) = ChatMessage(1, "1", sender, time, ChatContent.Text("a"), recalled)
        assertTrue(chat.canRecall(message(42, 900), 42))
        assertFalse(chat.canRecall(message(42, 800), 42))
        assertFalse(chat.canRecall(message(7, 900), 42))
        assertFalse(chat.canRecall(message(42, 900, recalled = true), 42))
    }

    @Test
    fun `sessions keep pinned ones first`() {
        val old = listOf(MessageSession(1, time = 5, pinned = true), MessageSession(2, time = 9), MessageSession(3, time = 8))
        val merged = MessageListState.arrange(listOf(MessageSession(3, time = 10, unread = 1)), old)
        assertEquals(listOf(1L, 3L, 2L), merged.map { it.peer })
        assertEquals(1, merged[1].unread)
    }

    @Test
    fun `hidden videos and the danmaku style are remembered`() {
        val store = VideoLocalStore.fresh(app)
        store.clearHidden()
        store.hideVideo("BV1")
        store.hideUp(8)
        store.hideComment(9)
        store.saveDanmakuStyle(DanmakuStyle(0x123456, 5, 99, true))
        val again = VideoLocalStore.fresh(app)
        assertEquals(HiddenVideos(listOf("BV1"), listOf(8L), listOf(9L)), again.hidden.value)
        assertEquals("认不出的字号换成标准", DanmakuStyle(0x123456, 5, 25, true), again.danmakuStyle.value)
        assertTrue(again.hidden.value.hides(VideoItem(bvid = "BV2", title = "", cover = "", upMid = 8)))
        assertFalse(again.hidden.value.hides(VideoItem(bvid = "BV2", title = "", cover = "")))
        repeat(VideoLocalStore.LIMIT + 5) { again.hideComment(it.toLong()) }
        assertEquals(VideoLocalStore.LIMIT, again.hidden.value.comments.size)
        again.clearHidden()
        assertEquals(0, VideoLocalStore.fresh(app).hidden.value.count)
    }

    @Test
    fun `colours can be typed`() {
        assertEquals(0x66CCFF, parseHexColor(" #66ccff "))
        assertNull(parseHexColor("66ccf"))
        assertNull(parseHexColor("-66ccf"))
        assertEquals("#00CD00", hexColor(0x00CD00))
    }

    @Test
    fun `moving thumbnails only fetch the first frame`() {
        assertEquals("https://i0.hdslb.com/a.gif@320w_1s.webp", biliThumbnail("https://i0.hdslb.com/a.gif", 320))
        assertEquals("https://i0.hdslb.com/a.jpg@320w.webp", biliThumbnail("https://i0.hdslb.com/a.jpg", 320))
    }
}
