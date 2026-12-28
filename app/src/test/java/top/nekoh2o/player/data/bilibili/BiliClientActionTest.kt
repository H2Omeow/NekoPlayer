package top.nekoh2o.player.data.bilibili

import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.repo.VideoRepository

/**
 * 登录后的互动接口（点赞/投币/收藏/关注/发弹幕）。
 *
 * 这些接口曾经在服务端成功后仍然报失败：响应被解析成 `BiliResp<Any>`，而 `Any` 没有序列化器。
 * 这里用本地假服务端固定住请求格式、成功判定和错误信息。
 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class BiliClientActionTest {

    private val server = MockWebServer()
    private val posts = mutableListOf<RecordedRequest>()
    private val replies = mutableMapOf<String, String>()
    private lateinit var client: BiliClient

    @Before
    fun setUp() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                if (request.method == "POST") posts += request
                val path = request.requestUrl!!.encodedPath
                return MockResponse().setBody(replies[path] ?: """{"code":0,"message":"0","ttl":1}""")
            }
        }
        server.start()
        // BiliClient 写死了 api.bilibili.com，这里把所有请求改道到假服务端
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            val original = chain.request()
            val url = original.url.newBuilder()
                .scheme("http").host(server.hostName).port(server.port).build()
            chain.proceed(original.newBuilder().url(url).build())
        }.build()
        client = BiliClient(http)
        BiliSession.init(RuntimeEnvironment.getApplication())
        BiliSession.logout()
        replies["/x/frontend/finger/spi"] =
            """{"code":0,"data":{"b_3":"DEVICE-3","b_4":"DEVICE-4"},"message":"ok"}"""
    }

    @After
    fun tearDown() {
        BiliSession.logout()
        server.shutdown()
    }

    private fun login(cookie: String = "SESSDATA=sess%2Cdata; bili_jct=csrf-token; DedeUserID=42") {
        assertTrue(BiliSession.importCookie(cookie))
    }

    private fun form(request: RecordedRequest): Map<String, String> =
        request.body.clone().readUtf8().split('&').filter { it.contains('=') }.associate {
            java.net.URLDecoder.decode(it.substringBefore('='), "UTF-8") to
                java.net.URLDecoder.decode(it.substringAfter('='), "UTF-8")
        }

    private fun lastPost(path: String): RecordedRequest =
        posts.last { it.requestUrl!!.encodedPath == path }

    @Test
    fun `like succeeds when the server answers without a data field`() = runBlocking {
        login()
        assertTrue(client.like(aid = 170001))
        val request = lastPost("/x/web-interface/archive/like")
        val body = form(request)
        assertEquals("170001", body["aid"])
        assertEquals("1", body["like"])
        assertEquals("csrf-token", body["csrf"])
        assertTrue(request.getHeader("Cookie")!!.contains("SESSDATA=sess%2Cdata"))
    }

    @Test
    fun `coin succeeds when the server answers with a data object`() = runBlocking {
        login()
        replies["/x/web-interface/coin/add"] = """{"code":0,"message":"0","ttl":1,"data":{"like":true}}"""
        assertTrue(client.coin(aid = 170001))
        assertEquals("1", form(lastPost("/x/web-interface/coin/add"))["multiply"])
    }

    @Test
    fun `triple reports what actually went through`() = runBlocking {
        login()
        replies["/x/web-interface/archive/like/triple"] =
            """{"code":0,"message":"0","ttl":1,"data":{"like":true,"coin":true,"fav":true,"multiply":2}}"""
        assertEquals(TripleResult(liked = true, coins = 2, favorited = true), client.triple(aid = 170001))
        assertEquals("170001", form(lastPost("/x/web-interface/archive/like/triple"))["aid"])
        replies["/x/web-interface/archive/like/triple"] =
            """{"code":0,"message":"0","ttl":1,"data":{"like":true,"coin":false,"fav":true,"multiply":0}}"""
        assertEquals(TripleResult(liked = true, coins = 0, favorited = true), client.triple(aid = 170001))
    }

    @Test
    fun `unlike sends like=2 and repeating either direction is not an error`() = runBlocking {
        login()
        replies["/x/web-interface/archive/like"] = """{"code":65004,"message":"取消赞失败 未点赞过","ttl":1}"""
        assertTrue(client.like(aid = 170001, liked = false))
        assertEquals("2", form(lastPost("/x/web-interface/archive/like"))["like"])
        replies["/x/web-interface/archive/like"] = """{"code":65006,"message":"已赞过","ttl":1}"""
        assertTrue(client.like(aid = 170001, liked = true))
    }

    @Test
    fun `server refusals keep their code and message`() = runBlocking {
        login()
        replies["/x/web-interface/coin/add"] = """{"code":34005,"message":"超过投币上限啦~","ttl":1}"""
        try {
            client.coin(aid = 170001)
            fail("coin must throw when the server refuses")
        } catch (e: BiliHttpException) {
            assertEquals(34005, e.code)
            assertEquals("超过投币上限啦~", e.message)
        }
    }

    @Test
    fun `favorite uses the default folder id instead of a placeholder`() = runBlocking {
        login()
        replies["/x/v3/fav/folder/created/list-all"] = """{"code":0,"message":"0","data":{"count":2,"list":[
            {"id":9002,"attr":22,"title":"音乐","fav_state":0},
            {"id":9001,"attr":0,"title":"默认收藏夹","fav_state":0}]}}"""
        assertTrue(client.favorite(aid = 170001, add = true))
        val body = form(lastPost("/x/v3/fav/resource/deal"))
        assertEquals("170001", body["rid"])
        assertEquals("2", body["type"])
        assertEquals("9001", body["add_media_ids"])
        assertFalse(body.containsKey("del_media_ids"))
    }

    @Test
    fun `unfavorite removes the video from every folder that holds it`() = runBlocking {
        login()
        replies["/x/v3/fav/folder/created/list-all"] = """{"code":0,"message":"0","data":{"count":3,"list":[
            {"id":9001,"attr":0,"title":"默认收藏夹","fav_state":1},
            {"id":9002,"attr":22,"title":"音乐","fav_state":0},
            {"id":9003,"attr":22,"title":"现场","fav_state":1}]}}"""
        assertTrue(client.favorite(aid = 170001, add = false))
        val body = form(lastPost("/x/v3/fav/resource/deal"))
        assertEquals("9001,9003", body["del_media_ids"])
        assertFalse(body.containsKey("add_media_ids"))
    }

    @Test
    fun `follow and danmaku report success`() = runBlocking {
        login()
        assertTrue(client.follow(mid = 7, follow = true))
        assertEquals("1", form(lastPost("/x/relation/modify"))["act"])
        replies["/x/v2/dm/post"] = """{"code":0,"message":"0","ttl":1,"data":{"dmid":1,"dmid_str":"1","visible":true}}"""
        assertEquals(1L, client.sendDanmaku(cid = 11, aid = 170001, content = "好听", progressMs = 1500, style = DanmakuStyle()))
        val body = form(lastPost("/x/v2/dm/post"))
        assertEquals("11", body["oid"])
        assertEquals("好听", body["msg"])
        assertEquals("1500", body["progress"])
    }

    @Test
    fun `relation reports what the account already did`() = runBlocking {
        login()
        replies["/x/web-interface/archive/relation"] =
            """{"code":0,"message":"0","data":{"attention":true,"favorite":true,"season_fav":false,"like":true,"dislike":false,"coin":2}}"""
        assertEquals(VideoRelation(liked = true, coins = 2, favorited = true), client.relation(170001))
        BiliSession.logout()
        assertEquals(VideoRelation(), client.relation(170001))
    }

    @Test
    fun `write requests carry a device id that read requests do not get`() = runBlocking {
        login()
        client.like(aid = 170001)
        assertTrue(lastPost("/x/web-interface/archive/like").getHeader("Cookie")!!.contains("buvid3=DEVICE-3"))
        assertFalse(BiliSession.cookieHeader().contains("buvid3"))
    }

    @Test
    fun `a browser cookie that already has buvid3 is sent unchanged`() = runBlocking {
        login("SESSDATA=s; bili_jct=csrf-token; DedeUserID=42; buvid3=BROWSER-ID")
        client.like(aid = 170001)
        val cookie = lastPost("/x/web-interface/archive/like").getHeader("Cookie")!!
        assertTrue(cookie.contains("buvid3=BROWSER-ID"))
        assertFalse(cookie.contains("DEVICE-3"))
    }

    @Test
    fun `a login without bili_jct is reported as such, not as logged out`() = runBlocking {
        login("SESSDATA=only-session")
        try {
            client.like(aid = 170001)
            fail("like must throw without csrf")
        } catch (e: BiliHttpException) {
            assertEquals(BiliClient.CODE_NO_CSRF, e.code)
        }
        assertTrue(posts.isEmpty())
    }

    @Test
    fun `importing a cookie the server rejects does not leave a phantom login`() = runBlocking {
        replies["/x/web-interface/nav"] =
            """{"code":-101,"message":"账号未登录","data":{"isLogin":false,"wbi_img":{"img_url":"","sub_url":""}}}"""
        assertFalse(VideoRepository(client).importCookie("SESSDATA=expired; bili_jct=x"))
        assertFalse(BiliSession.isLogin())
        assertEquals("", BiliSession.cookieHeader())
    }

    @Test
    fun `a session the server no longer accepts is signed out on refresh`() = runBlocking {
        login()
        replies["/x/web-interface/nav"] =
            """{"code":-101,"message":"账号未登录","data":{"isLogin":false,"wbi_img":{"img_url":"","sub_url":""}}}"""
        VideoRepository(client).refreshAccount()
        assertFalse(BiliSession.isLogin())
    }

    @Test
    fun `a valid session survives refresh and fills in the profile`() = runBlocking {
        login()
        replies["/x/web-interface/nav"] =
            """{"code":0,"message":"0","data":{"isLogin":true,"mid":42,"uname":"neko","face":"//i0.hdslb.com/a.jpg","wbi_img":{"img_url":"","sub_url":""}}}"""
        VideoRepository(client).refreshAccount()
        assertTrue(BiliSession.isLogin())
        assertEquals("neko", BiliSession.account.value.name)
    }

    @Test
    fun upCardReadsFollowersAndVideoCount() = runBlocking {
        replies["/x/web-interface/card"] =
            """{"code":0,"data":{"card":{"mid":"1","fans":268000},"following":false,"archive_count":143,"follower":268000}}"""
        assertEquals(UpCard(followers = 268_000, videos = 143), client.upCard(1))
    }

    @Test
    fun upCardReportsServerError() = runBlocking {
        replies["/x/web-interface/card"] = """{"code":-404,"message":"啥都木有"}"""
        try {
            client.upCard(1)
            fail("应该抛出异常")
        } catch (e: BiliHttpException) {
            assertEquals(-404, e.code)
        }
    }
}
