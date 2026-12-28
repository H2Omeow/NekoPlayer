package top.nekoh2o.player.data.bilibili

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.util.concurrent.CopyOnWriteArrayList
import java.util.zip.DeflaterOutputStream
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okhttp3.mockwebserver.MockResponse
import okio.ByteString
import okio.ByteString.Companion.toByteString
import org.junit.After
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class BiliLiveTest {
    private val fake = FakeBiliServer()
    private val samples = LiveSamples()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    @After
    fun tearDown() { scope.cancel(); fake.close(); BiliSession.logout() }

    private fun serve(vararg paths: String) = paths.forEach { path ->
        fake.on(path) { MockResponse().setBody(samples.answer(it.requestUrl!!)!!) }
    }

    private fun message(json: String) = LivePacket.encode(LivePacket.MESSAGE, json.toByteArray())

    /** 版本 2：正文压缩过，里面是一串完整的包。 */
    private fun packed(vararg packets: ByteArray): ByteArray {
        val body = ByteArrayOutputStream().also { out -> DeflaterOutputStream(out).use { zip -> packets.forEach(zip::write) } }.toByteArray()
        return LivePacket.encode(LivePacket.MESSAGE, body).also { ByteBuffer.wrap(it).putShort(6, 2) }
    }

    private fun danmaku(text: String, mode: Int = 1, color: Int = 0xFFFFFF, emote: String = "\"{}\"") =
        """{"cmd":"DANMU_MSG","info":[[0,$mode,25,$color,1798368561826,0,0,"377cc29e",0,0,0,"",1,$emote],"$text",[0,"夜***",0,0,0,10000,1,""],[],[],[],0,3]}"""

    // ==================== 数据包 ====================

    @Test
    fun `packets carry a big endian header`() {
        assertArrayEquals(
            byteArrayOf(0, 0, 0, 19, 0, 16, 0, 1, 0, 0, 0, 7, 0, 0, 0, 1, 1, 2, 3), LivePacket.encode(LivePacket.AUTH, byteArrayOf(1, 2, 3))
        )
    }

    @Test
    fun `several packets and compressed ones are unpacked`() {
        val frames = LivePacket.decode(
            LivePacket.encode(LivePacket.AUTH_REPLY, """{"code":0}""".toByteArray()) + packed(message(danmaku("一")), message(danmaku("二")))
        )
        assertEquals(listOf(8, 5, 5), frames.map { it.op })
        assertEquals("二", (parseLiveMessage(frames.last().body.toString(Charsets.UTF_8)) as LiveEvent.Danmaku).text)
    }

    @Test
    fun `broken packets neither loop nor spoil the good ones`() {
        val good = message(danmaku("好的"))
        assertEquals(1, LivePacket.decode(good + byteArrayOf(0, 0, 0, 0, 0, 16, 0, 1, 0, 0, 0, 5, 0, 0, 0, 1)).size)
        assertEquals(1, LivePacket.decode(good + good.copyOf(30)).size)
        val broken = LivePacket.encode(LivePacket.MESSAGE, byteArrayOf(9, 9, 9)).also { ByteBuffer.wrap(it).putShort(6, 2) }
        assertEquals(1, LivePacket.decode(broken + good).size)
        assertTrue(LivePacket.decode(ByteArray(3)).isEmpty())
        assertTrue("解开大得离谱的丢掉", LivePacket.decode(packed(LivePacket.encode(5, ByteArray(9 * 1024 * 1024)))).isEmpty())
    }

    // ==================== 消息 ====================

    @Test
    fun `danmaku messages keep color position emote and masked name`() {
        val event = parseLiveMessage(danmaku("哭哭", 5, 0xFF0000, """{"url":"http://i0.hdslb.com/a.png"}""")) as LiveEvent.Danmaku
        assertEquals(LiveEvent.Danmaku(0, "夜***", "哭哭", 0xFF0000, 5, 25, "https://i0.hdslb.com/a.png", false, 3), event)
        assertTrue(parseLiveMessage(danmaku("尾巴").replace("DANMU_MSG", "DANMU_MSG:4:0:2:2:2:0")) is LiveEvent.Danmaku)
        assertNull(parseLiveMessage(danmaku(" ")))
        assertNull(parseLiveMessage("""{"cmd":"DANMU_MSG","info":"x"}"""))
        assertNull(parseLiveMessage("不是 JSON"))
    }

    @Test
    fun `other messages are recognised`() {
        fun parse(cmd: String, data: String, extra: String = "") = parseLiveMessage("""{"cmd":"$cmd","data":$data$extra}""")
        assertEquals(
            LiveEvent.Enter("想***"),
            parse("INTERACT_WORD_V2", """{"pb":"Egbmg7MqKioiAQEoATCEq4WqBziv2sPZBkDEgfq4qzRiAHjJztWLz9XF+hiaAQCyAVo="}""")
        )
        assertNull(parse("INTERACT_WORD_V2", """{"pb":"???"}"""))
        assertEquals(LiveEvent.Gift("甲", "小花花", 3), parse("SEND_GIFT", """{"uname":"甲","giftName":"小花花","num":3}"""))
        assertEquals(LiveEvent.Guard("乙", "舰长"), parse("GUARD_BUY", """{"username":"乙","gift_name":"舰长"}"""))
        assertEquals(LiveEvent.Online(842), parse("ONLINE_RANK_COUNT", """{"count":8,"online_count":842}"""))
        assertEquals(LiveEvent.Stopped(true), parse("PREPARING", "{}", ""","round":1"""))
        assertEquals(LiveEvent.Notice("违规", true), parse("CUT_OFF", "{}", ""","msg":"违规""""))
        assertEquals(LiveEvent.SuperChatRemoved(listOf(4)), parse("SUPER_CHAT_MESSAGE_DELETE", """{"ids":[4]}"""))
        assertNull(parse("STOP_LIVE_ROOM_LIST", "{}"))
    }

    // ==================== 长连接 ====================

    /** 本地的弹幕服务器：每次有人进房就调 [onAuth]，[received] 按连接分开记。 */
    private inner class Room(val onAuth: (WebSocket, Int) -> Unit) {
        val received = CopyOnWriteArrayList<CopyOnWriteArrayList<LivePacket.Frame>>()
        init {
            fake.on("/sub") {
                val frames = CopyOnWriteArrayList<LivePacket.Frame>().also(received::add)
                val index = received.size
                MockResponse().withWebSocketUpgrade(object : WebSocketListener() {
                    override fun onOpen(webSocket: WebSocket, response: Response) = Unit
                    override fun onMessage(webSocket: WebSocket, bytes: ByteString) {
                        val first = frames.isEmpty()
                        frames += LivePacket.decode(bytes.toByteArray())
                        if (first) onAuth(webSocket, index)
                    }
                })
            }
        }
    }

    private fun WebSocket.reply(code: Int) = send(LivePacket.encode(LivePacket.AUTH_REPLY, """{"code":$code}""".toByteArray()).toByteString())

    private fun until(done: () -> Boolean) {
        val limit = System.nanoTime() + 10_000_000_000
        while (!done()) { check(System.nanoTime() < limit) { "等太久了" }; Thread.sleep(10) }
    }

    private fun chat(events: MutableList<LiveEvent>, connected: MutableList<Boolean>, silenceMs: Long = 70_000) = LiveChat(
        scope, 5001, { LiveChatServer("口令", listOf("wss://chat.example.test:443/sub")) }, fake.client::openSocket,
        { connected += it }, { events += it }, heartbeatMs = 40, silenceMs = silenceMs
    ).also { it.start() }

    @Test
    fun `enters the room beats and reconnects after a drop`() {
        val room = Room { socket, index ->
            socket.reply(0)
            socket.send(packed(message(danmaku("第 $index 次"))).toByteString())
            if (index == 1) Thread { Thread.sleep(400); socket.close(1000, null) }.start()
        }
        val events = CopyOnWriteArrayList<LiveEvent>()
        val connected = CopyOnWriteArrayList<Boolean>()
        val chat = chat(events, connected)
        until { events.size >= 2 }
        chat.stop()
        assertEquals(listOf("第 1 次", "第 2 次"), events.map { (it as LiveEvent.Danmaku).text })
        assertEquals(listOf(true, false, true), connected.take(3))
        val auth = room.received.first().first()
        assertEquals(LivePacket.AUTH, auth.op)
        val hello = Json.parseToJsonElement(auth.body.toString(Charsets.UTF_8))
        assertEquals(listOf("5001", "2", "口令", "0"), listOf("roomid", "protover", "key", "uid").map { hello.text(it) })
        assertTrue(room.received.first().count { it.op == LivePacket.HEARTBEAT } > 2)
    }

    @Test
    fun `a refused key and a silent server both lead to a new connection`() {
        Room { socket, index -> socket.reply(if (index == 1) -101 else 0) }
        val connected = CopyOnWriteArrayList<Boolean>()
        val chat = chat(CopyOnWriteArrayList(), connected, silenceMs = 150)
        until { connected.size >= 4 }
        chat.stop()
        assertEquals(listOf(false, true, false, true), connected.take(4))
    }

    @Test
    fun `a flood drops arrivals first and keeps the newest danmaku`() {
        Room { _, _ -> }
        val events = CopyOnWriteArrayList<LiveEvent>()
        val chat = chat(events, CopyOnWriteArrayList())
        chat.queue(LiveEvent.Enter("甲"))
        repeat(250) { chat.queue(LiveEvent.Danmaku(0, "", "$it")) }
        until { events.isNotEmpty() && (events.last() as? LiveEvent.Danmaku)?.text == "249" }
        chat.stop()
        assertTrue(events.none { it is LiveEvent.Enter } || events.size < 251)
        assertEquals(listOf(500L, 2000L, 4000L, 8000L, 16000L, 30000L, 30000L), (0..6).map { LiveChat.retryDelay(it) })
    }

    // ==================== 接口 ====================

    private fun json(text: String): JsonElement = Json.parseToJsonElement(text)

    @Test
    fun `stream addresses prefer flv with h264`() {
        val state = parseLivePlay(json(samples.play(1)))
        assertEquals(LiveStatus.LIVE, state.status)
        assertEquals(
            listOf("https://a.example.test/live/264.flv?sign=1", "https://b.example.test/live/264.flv?sign=2",
                "https://a.example.test/hls/1.m3u8?sign=1", "https://b.example.test/hls/1.m3u8?sign=2"),
            state.play!!.lines.map { it.url }
        )
        assertEquals(listOf(false, false, true, true), state.play!!.lines.map { it.hls })
        assertEquals("超清", state.play!!.label)
        assertEquals(listOf(10000, 400, 250), state.play!!.qualities.map { it.first })
        val round = parseLivePlay(json(samples.play(2)))
        assertEquals(LiveStatus.ROUND, round.status)
        assertNull(round.play)
    }

    @Test
    fun `room details and the older endpoint behind them`() = runBlocking {
        serve("/xlive/web-room/v1/index/getInfoByRoom")
        val room = fake.client.liveRoom(6)
        assertEquals(listOf(5001L, 42L), listOf(room.roomId, room.uid))
        assertEquals("每晚八点开播\n聊聊播放器和猫", room.description)
        assertEquals(listOf("编程", "音乐", "聊天"), room.tags)
        assertEquals("生活 · 编程", room.areaText)
        assertEquals("这首歌叫什么名字呀", room.superChats.single().text)

        fake.json("/xlive/web-room/v1/index/getInfoByRoom", """{"code":-352,"message":"拦截"}""")
        fake.json("/room/v1/Room/get_info", """{"code":0,"data":{"room_id":5001,"uid":42,"title":"老接口","live_status":1,"live_time":"2026-12-27 18:01:42"}}""")
        fake.json("/live_user/v1/UserInfo/get_anchor_in_room", """{"code":0,"data":{"info":{"uname":"猫耳机研究所"}}}""")
        val basic = fake.client.liveRoom(6)
        assertEquals(listOf("老接口", "猫耳机研究所"), listOf(basic.title, basic.uname))
        assertEquals(1_798_365_702L, basic.startedAt)
        assertEquals(0L, beijingSeconds("0000-00-00 00:00:00"))
    }

    @Test
    fun `followed rooms ranks and areas`() = runBlocking {
        serve(
            "/xlive/web-ucenter/user/following", "/room/v1/Room/get_status_info_by_uids", "/xlive/app-room/v2/guardTab/topListNew",
            "/xlive/general-interface/v1/rank/queryContributionRank", "/room/v1/Area/getList", "/room/v3/area/getRoomList"
        )
        assertEquals(listOf(5001L, 5002L, 5003L), fake.client.liveFollowing().map { it.roomId })
        assertEquals(5001L, fake.client.liveRoomOf(42)!!.roomId)
        assertNull(fake.client.liveRoomOf(43))
        val room = LiveRoom(5001, 42, "", "")
        val (first, more) = fake.client.liveGuards(room, 1)
        assertEquals((1..23).toList(), first.map { it.rank })
        assertTrue(more)
        assertEquals(listOf(24, 25, 26), fake.client.liveGuards(room, 2).first.map { it.rank })
        assertEquals(9000L, fake.client.liveOnlineRank(room).first().score)
        assertEquals(listOf("陪伴学习", "编程", "科普"), fake.client.liveAreas().last().children.map { it.name })
        fake.client.liveRooms(11, 42, 2)
        assertEquals("42", fake.query("/room/v3/area/getRoomList", "area_id"))
    }

    // ==================== 搜索 ====================

    @Test
    fun `each kind of search has its own results`() = runBlocking {
        val path = "/x/web-interface/wbi/search/type"
        serve(path)
        val (rooms, more) = fake.client.searchLive("猫 & 狗", 1, "online")
        assertEquals("猫的直播间 0", rooms.first().title)
        assertTrue(more)
        assertEquals("猫 & 狗", fake.query(path, "keyword"))
        assertEquals("live_room", fake.query(path, "search_type"))
        val (users, moreUsers) = fake.client.searchUsers("猫", 2, "")
        assertEquals(listOf(5001L, 0L), users.take(2).map { it.liveRoom })
        assertEquals("知名宠物 UP 主", users[1].official)
        assertEquals(false, moreUsers)
        val article = fake.client.searchArticles("猫", 1, "click").first.first()
        assertTrue(article.title.startsWith("给猫听"))
        val season = fake.client.searchSeasons(SearchKind.FILM, "猫", 1).first.first()
        assertEquals("2002 · 日本 · 奇幻/冒险", season.about)
        assertEquals("9.6", season.score)
        assertEquals("media_ft", fake.query(path, "search_type"))
    }

    @Test
    fun `a blocked search is an error rather than an empty result`() = runBlocking {
        fake.json("/x/web-interface/wbi/search/type", """{"code":0,"data":{"v_voucher":"voucher"}}""")
        assertTrue(runCatching { fake.client.searchUsers("猫", 1, "") }.isFailure)
    }

    // ==================== 专栏 ====================

    @Test
    fun `new articles come in paragraphs`() {
        val article = parseArticle(100, json(samples.article))
        assertEquals("给猫听的歌单", article.title)
        val blocks = article.blocks
        assertTrue(blocks[0] is ArticleBlock.Heading)
        val spans = (blocks[1] as ArticleBlock.Paragraph).spans
        assertTrue(spans[1].bold)
        assertEquals("https://www.bilibili.com/video/BV1xx411c7mD", spans[3].link)
        assertTrue(blocks[2] is ArticleBlock.Picture)
        assertTrue(blocks[3] is ArticleBlock.Quote)
        assertEquals(2, (blocks[5] as ArticleBlock.ListItem).order)
        assertTrue(blocks.last() is ArticleBlock.Code)
    }

    @Test
    fun `older articles are a piece of html`() {
        val blocks = htmlBlocks(
            "<h1>标题</h1><p>第一段 <strong>粗</strong><br/>换行 &amp; <a href=\"javascript:alert(1)\">坏链接</a></p>" +
                "<figure><img data-src=\"//example.test/a.png\" width=\"800\" height=\"400\"/><figcaption>说明</figcaption></figure>" +
                "<ol><li><p>一</p></li><li><p>二</p></li></ol><ul><li>点</li></ul><blockquote>引用</blockquote><script"
        )
        assertTrue(blocks[0] is ArticleBlock.Heading)
        assertTrue((blocks[1] as ArticleBlock.Paragraph).spans.last().bold)
        val second = (blocks[2] as ArticleBlock.Paragraph).spans
        assertEquals("换行 & 坏链接", second.joinToString("") { it.text })
        assertTrue("不是网页地址的不能点", second.all { it.link.isEmpty() })
        assertEquals("说明", (blocks[3] as ArticleBlock.Picture).caption)
        assertEquals(listOf(1, 2, 0), blocks.subList(4, 7).map { (it as ArticleBlock.ListItem).order })
        assertTrue(blocks[7] is ArticleBlock.Quote)
    }

    // ==================== 互动 ====================

    @Test
    fun `sending says which words were refused`() = runBlocking {
        BiliSession.init(RuntimeEnvironment.getApplication())
        assertTrue(BiliSession.importCookie("SESSDATA=s; bili_jct=token; DedeUserID=42"))
        val path = "/msg/send"
        fake.json(path, """{"code":0,"message":"f","msg":"f","data":{}}""")
        assertTrue(runCatching { fake.client.sendLiveDanmaku(5001, "你好") }.isFailure)
        fake.json(path, """{"code":0,"message":"","msg":"","data":{}}""")
        fake.client.sendLiveDanmaku(5001, "你好")
        assertEquals("你好", fake.form(path)["msg"])
        assertEquals("5001", fake.form(path)["roomid"])
    }
}
