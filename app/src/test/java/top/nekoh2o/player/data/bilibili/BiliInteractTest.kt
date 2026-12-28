package top.nekoh2o.player.data.bilibili

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import okhttp3.mockwebserver.MockResponse
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** 发评论带图、举报、不感兴趣、弹幕样式、高级弹幕权限和私信：只对着本地假服务器核对请求和返回。 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class BiliInteractTest {
    private val server = FakeBiliServer()
    private val client get() = server.client

    @Before
    fun setUp() {
        BiliSession.init(RuntimeEnvironment.getApplication())
        BiliSession.logout()
        assertTrue(BiliSession.importCookie("SESSDATA=s; bili_jct=token; DedeUserID=42"))
    }

    @After
    fun tearDown() {
        BiliSession.logout()
        server.close()
    }

    private suspend fun refused(code: Int, expected: String, block: suspend () -> Unit) {
        try {
            block()
            fail("应该失败：$expected")
        } catch (e: BiliHttpException) {
            assertEquals(code, e.code)
            assertTrue("「${e.message}」里应该有「$expected」", expected in e.message)
        }
    }

    private val jpeg = byteArrayOf(-1, -40, -1, 1, 2, 3)

    @Test
    fun `vip state comes with the account and survives a restart of the session`() = runBlocking {
        server.json("/x/web-interface/nav", """{"code":0,"data":{"isLogin":true,"mid":42,"uname":"猫","face":"","vipStatus":1}}""")
        client.nav()
        assertTrue(BiliSession.account.value.vip)
        server.json("/x/web-interface/nav", """{"code":0,"data":{"isLogin":true,"mid":42,"uname":"猫","face":"","vipStatus":0}}""")
        client.nav()
        assertFalse(BiliSession.account.value.vip)
    }

    @Test
    fun `a picture is uploaded as a form file and put into the comment`() = runBlocking {
        val upload = "/x/dynamic/feed/draw/upload_bfs"
        server.json(upload, """{"code":0,"data":{"image_url":"http://i0.hdslb.com/bfs/new_dyn/a.jpg","image_width":800,"image_height":600,"img_size":12.5}}""")
        val picture = client.uploadPicture(jpeg)
        assertEquals(UploadedPicture("https://i0.hdslb.com/bfs/new_dyn/a.jpg", 800, 600, 12.5), picture)
        val body = server.last(upload).body.clone().readByteArray().toString(Charsets.ISO_8859_1)
        for (part in listOf("name=\"file_up\"; filename=\"image.jpg\"", "Content-Type: image/jpeg", "name=\"biz\"", "new_dyn", "name=\"csrf\"", "token")) {
            assertTrue(part, part in body)
        }

        server.json("/x/v2/reply/add", """{"code":0,"data":{"reply":{"rpid":9,"content":{"message":"","pictures":[{"img_src":"https://i0.hdslb.com/a.jpg"}]}}}}""")
        val sent = client.postComment(1, "", pictures = listOf(picture))!!
        assertEquals(1, sent.pictures.size)
        assertEquals(
            Json.parseToJsonElement("""[{"img_src":"https://i0.hdslb.com/bfs/new_dyn/a.jpg","img_width":800,"img_height":600,"img_size":12.5}]"""),
            Json.parseToJsonElement(server.form("/x/v2/reply/add").getValue("pictures"))
        )
        client.postComment(1, "没有图")
        assertNull(server.form("/x/v2/reply/add")["pictures"])
    }

    @Test
    fun `wrong files never leave the device`() = runBlocking {
        refused(-1, "只能发") { client.uploadPicture("not a picture".toByteArray()) }
        refused(-1, "太大") { client.uploadPicture(jpeg + ByteArray(PICTURE_MAX_BYTES)) }
        assertEquals(0, server.count("/x/dynamic/feed/draw/upload_bfs"))
    }

    @Test
    fun `cancelling an upload returns at once`() = runBlocking {
        server.on("/x/dynamic/feed/draw/upload_bfs") { MockResponse().setBody("{}").setHeadersDelay(5, java.util.concurrent.TimeUnit.SECONDS) }
        val job = CoroutineScope(coroutineContext).async { client.uploadPicture(jpeg) }
        while (server.count("/x/dynamic/feed/draw/upload_bfs") == 0) delay(10)
        withTimeout(1500) { job.cancel(); runCatching { job.join() } }
        assertTrue(job.isCancelled)
    }

    @Test
    fun `reporting a comment sends the reason and only explains other`() = runBlocking {
        client.reportComment(1, 2, ReportReason.SPOILER, "不该带上")
        assertEquals(mapOf("type" to "1", "oid" to "1", "rpid" to "2", "reason" to "5", "csrf" to "token"), server.form("/x/v2/reply/report"))
        client.reportComment(1, 2, ReportReason.OTHER, "冒充官方")
        assertEquals("冒充官方", server.form("/x/v2/reply/report")["content"])
        server.json("/x/v2/reply/report", """{"code":12008,"message":"已经举报过了"}""")
        refused(12008, "已经举报过") { client.reportComment(1, 2, ReportReason.AD) }
    }

    @Test
    fun `dislike tells video from uploader`() = runBlocking {
        val item = VideoItem(bvid = "BV1", aid = 7, title = "", cover = "", upMid = 8)
        client.dislike(item, wholeUp = false)
        val path = "/x/web-interface/feedback/dislike"
        val form = server.form(path)
        assertEquals(listOf("1", "7", "8", "av"), listOf("reason_id", "id", "mid", "goto").map { form[it] })
        assertTrue(server.query(path, "w_rid")!!.isNotEmpty())
        client.dislike(item, wholeUp = true)
        assertEquals("4", server.form(path)["reason_id"])
        assertEquals("https://www.bilibili.com/appeal/?avid=7&bvid=BV1", videoReportPage(item))
    }

    @Test
    fun `danmaku options reach the server`() = runBlocking {
        val path = "/x/v2/dm/post"
        server.json(path, """{"code":0,"data":{"dmid":123456789012345678}}""")
        val style = DanmakuStyle(color = 0xFE0302, mode = 5, size = 36)
        assertEquals(123456789012345678, client.sendDanmaku(11, 22, "你好", 1500, style))
        val form = server.form(path)
        assertEquals(listOf("11", "22", "你好", "1500", "5", "36", "16646914", "token"), listOf("oid", "aid", "msg", "progress", "mode", "fontsize", "color", "csrf").map { form[it] })
        assertNull(form["colorful"])
        assertTrue(server.query(path, "w_rid")!!.isNotEmpty())
        client.sendDanmaku(11, 22, "渐变", 0, style.copy(gradient = true))
        assertEquals("60001", server.form(path)["colorful"])
        client.sendDanmaku(11, 22, "[]", 0, style, mode = 7)
        assertEquals("7", server.form(path)["mode"])
        for ((code, words) in listOf(36703 to "太快", 36706 to "顶部", 36708 to "彩色", 36709 to "权限", 36718 to "大会员")) {
            server.json(path, """{"code":$code,"message":"x"}""")
            refused(code, words) { client.sendDanmaku(11, 22, "a", 0, style) }
        }
    }

    @Test
    fun `advanced permission is read first and bought only on request`() = runBlocking {
        val state = "/x/dm/adv/state"
        server.json(state, """{"code":0,"data":{"coins":2,"accept":true,"hasBuy":false}}""")
        assertEquals(AdvancedPermission(2, requested = false, granted = false, open = true), client.advancedPermission(11))
        assertEquals("sp", server.query(state, "mode"))
        assertEquals("只是查一下不能花钱", 0, server.count("/x/dm/adv/buy"))
        server.json(state, """{"code":0,"data":{"coins":2,"confirm":2,"accept":true,"hasBuy":true}}""")
        assertFalse(client.advancedPermission(11).granted)
        server.json(state, """{"code":0,"data":{"coins":2,"confirm":1,"accept":true,"hasBuy":true}}""")
        assertTrue(client.advancedPermission(11).granted)
        client.requestAdvancedPermission(11)
        assertEquals(mapOf("cid" to "11", "mode" to "sp", "csrf" to "token"), server.form("/x/dm/adv/buy"))
        server.json("/x/dm/adv/buy", """{"code":-107,"message":"硬币不足"}""")
        refused(-107, "硬币不够") { client.requestAdvancedPermission(11) }
    }

    // ==================== 私信 ====================

    @Test
    fun `sessions get names from the user cards`() = runBlocking {
        server.json("/session_svr/v1/session_svr/get_sessions", """{"code":0,"data":{"has_more":1,"session_list":[
            {"talker_id":7,"session_type":1,"unread_count":3,"top_ts":1,"is_dnd":1,"session_ts":1700000000000000,"max_seqno":99,
             "last_msg":{"sender_uid":7,"msg_type":1,"content":"{\"content\":\"在吗\"}","msg_seqno":99,"timestamp":1700000000,"msg_key":7245963000000000123,"msg_status":0}},
            {"talker_id":8,"session_type":1,"system_msg_type":7,"account_info":{"name":"UP主小助手","pic_url":"//i0.hdslb.com/x.png"},"session_ts":5,"last_msg":null},
            {"talker_id":9,"session_type":2,"group_name":"粉丝团","group_cover":"","session_ts":4,"last_msg":{}}]}}""")
        server.json("/account/v1/user/cards", """{"code":0,"data":[{"mid":7,"name":"小七","face":"http://i0.hdslb.com/7.jpg"}]}""")
        val page = client.messageSessions()
        assertTrue(page.hasMore)
        val (friend, helper, group) = page.items
        assertEquals("小七", friend.name)
        assertEquals("https://i0.hdslb.com/7.jpg", friend.face)
        assertTrue(friend.pinned && friend.muted && friend.unread == 3)
        assertEquals("在吗", friend.last!!.summary())
        assertEquals("7245963000000000123", friend.last!!.key)
        assertEquals("UP主小助手", helper.name)
        assertTrue(group.group && group.name == "粉丝团")
        assertEquals("只问没有名字的用户", "7", server.query("/account/v1/user/cards", "uids"))
        client.messageSessions(before = 4)
        assertEquals("4", server.query("/session_svr/v1/session_svr/get_sessions", "end_ts"))
    }

    @Test
    fun `someone never talked to can still be opened`() = runBlocking {
        server.json("/session_svr/v1/session_svr/session_detail", """{"code":1000004,"message":"会话不存在"}""")
        server.json("/account/v1/user/cards", """{"code":0,"data":[{"mid":7,"name":"小七","face":""}]}""")
        assertEquals(MessageSession(7, name = "小七"), client.messageSession(7))
    }

    @Test
    fun `messages come oldest first with emotes`() = runBlocking {
        val path = "/svr_sync/v1/svr_sync/fetch_session_msgs"
        server.json(path, """{"code":0,"data":{"has_more":1,"min_seqno":10,"max_seqno":12,"e_infos":[{"text":"[doge]","url":"http://i0.hdslb.com/d.png"}],"messages":[
            {"sender_uid":7,"msg_type":2,"content":"{\"url\":\"https://i0.hdslb.com/p.gif\",\"width\":10,\"height\":20}","msg_seqno":12,"timestamp":12,"msg_key":12,"msg_status":0},
            {"sender_uid":42,"msg_type":5,"content":"10","msg_seqno":11,"timestamp":11,"msg_key":11,"msg_status":0},
            {"sender_uid":42,"msg_type":1,"content":"{\"content\":\"[doge]\"}","msg_seqno":10,"timestamp":10,"msg_key":10,"msg_status":0}]}}""")
        val page = client.messages(MessageSession(7), before = 13)
        assertEquals("13", server.query(path, "end_seqno"))
        assertEquals(mapOf("[doge]" to "https://i0.hdslb.com/d.png"), page.emotes)
        assertEquals(10L, page.minSeq)
        val merged = mergeMessages(emptyList(), page.items)
        assertEquals("撤回通知本身不显示", listOf("10", "12"), merged.map { it.key })
        assertTrue("被撤回的那条要变样子", merged[0].recalled)
        assertEquals(ChatContent.Picture(BiliPicture("https://i0.hdslb.com/p.gif", 10f, 20f)), merged[1].content)
        client.messages(MessageSession(7), after = 12)
        assertEquals("12", server.query(path, "begin_seqno"))
        assertNull(server.query(path, "end_seqno"))
    }

    @Test
    fun `every kind of message has something to show`() {
        fun parse(type: Int, content: String) = parseChatContent(type, content)
        assertEquals(ChatContent.Text("你好"), parse(1, """{"content":"你好"}"""))
        assertEquals(
            ChatContent.Card("标题", "作者", "https://i0.hdslb.com/c.jpg", bvid = "BV1xx411c7mD"),
            parse(7, """{"title":"标题","author":"作者","thumb":"http://i0.hdslb.com/c.jpg","source":5,"bvid":"BV1xx411c7mD"}""")
        )
        val notice = parse(10, """{"title":"通知","text":"正文","jump_text":"去看看","jump_uri":"https://www.bilibili.com/x","modules":[{"title":"时间","detail":"今天"}]}""") as ChatContent.Card
        assertEquals("正文\n时间：今天", notice.text)
        assertEquals("去看看", notice.action)
        assertEquals("BV1xx411c7mD", (parse(11, """{"title":"新视频","bvid":"BV1xx411c7mD","cover":""}""") as ChatContent.Card).bvid)
        assertEquals("https://www.bilibili.com/read/cv5", (parse(12, """{"title":"专栏","rid":5}""") as ChatContent.Card).url)
        assertEquals("BV1xx411c7mD", (parse(14, """{"title":"分享","url":"https://www.bilibili.com/video/BV1xx411c7mD?p=1"}""") as ChatContent.Card).bvid)
        assertEquals(ChatContent.Tip("对方关注了你"), parse(18, """{"content":"[{\"text\":\"对方关注了你\"}]"}"""))
        assertEquals(ChatContent.Tip("入群"), parse(306, """{"content":"入群"}"""))
        assertEquals(ChatContent.Recall("7245963000000000123"), parse(5, "7245963000000000123"))
        for ((type, content) in listOf(99 to "{}", 1 to "坏的", 2 to """{"url":"javascript:alert(1)"}""", 7 to "{}")) {
            assertEquals("$type $content", ChatContent.Unknown, parse(type, content))
        }
        assertEquals("不能打开网页以外的地址", "", (parse(14, """{"title":"a","url":"intent://x"}""") as ChatContent.Card).url)
    }

    @Test
    fun `sending text pictures and recalls`() = runBlocking {
        val path = "/web_im/v1/web_im/send_msg"
        server.json(path, """{"code":0,"data":{"msg_key":7245963000000000123}}""")
        assertEquals("7245963000000000123", client.sendMessage(7, OutgoingMessage.Text("引号\"和\n换行")).key)
        var form = server.form(path)
        assertEquals(listOf("42", "7", "1", "1", "0", "token", "token"), listOf("msg[sender_uid]", "msg[receiver_id]", "msg[receiver_type]", "msg[msg_type]", "msg[msg_status]", "csrf", "csrf_token").map { form[it] })
        assertEquals("""{"content":"引号\"和\n换行"}""", form["msg[content]"])
        assertEquals(form["msg[dev_id]"], server.query(path, "w_dev_id"))
        assertEquals("7", server.query(path, "w_receiver_id"))
        assertTrue(server.query(path, "w_rid")!!.isNotEmpty())
        client.sendMessage(7, OutgoingMessage.Picture(UploadedPicture("https://i0.hdslb.com/a.png", 3, 4, 5.0), "png"))
        form = server.form(path)
        assertEquals("2", form["msg[msg_type]"])
        assertEquals("https://i0.hdslb.com/a.png", Json.parseToJsonElement(form.getValue("msg[content]")).text("url"))
        client.sendMessage(7, OutgoingMessage.Recall("7245963000000000123"))
        form = server.form(path)
        assertEquals(listOf("5", "7245963000000000123"), listOf(form["msg[msg_type]"], form["msg[content]"]))
        server.json(path, """{"code":21047,"message":"x"}""")
        refused(21047, "只能发 1 条") { client.sendMessage(7, OutgoingMessage.Text("a")) }
    }

    @Test
    fun `read pin and mute`() = runBlocking {
        val session = MessageSession(7)
        client.markMessagesRead(session, 99)
        assertEquals("99", server.form("/session_svr/v1/session_svr/update_ack")["ack_seqno"])
        client.pinMessageSession(session, true)
        assertEquals("0", server.form("/session_svr/v1/session_svr/set_top")["op_type"])
        client.muteMessageSession(session, true)
        val form = server.form("/link_setting/v1/link_setting/set_msg_dnd")
        assertEquals(listOf("42", "1", "7"), listOf("uid", "setting", "dnd_uid").map { form[it] })
        server.json("/session_svr/v1/session_svr/single_unread", """{"code":0,"data":{"unfollow_unread":2,"follow_unread":3}}""")
        assertEquals(5, client.messageUnread())
    }

    // ==================== 图片和回复定位 ====================

    @Test
    fun `picture kinds are read from the content`() {
        fun gif(frames: Int): ByteArray {
            val frame = byteArrayOf(0x21, 0xF9.toByte(), 4, 0, 0, 0, 0, 0, 0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, 0x44, 1, 0)
            var out = "GIF89a".toByteArray() + byteArrayOf(1, 0, 1, 0, 0x80.toByte(), 0, 0) + ByteArray(6)
            repeat(frames) { out += frame }
            return out + 0x3B
        }
        assertEquals(PictureKind.GIF, pictureKind(gif(1)))
        assertFalse(isAnimated(gif(1)))
        assertTrue(isAnimated(gif(2)))
        assertFalse("截断的文件不能出错", isAnimated(gif(2).copyOf(25)))
        fun webp(flags: Int) = "RIFF0000WEBPVP8X".toByteArray() + byteArrayOf(10, 0, 0, 0, flags.toByte(), 0, 0, 0)
        assertEquals(PictureKind.WEBP, pictureKind(webp(0)))
        assertTrue(isAnimated(webp(0x12)))
        assertFalse(isAnimated(webp(0x10)))
        assertArrayEquals(arrayOf(PictureKind.JPEG, null, null), arrayOf(pictureKind(jpeg), pictureKind(ByteArray(0)), pictureKind("hello".toByteArray())))
    }

    private fun comment(id: Long) = CommentItem(rpid = id, uname = "", face = "", content = "", ctime = 1000 + id / 3)

    private suspend fun locate(target: Long, all: List<CommentItem>, count: Int = all.size): Pair<LocatedReply?, Int> {
        var requests = 0
        val found = locateReply(comment(target), count) { page ->
            requests++
            CommentPage(all.drop((page - 1) * 20).take(20), all.size, page + 1, page * 20 < all.size)
        }
        return found to requests
    }

    @Test
    fun `a reply is found in a few requests`() = runBlocking {
        val all = (1L..2000L).map(::comment)
        for (target in listOf(1L, 20L, 21L, 999L, 1000L, 2000L)) {
            val (found, requests) = locate(target, all)
            assertEquals(((target - 1) / 20 + 1).toInt(), found!!.page)
            assertEquals(((target - 1) % 20).toInt(), found.index)
            assertTrue("用了 $requests 次", requests <= 8)
        }
        // 打开评论区以后又来了几十条
        assertEquals(5, locate(95, (1L..100L).map(::comment), count = 60).first!!.page)
        // 被删了
        val (missing, requests) = locate(999, all.filter { it.rpid !in 990L..1010L })
        assertNull(missing)
        assertTrue(requests <= 9)
        assertNull(locate(5, emptyList(), count = 40).first)
    }
}
