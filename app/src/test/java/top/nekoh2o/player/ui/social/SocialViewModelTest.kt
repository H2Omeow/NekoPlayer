package top.nekoh2o.player.ui.social

import android.app.Application
import android.content.res.Resources
import android.os.Looper
import androidx.activity.ComponentActivity
import androidx.activity.ComponentDialog
import androidx.activity.compose.setContent
import com.jakewharton.retrofit2.converter.kotlinx.serialization.asConverterFactory
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowDialog
import retrofit2.Retrofit
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.LocalStore
import top.nekoh2o.player.data.social.SocialApi
import top.nekoh2o.player.data.social.SocialListening
import top.nekoh2o.player.data.social.SocialProfile
import top.nekoh2o.player.data.social.SocialRepository
import top.nekoh2o.player.data.social.SocialSong
import top.nekoh2o.player.data.social.SocialSseConnection
import java.time.Duration
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** 对着本地假服务器跑真实的接口层：地址、请求内容和返回格式都一起核对。 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28], application = Application::class)
class SocialViewModelTest {
    private val server = MockWebServer()
    private val replies = ConcurrentHashMap<String, (RecordedRequest) -> MockResponse>()
    private val requests = CopyOnWriteArrayList<RecordedRequest>()
    private val app = RuntimeEnvironment.getApplication()
    private val local = LocalStore(app)
    private val played = mutableListOf<Triple<List<String>, Int, Long>>()
    private val social: SocialViewModel
    private val state get() = social.state.value
    private val released = CountDownLatch(1)

    init {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                requests += request
                return replies["${request.method} ${request.requestUrl!!.encodedPath}"]?.invoke(request)
                    ?: MockResponse().setResponseCode(404).setBody("""{"code":404,"msg":"没有这个接口"}""")
            }
        }
        server.start()
        on("GET /social/conversations") { """{"code":0,"conversations":[]}""" }
        on("GET /social/presence") { """{"code":0,"online":{}}""" }
        on("GET /social/playlists/mine") { """{"code":0,"playlists":[]}""" }
        val client = OkHttpClient()
        val json = Json { ignoreUnknownKeys = true; coerceInputValues = true; isLenient = true }
        val api = Retrofit.Builder().baseUrl(server.url("/")).client(client)
            .addConverterFactory(json.asConverterFactory("application/json".toMediaType()))
            .build().create(SocialApi::class.java)
        social = SocialViewModel(
            app, local,
            object : SocialHost {
                override fun play(songs: List<Song>, index: Int, positionMs: Long) {
                    played += Triple(songs.map { it.nm }, index, positionMs)
                }
                override fun keepPlaylist(name: String, songs: List<Song>) { local.createPlaylist(name, songs) }
            },
            SocialRepository(api),
            connect = { SocialSseConnection(client.newCall(Request.Builder().url(server.url("/social/events")).build())) }
        )
    }

    @After
    fun tearDown() {
        released.countDown()
        social.stop()
        idle()
        server.shutdown()
    }

    private fun on(route: String, body: (RecordedRequest) -> String) {
        replies[route] = { MockResponse().setBody(body(it)) }
    }

    private fun fail(route: String, status: Int, msg: String) {
        replies[route] = { MockResponse().setResponseCode(status).setBody("""{"code":$status,"msg":"$msg"}""") }
    }

    private fun idle() = shadowOf(Looper.getMainLooper()).idle()

    private fun waitFor(what: String, millis: Long = 5_000, done: () -> Boolean) {
        val end = System.nanoTime() + millis * 1_000_000
        while (true) {
            idle()
            if (done()) return
            check(System.nanoTime() < end) { "没等到：$what；提示=${state.toast}；请求=${requests.map { "${it.method} ${it.path}" }}" }
            Thread.sleep(5)
        }
    }

    /** 让主线程的时钟往前走，触发到点的任务。 */
    private fun advance(seconds: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(seconds))

    private fun sent(method: String, path: String) =
        requests.filter { it.method == method && it.requestUrl!!.encodedPath == path }

    private fun body(request: RecordedRequest): JsonObject =
        Json.parseToJsonElement(request.body.clone().readUtf8()).jsonObject

    private fun start() {
        social.start("me")
        waitFor("登录后的第一轮请求") { !state.loadingConversations && state.published != null }
    }

    private fun conversation(unread: Int = 0) =
        """{"id":"c1","peerId":"1","peer":{"id":"1","nickname":"小鱼干"},"unread":$unread,"updatedAt":5}"""

    private fun message(seq: Int, text: String, owned: Boolean = false) =
        """{"id":"m$seq","seq":$seq,"conversationId":"c1","senderId":"${if (owned) "me" else "1"}","kind":"text","text":"$text","createdAt":$seq,"owned":$owned}"""

    /** 会话里有一条未读消息；已读到第几条由 [read] 记着。 */
    private fun chatRoutes() {
        var read = 0
        on("GET /social/conversations") { """{"code":0,"conversations":[${conversation(if (read >= 1) 0 else 1)}]}""" }
        on("GET /social/conversations/c1/messages") { request ->
            val after = request.requestUrl!!.queryParameter("afterSeq")?.toInt() ?: 0
            """{"code":0,"messages":[${if (after < 1) message(1, "在吗") else ""}],"conversation":${conversation()}}"""
        }
        on("POST /social/conversations/c1/read") { request ->
            read = body(request)["seq"]!!.jsonPrimitive.content.toInt()
            """{"code":0,"unread":0,"lastSeq":$read}"""
        }
    }

    // ==================== 私信 ====================

    @Test
    fun `messages count as read only while the chat is on screen`() {
        chatRoutes()
        start()
        assertEquals(1, state.unread)
        social.openChat("1")
        waitFor("聊天内容") { state.messages.size == 1 }
        assertTrue("聊天没露出来，不能算看过", sent("POST", "/social/conversations/c1/read").isEmpty())
        social.setChatShown(true)
        waitFor("已读") { state.unread == 0 }
        assertEquals(1, sent("POST", "/social/conversations/c1/read").size)

        // 播放器盖着、软件在后台时都不算
        requests.clear()
        social.setCovered(true)
        social.setChatShown(true)
        idle()
        assertTrue(sent("GET", "/social/conversations/c1/messages").isEmpty())
    }

    @Test
    fun `sending again after a failure uses the same number`() {
        chatRoutes()
        start()
        social.openChat("1")
        waitFor("聊天内容") { state.messages.size == 1 }
        fail("POST /social/messages", 500, "服务器忙")
        val results = mutableListOf<Boolean>()
        social.sendText("你好") { results += it }
        waitFor("发送失败") { results.size == 1 }
        assertEquals("服务器忙", state.toast)
        on("POST /social/messages") { """{"code":0,"message":${message(2, "你好", owned = true)}}""" }
        social.sendText("你好") { results += it }
        waitFor("发送成功") { results.size == 2 }
        social.sendText("你好") { results += it }
        waitFor("又发一条") { results.size == 3 }
        assertEquals(listOf(false, true, true), results)
        val ids = sent("POST", "/social/messages").map { body(it)["clientId"]!!.jsonPrimitive.content }
        assertEquals("没送到的重发要用原来的编号", ids[0], ids[1])
        assertNotEquals("送到以后再发就是新的一条", ids[1], ids[2])
        assertEquals(listOf("在吗", "你好"), state.messages.map { it.text })
    }

    @Test
    fun `a chat that cannot be read says why and can be retried`() {
        chatRoutes()
        start()
        fail("GET /social/conversations/c1/messages", 500, "服务器忙")
        social.openChat("1")
        waitFor("失败原因") { state.chatError == "服务器忙" }
        assertEquals("c1", state.active?.id)
        chatRoutes()
        social.retryChat()
        waitFor("聊天内容") { state.messages.size == 1 && state.chatError == null }
    }

    @Test
    fun `the conversation list shows the reason and recovers`() {
        fail("GET /social/conversations", 500, "服务器忙")
        social.start("me")
        waitFor("失败原因") { state.conversationsError == "服务器忙" }
        assertNull("列表读不出来不弹提示", state.toast)
        chatRoutes()
        social.refreshConversations()
        waitFor("重试后有了") { state.conversations.size == 1 && state.conversationsError == null }
    }

    @Test
    fun `pushed messages arrive without another request`() {
        chatRoutes()
        val event = """{"message":${message(2, "新消息")},"conversation":${conversation(2)},"peerId":"1"}"""
        replies["GET /social/events"] = {
            released.await(3, TimeUnit.SECONDS)
            MockResponse().setHeader("Content-Type", "text/event-stream")
                .setBody("event: ready\ndata: {}\n\nevent: message\ndata: $event\n\nevent: follow\ndata: {}\n\n")
        }
        start()
        released.countDown()
        waitFor("推送的消息") { state.unread == 2 }
        waitFor("新粉丝") { state.toast == "有新粉丝关注了你" }
    }

    @Test
    fun `nothing is polled in the background`() {
        start()
        social.setForeground(false)
        idle()
        requests.clear()
        repeat(6) { advance(10); Thread.sleep(20) }
        assertTrue("后台还在请求：${requests.map { it.path }}", requests.isEmpty())
        social.setForeground(true)
        waitFor("回到前台补一次") { sent("GET", "/social/conversations").isNotEmpty() }
    }

    @Test
    fun `answers for the previous account are dropped`() {
        val gate = CountDownLatch(1)
        replies["GET /social/conversations"] = {
            gate.await(3, TimeUnit.SECONDS)
            MockResponse().setBody("""{"code":0,"conversations":[${conversation(5)}]}""")
        }
        social.start("me")
        waitFor("请求发出去") { sent("GET", "/social/conversations").isNotEmpty() }
        on("GET /social/conversations") { """{"code":0,"conversations":[]}""" }
        social.start("other")
        gate.countDown()
        waitFor("新账号的列表") { !state.loadingConversations }
        Thread.sleep(50)
        idle()
        assertEquals(0, state.unread)
    }

    // ==================== 主页弹窗 ====================

    private fun people(vararg ids: String, more: Boolean) =
        """{"code":0,"users":[${ids.joinToString(",") { """{"id":"$it","nickname":"人$it"}""" }}],"more":$more}"""

    @Test
    fun `profile, followers and playlist open on top of each other`() {
        on("GET /social/users/1") {
            """{"code":0,"profile":{"id":"1","nickname":"小鱼干","followers":3,"blocked":true,"blockedByMe":false,
                "playlists":[{"id":"p1","name":"雨天","count":2}]}}"""
        }
        on("GET /social/users/1/followers") { request ->
            if (request.requestUrl!!.queryParameter("offset") == "0") people("2", "3", more = true)
            else people("3", "4", more = false)
        }
        on("GET /social/playlists/p1") {
            """{"code":0,"playlist":{"id":"p1","name":"雨天","songs":[{"id":1,"nm":"晴天","ar":"周杰伦"},{"id":2,"nm":"夜曲","ar":"周杰伦"}]}}"""
        }
        social.openProfile("1")
        waitFor("主页") { (state.panels.single() as SocialPanel.Profile).profile != null }
        val profile = (state.panels.single() as SocialPanel.Profile).profile!!
        assertFalse("是对方拉黑的我", profile.blockedByYou)

        social.openPeople(profile, followers = true)
        waitFor("第一页") { (state.panels.last() as SocialPanel.People).users.size == 2 }
        val key = state.panels.last().key
        social.loadPeople(key)
        social.loadPeople(key)
        waitFor("第二页") { !(state.panels.last() as SocialPanel.People).more }
        assertEquals("翻页时重复的人只列一次", listOf("2", "3", "4"), (state.panels.last() as SocialPanel.People).users.map { it.id })
        assertEquals(2, sent("GET", "/social/users/1/followers").size)

        social.back()
        waitFor("返回后重新读主页") { sent("GET", "/social/users/1").size == 2 }
        social.openPlaylist("p1")
        waitFor("歌单") { (state.panels.last() as SocialPanel.Playlist).playlist?.songs?.size == 2 }
        val playlist = (state.panels.last() as SocialPanel.Playlist).playlist!!
        social.playPlaylist(playlist, 1)
        assertEquals(listOf(Triple(listOf("晴天", "夜曲"), 1, 0L)), played)
        social.keepPlaylist(playlist)
        assertEquals(listOf("雨天" to 2), local.playlists.map { it.name to it.songs.size })
        social.closePanels()
        assertTrue(state.panels.isEmpty())
    }

    @Test
    fun `a panel that fails can be retried`() {
        fail("GET /social/playlists/p1", 404, "歌单不存在或没有公开")
        social.openPlaylist("p1")
        waitFor("失败原因") { state.panels.last().error == "歌单不存在或没有公开" }
        on("GET /social/playlists/p1") { """{"code":0,"playlist":{"id":"p1","name":"雨天"}}""" }
        social.retryPanel()
        assertNull(state.panels.last().error)
        waitFor("重试后有了") { (state.panels.last() as SocialPanel.Playlist).playlist != null }
    }

    @Test
    fun `following someone changes every place they appear`() {
        on("GET /social/users/search") { people("2", more = false) }
        on("POST /social/users/2/follow") { """{"code":0,"following":true,"followers":1}""" }
        start()
        social.search("人2")
        waitFor("搜索结果") { state.searchResults.size == 1 }
        val person = state.searchResults.single()
        assertFalse(state.isFollowing(person))
        social.toggleFollow(person)
        waitFor("已关注") { state.toast == "已关注" }
        assertTrue(state.isFollowing(person))
        assertTrue(state.isFollowing(SocialProfile(id = "2")))
    }

    @Test
    fun `search explains why there is nothing`() {
        start()
        social.search("a")
        assertEquals("至少输入 2 个字符", state.searchNote)
        on("GET /social/users/search") { people(more = false) }
        social.search("没有这个人")
        waitFor("没有结果") { !state.searching }
        assertEquals("没有找到用户", state.searchNote)
    }

    // ==================== 隐私设置 ====================

    @Test
    fun `only the changed privacy setting is sent`() {
        start()
        assertNull("读到之前不能拿默认值充数", state.preferences)
        on("GET /social/preferences") {
            """{"code":0,"preferences":{"dmPolicy":"following","listening":"none","history":"followers","favorites":"everyone","comments":"none","playlists":"mutual","activity":"none"}}"""
        }
        social.openPrivacy()
        waitFor("隐私设置") { state.preferences != null }
        assertEquals(
            listOf("none", "followers", "everyone", "none", "mutual"),
            top.nekoh2o.player.data.social.SocialScope.all.map { state.preferences!!.of(it) }
        )
        on("PUT /social/preferences") { """{"code":0,"preferences":{"dmPolicy":"following","history":"none"}}""" }
        social.setPreference("history", "none")
        waitFor("已保存") { state.toast == "隐私设置已保存" && !state.savingPreferences }
        assertEquals("""{"history":"none"}""", sent("PUT", "/social/preferences").single().body.readUtf8())
    }

    /** 旧服务器只有「听歌」「动态」两项。 */
    @Test
    fun `an old server's two settings cover the five`() {
        on("GET /social/preferences") { """{"code":0,"preferences":{"dmPolicy":"everyone","listening":"none","activity":"everyone"}}""" }
        social.openPrivacy()
        waitFor("隐私设置") { state.preferences != null }
        assertEquals(
            listOf("none", "none", "everyone", "everyone", "mutual"),
            top.nekoh2o.player.data.social.SocialScope.all.map { state.preferences!!.of(it) }
        )
    }

    // ==================== 头像框 ====================

    @Test
    fun `a frame that was just given is announced once`() {
        on("GET /social/preferences") {
            val first = sent("GET", "/social/preferences").size == 1
            """{"code":0,"preferences":{"frame":"newyear2027","frames":["newyear2027"]}${if (first) ""","frameNew":"newyear2027"""" else ""}}"""
        }
        start()
        waitFor("收到头像框") { state.frameGift == "newyear2027" }
        assertEquals("newyear2027", state.preferences?.frame)
        social.clearFrameGift()
        social.openPrivacy()
        waitFor("又读一次") { sent("GET", "/social/preferences").size == 2 }
        Thread.sleep(50)
        idle()
        assertNull(state.frameGift)
    }

    @Test
    fun `taking the frame off sends only the frame`() {
        on("GET /social/preferences") { """{"code":0,"preferences":{"frame":"newyear2027","frames":["newyear2027"]}}""" }
        on("PUT /social/preferences") { """{"code":0,"preferences":{"frame":"","frames":["newyear2027"]}}""" }
        start()
        waitFor("自己的设置") { state.preferences != null }
        social.wearFrame("newyear2027")
        assertTrue("已经戴着就不用再发", sent("PUT", "/social/preferences").isEmpty())
        social.wearFrame("")
        waitFor("摘下来") { state.preferences?.frame == "" && !state.savingPreferences }
        assertEquals("""{"frame":""}""", sent("PUT", "/social/preferences").single().body.readUtf8())
        assertNull("换头像框不是改隐私设置", state.toast)
    }

    /** 老服务器没有头像框；以后的新框这个版本也不认识。 */
    @Test
    fun `frames this version does not know are not announced`() {
        on("GET /social/preferences") { """{"code":0,"preferences":{"dmPolicy":"everyone"}}""" }
        start()
        waitFor("自己的设置") { state.preferences != null }
        assertEquals("" to emptyList<String>(), state.preferences!!.let { it.frame to it.frames })
        on("GET /social/preferences") { """{"code":0,"preferences":{"frame":"later","frames":["later"]},"frameNew":"later"}""" }
        social.openPrivacy()
        waitFor("又读一次") { state.preferences?.frame == "later" }
        assertNull(state.frameGift)
    }

    // ==================== 动态 / 一起听 ====================

    @Test
    fun `the feed asks for playlists and keeps old items when a refresh fails`() {
        on("GET /social/listening") { """{"code":0,"listening":[]}""" }
        on("GET /social/feed") {
            """{"code":0,"items":[{"type":"playlist","id":"p1","user":{"id":"1"},"playlist":{"id":"p1","name":"雨天","count":3},"createdAt":1}]}"""
        }
        start()
        social.loadFeed()
        waitFor("动态") { state.feed.size == 1 }
        assertEquals("雨天", state.feed.single().playlist?.name)
        assertEquals("1", sent("GET", "/social/feed").single().requestUrl!!.queryParameter("playlists"))
        fail("GET /social/feed", 500, "服务器忙")
        social.loadFeed()
        waitFor("失败原因") { state.toast == "服务器忙" }
        assertEquals(1, state.feed.size)
    }

    @Test
    fun `listening together starts over when the song is about to end`() {
        val now = System.currentTimeMillis()
        val song = SocialSong(id = 1, nm = "晴天", ar = "周杰伦")
        social.listenTogether(SocialListening(song = song, positionMs = 60_000, durationMs = 200_000, updatedAt = now))
        social.listenTogether(SocialListening(song = song, positionMs = 199_000, durationMs = 200_000, updatedAt = now))
        assertTrue(played[0].third in 60_000L..61_000L)
        assertEquals(0L, played[1].third)
    }

    // ==================== 公开歌单 ====================

    private fun published(id: String, name: String = "雨天", description: String = "") =
        """{"id":"p$id","localId":"$id","name":"$name","description":"$description","count":1,"owned":true}"""

    @Test
    fun `publishing a playlist, editing it, and deleting it`() {
        val list = local.createPlaylist("雨天", listOf(Song(1, "晴天", "周杰伦")))
        val route = "/social/playlists/mine/${list.id}"
        on("GET /social/preferences") { """{"code":0,"preferences":{"playlists":"followers"}}""" }
        on("PUT $route") { request ->
            """{"code":0,"playlist":${published(list.id, description = body(request)["description"]!!.jsonPrimitive.content)}}"""
        }
        on("DELETE $route") { """{"code":0}""" }
        social.openPublish(list.id)
        assertEquals("登录后才能公开歌单。", state.toast)
        start()
        social.openPublish(list.id)
        waitFor("问清现状") { state.publishing?.ready == true }
        assertEquals("followers", state.preferences?.of("playlists"))
        social.publish(" 下雨天听 ")
        waitFor("已公开") { state.toast == "歌单已公开" }
        assertNull(state.publishing)
        assertEquals("下雨天听", state.published?.get(list.id)?.description)
        val first = body(sent("PUT", route).single())
        assertEquals("netease", first["songs"]!!.jsonArray.single().jsonObject["source"]!!.jsonPrimitive.content)

        // 连着改两次，过几秒只传一次，简介不丢
        local.addToPlaylist(list.id, Song(2, "夜曲", "周杰伦"))
        idle()
        local.addToPlaylist(list.id, Song(3, "稻香", "周杰伦"))
        advance(4)
        waitFor("自动更新") { sent("PUT", route).size == 2 }
        val second = body(sent("PUT", route).last())
        assertEquals(3, second["songs"]!!.jsonArray.size)
        assertEquals("下雨天听", second["description"]!!.jsonPrimitive.content)
        // 没变就不传
        waitFor("记下已经传过") { true }
        Thread.sleep(50)
        idle()
        local.savePlaylists()
        advance(4)
        Thread.sleep(50)
        idle()
        assertEquals(2, sent("PUT", route).size)

        local.deletePlaylist(list.id)
        waitFor("删掉就取消公开") { sent("DELETE", route).size == 1 }
        waitFor("列表里也没了") { state.published?.isEmpty() == true }
    }

    @Test
    fun `changes made offline are sent at the next start`() {
        val list = local.createPlaylist("雨天", listOf(Song(1, "晴天", "周杰伦")))
        val route = "/social/playlists/mine/${list.id}"
        on("GET /social/playlists/mine") { """{"code":0,"playlists":[${published(list.id)}]}""" }
        on("PUT $route") { """{"code":0,"playlist":${published(list.id)}}""" }
        // 别的设备公开的，本机没改过就不动它
        start()
        advance(4)
        Thread.sleep(50)
        idle()
        assertTrue(sent("PUT", route).isEmpty())
        // 断网时改了
        local.addToPlaylist(list.id, Song(2, "夜曲", "周杰伦"))
        // 正在传的时候退出再登录：旧的那次收尾不能碰新的
        val gate = CountDownLatch(1)
        replies["PUT $route"] = {
            gate.await(3, TimeUnit.SECONDS)
            MockResponse().setResponseCode(500).setBody("""{"code":500,"msg":"服务器忙"}""")
        }
        advance(4)
        waitFor("试过一次") { sent("PUT", route).size == 1 }
        social.stop()
        on("PUT $route") { """{"code":0,"playlist":${published(list.id)}}""" }
        social.start("me")
        gate.countDown()
        start()
        advance(4)
        waitFor("补上") { sent("PUT", route).size == 2 }
        assertEquals(2, body(sent("PUT", route).last())["songs"]!!.jsonArray.size)
    }

    @Test
    fun `a published playlist that is gone here can still be withdrawn`() {
        on("GET /social/playlists/mine") { """{"code":0,"playlists":[${published("old")}]}""" }
        on("GET /social/playlists/pold") { """{"code":0,"playlist":${published("old")}}""" }
        on("DELETE /social/playlists/mine/old") { """{"code":0}""" }
        start()
        social.openPlaylist("pold")
        waitFor("歌单") { (state.panels.last() as SocialPanel.Playlist).playlist != null }
        social.unpublish((state.panels.last() as SocialPanel.Playlist).playlist!!)
        waitFor("已取消公开") { state.toast == "已取消公开" }
        assertTrue(state.panels.isEmpty())
        assertTrue(state.published!!.isEmpty())
    }

    @Test
    fun `the back key leaves one panel at a time`() {
        start()
        social.openMyProfile()
        social.openPeople(SocialProfile(id = "me", nickname = "我"), followers = true)
        social.openPrivacy()
        val activity = Robolectric.buildActivity(BareActivity::class.java).setup()
        activity.get().setContent { SocialPanelHost(social) }
        frames()
        val sheet = ShadowDialog.getLatestDialog() as ComponentDialog
        for (left in listOf(2, 1)) {
            sheet.onBackPressedDispatcher.onBackPressed()
            frames()
            assertEquals(left, state.panels.size)
            assertTrue(sheet.isShowing)
        }
        sheet.onBackPressedDispatcher.onBackPressed()
        waitFor("最后一层，整个收起来") { frames(); state.panels.isEmpty() }
        activity.close()
    }

    private fun frames() = repeat(10) { shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(16)) }

    /** 单测里没有打包资源，组件自带的文案读不到，给个空的就行。 */
    class BareActivity : ComponentActivity() {
        private val bare by lazy {
            super.getResources().let { real ->
                object : Resources(real.assets, real.displayMetrics, real.configuration) {
                    override fun getText(id: Int): CharSequence = runCatching { real.getText(id) }.getOrDefault("")
                }
            }
        }
        override fun getResources(): Resources = bare
    }
}
