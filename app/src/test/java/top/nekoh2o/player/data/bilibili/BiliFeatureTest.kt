package top.nekoh2o.player.data.bilibili

import java.io.IOException
import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.AudioQuality

/** v1.7 用到的 B 站接口：请求参数和回包解析。 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class BiliFeatureTest {
    private val fake = FakeBiliServer()
    private val client get() = fake.client
    private val bvid = "BV1aa411c7mD"

    @Before
    fun setUp() {
        BiliSession.init(RuntimeEnvironment.getApplication())
        BiliSession.logout()
        BiliAudio.clearRecent()
    }

    @After
    fun tearDown() {
        BiliSession.logout()
        fake.close()
    }

    private fun login() = assertTrue(BiliSession.importCookie("SESSDATA=sess; bili_jct=csrf-token; DedeUserID=42"))

    private fun reply(id: Long, mid: Long = 7, extra: String = "") =
        """{"rpid":$id,"mid":$mid,"ctime":1700000000,"like":3,"action":0,"rcount":0,
            "member":{"mid":"$mid","uname":"u$mid","avatar":"http://i0.hdslb.com/a.jpg","level_info":{"current_level":5}},
            "content":{"message":"第$id 条"}$extra}"""

    // ==================== 评论 ====================

    @Test
    fun `comments mark the uploader and pinned replies without repeating them`() = runBlocking {
        fake.json("/x/v2/reply/main", """{"code":0,"data":{"cursor":{"next":2,"is_end":false,"all_count":99},
            "upper":{"mid":7},"top_replies":[${reply(1)}],
            "replies":[${reply(1)},${reply(2, 8, ""","up_action":{"like":true,"reply":true}""")}]}}""")
        val page = client.comments(aid = 10, sort = CommentSort.HOT)
        assertEquals(listOf(1L, 2L), page.items.map { it.rpid })
        assertTrue(page.items[0].pinned && page.items[0].isUp)
        assertFalse(page.items[1].pinned || page.items[1].isUp)
        assertTrue(page.items[1].upLiked && page.items[1].upReplied)
        assertEquals(5, page.items[0].level)
        assertEquals(99, page.total)
        assertTrue(page.hasMore)
        assertTrue("头像要用 https", page.items[0].face.startsWith("https://"))
        assertEquals("3", fake.query("/x/v2/reply/main", "mode"))
    }

    @Test
    fun `liking and replying send what bilibili expects`() = runBlocking {
        login()
        fake.json("/x/v2/reply/action", """{"code":0,"message":"0"}""")
        assertTrue(client.likeComment(aid = 10, rpid = 20, liked = true))
        assertEquals("1", fake.form("/x/v2/reply/action")["action"])
        assertTrue(client.likeComment(aid = 10, rpid = 20, liked = false))
        assertEquals("0", fake.form("/x/v2/reply/action")["action"])

        fake.json("/x/v2/reply/add", """{"code":0,"data":{"reply":${reply(30)}}}""")
        assertEquals(30L, client.postComment(10, "你好", root = 20, parent = 25)?.rpid)
        val form = fake.form("/x/v2/reply/add")
        assertEquals("你好", form["message"])
        assertEquals("20", form["root"])
        assertEquals("25", form["parent"])
        assertEquals("csrf-token", form["csrf"])
    }

    @Test
    fun `a rejected comment keeps the reason from the server`() = runBlocking {
        login()
        fake.json("/x/v2/reply/add", """{"code":12025,"message":"评论字数过多"}""")
        try {
            client.postComment(10, "x")
            fail("应当失败")
        } catch (e: BiliHttpException) {
            assertEquals("评论字数过多", e.message)
        }
    }

    // ==================== 搜索推荐 ====================

    @Test
    fun `suggestions keep the highlighted part and tolerate an empty array`() = runBlocking {
        fake.json("/main/suggest", """{"code":0,"result":{"tag":[
            {"value":"周杰伦","name":"<em class=\"suggest_high_light\">周</em>杰伦"}]}}""")
        assertEquals(listOf("周" to true, "杰伦" to false), client.suggest("周").single().parts)
        fake.json("/main/suggest", """{"code":0,"result":[]}""")
        assertTrue(client.suggest("无结果").isEmpty())
    }

    // ==================== 主页、历史、收藏 ====================

    @Test
    fun `space videos survive hidden play counts`() = runBlocking {
        fake.json("/x/space/wbi/arc/search", """{"code":0,"data":{"list":{"vlist":[
            {"bvid":"$bvid","aid":1,"title":"标题","pic":"//i0.hdslb.com/p.jpg","author":"UP","length":"12:34","play":"--","video_review":5,"created":1700000000}
            ]},"page":{"count":31}}}""")
        val page = client.upVideos(mid = 7, order = SpaceOrder.PLAY, keyword = "现场")
        val item = page.items.single()
        assertEquals(754, item.durationSec)
        assertEquals(0L, item.views)
        assertEquals(7L, item.upMid)
        assertTrue(page.hasMore)
        assertEquals("click", fake.query("/x/space/wbi/arc/search", "order"))
        assertEquals("现场", fake.query("/x/space/wbi/arc/search", "keyword"))
        assertNotNull(fake.query("/x/space/wbi/arc/search", "w_rid"))
    }

    @Test
    fun `dynamics cover pictures videos forwards and unknown kinds`() = runBlocking {
        fun item(id: Int, type: String, dynamic: String, extra: String = "") =
            """{"id_str":"$id","type":"$type","modules":{"module_author":{"name":"UP","mid":7,"pub_time":"昨天"},
                "module_dynamic":$dynamic,"module_stat":{"like":{"count":9}}}$extra}"""
        val video = item(2, "DYNAMIC_TYPE_AV", """{"major":{"archive":{"bvid":"$bvid","title":"视频","cover":"http://i0.hdslb.com/c.jpg","duration_text":"01:00","stat":{"play":"1万","danmaku":"2"}}}}""")
        fake.json("/x/polymer/web-dynamic/v1/feed/space", """{"code":0,"data":{"has_more":true,"offset":"next","items":[
            ${item(1, "DYNAMIC_TYPE_DRAW", """{"major":{"opus":{"summary":{"text":"图文"},"pics":[{"url":"http://i0.hdslb.com/x.jpg","width":100,"height":50}]}}}""")},
            $video,
            ${item(3, "DYNAMIC_TYPE_FORWARD", """{"desc":{"text":"转发了"}}""", ""","orig":$video""")},
            ${item(4, "DYNAMIC_TYPE_FORWARD", """{"desc":{"text":"原文没了"}}""", ""","orig":null""")},
            ${item(5, "DYNAMIC_TYPE_LIVE_RCMD", """{"major":{"live_rcmd":{"content":"{}"}}}""")}
            ]}}""")
        val page = client.upDynamics(7)
        val (picture, plain, forward, deleted, live) = page.items
        assertEquals("图文", picture.text)
        assertEquals(100f, picture.pictures.single().width)
        assertEquals(bvid, plain.video?.bvid)
        assertEquals(9L, plain.likes)
        assertEquals("视频", forward.origin?.video?.title)
        assertTrue(deleted.originDeleted && deleted.origin == null)
        assertTrue(live.unsupported && !picture.unsupported && !plain.unsupported)
        assertTrue(page.hasMore)
        assertEquals("next", page.offset)
    }

    @Test
    fun `history carries the part and progress and favorites flag removed videos`() = runBlocking {
        fake.json("/x/web-interface/history/cursor", """{"code":0,"data":{"cursor":{"max":5,"view_at":6,"business":"archive"},"list":[
            {"title":"看一半","cover":"","history":{"bvid":"$bvid","oid":1,"cid":22},"author_name":"UP","author_mid":7,"view_at":1700000000,"progress":50,"duration":100},
            {"title":"看完","cover":"","history":{"bvid":"BV1bb411c7mD","oid":2,"cid":23},"view_at":1700000000,"progress":-1,"duration":100}]}}""")
        val history = client.watchHistory()
        assertEquals(22L, history.items[0].cid)
        assertEquals(0.5f, history.items[0].progress)
        assertEquals(1f, history.items[1].progress)
        assertEquals(HistoryCursor(5, 6, "archive"), history.cursor)

        fake.json("/x/v3/fav/resource/list", """{"code":0,"data":{"has_more":false,"medias":[
            {"id":1,"type":2,"title":"好","bvid":"$bvid","attr":0,"duration":9,"upper":{"mid":7,"name":"UP"}},
            {"id":2,"type":2,"title":"已失效视频","bvid":"BV1bb411c7mD","attr":9},
            {"id":3,"type":12,"title":"音频","bvid":""}]}}""")
        assertEquals(listOf(false, true), client.favoriteVideos(1, 1).items.map { it.invalid })
        fake.json("/x/v3/fav/resource/list", """{"code":0,"data":{"medias":null}}""")
        assertTrue("空收藏夹的 medias 是 null", client.favoriteVideos(1, 1).items.isEmpty())
    }

    // ==================== 进度和互动视频 ====================

    @Test
    fun `player info treats a finished video as no progress`() = runBlocking {
        fake.json("/x/player/wbi/v2", """{"code":0,"data":{"last_play_time":-1,"last_play_cid":22,"interaction":{"graph_version":77}}}""")
        assertEquals(PlayerInfo(22, 0, 77), client.playerInfo(bvid, 1, 22))
    }

    @Test
    fun `a story node exposes placed choices and variables`() = runBlocking {
        fake.json("/x/stein/edgeinfo_v2", """{"code":0,"data":{"title":"开头","edge_id":1,"hidden_vars":[
            {"id_v2":"a1","name":"好感度","value":2,"type":1,"is_show":1},{"id_v2":"r","name":"随机值","value":0,"type":2,"is_show":0}],
            "edges":{"dimension":{"width":1280,"height":720},"questions":[{"type":2,"start_time_r":3000,"duration":5000,"pause_video":1,"title":"",
            "choices":[{"id":2,"cid":200,"option":"向左","native_action":"${'$'}a1=${'$'}a1+1","condition":"","is_default":1,"x":100,"y":50},
            {"id":3,"cid":300,"option":"向右"}]}]}}}""")
        val node = client.steinNode(bvid, 77)
        assertNull("开头不传 edge_id", fake.query("/x/stein/edgeinfo_v2", "edge_id"))
        assertFalse(node.isLeaf)
        val question = node.question!!
        assertTrue(question.pause && !question.silent)
        assertEquals(3000L, question.startBeforeEndMs)
        assertEquals(100f, question.choices[0].x)
        assertTrue(question.choices[0].isDefault)
        assertEquals(listOf(false, true), node.variables.map { it.random })
        fake.json("/x/stein/edgeinfo_v2", """{"code":0,"data":{"title":"结局","edge_id":9,"is_leaf":1,"edges":{}}}""")
        assertTrue(client.steinNode(bvid, 77, 9).isLeaf)
        assertEquals("9", fake.query("/x/stein/edgeinfo_v2", "edge_id"))
    }

    // ==================== 当音乐播放 ====================

    private fun song(id: String = bvid) = Song(
        id = 1, nm = "【4K】《晴天》现场版", ar = "UP", source = BiliMusic.SOURCE, hash = id, providerSource = "bilibili", providerMediaId = id
    )

    private fun serveVideo() {
        fake.json("/x/web-interface/wbi/view", """{"code":0,"data":{"bvid":"$bvid","aid":1,"cid":22,"title":"T","pages":[
            {"cid":22,"page":1,"part":"一","duration":10},{"cid":23,"page":2,"part":"二","duration":10}]}}""")
        fake.json("/x/player/wbi/playurl", """{"code":0,"data":{"dash":{"audio":[
            {"id":30216,"baseUrl":"https://a.bilivideo.com/low.m4s"},
            {"id":30280,"base_url":"https://a.bilivideo.com/main.m4s","backup_url":["https://b.bilivideo.com/backup.m4s"]}],
            "flac":{"audio":{"id":30251,"baseUrl":"https://a.bilivideo.com/flac.m4s"}}}}}""")
        fake.on("/main.m4s") { MockResponse().setResponseCode(403) }
        fake.on("/backup.m4s") { MockResponse().setResponseCode(206).setBody("x") }
    }

    @Test
    fun `audio comes straight from bilibili and falls back to the backup address`() = runBlocking {
        serveVideo()
        val audio = BiliAudio(client)
        val second = song("${bvid}_p2")
        assertEquals(listOf("hires", "192k", "64k"), audio.qualities(second).map { it.id })
        assertEquals("第 2P 要用自己的 cid", "23", fake.query("/x/player/wbi/playurl", "cid"))
        val resolved = audio.resolve(second, AudioQuality("192k", "", 1))
        assertEquals("https://b.bilivideo.com/backup.m4s", resolved.url)
        assertEquals("https://www.bilibili.com/", resolved.headers["Referer"])
        assertEquals("重复取音轨时不再请求一遍", 1, fake.count("/x/player/wbi/playurl"))
        val hosts = fake.requests.map { it.getHeader("X-Real-Host")!! }.toSet()
        assertTrue("只能找 B 站：$hosts", hosts.all { it.endsWith("bilibili.com") || it.endsWith("bilivideo.com") })
    }

    @Test
    fun `seeking avoids edge nodes and moves on from an address that broke`() = runBlocking {
        serveVideo()
        fake.json("/x/player/wbi/playurl", """{"code":0,"data":{"dash":{"audio":[{"id":30280,"baseUrl":"https://x.edge.example.cn:4483/edge.m4s",
            "backupUrl":["https://a.bilivideo.com/one.m4s","https://b.bilivideo.com/two.m4s"]}]}}}""")
        for (path in listOf("/edge.m4s", "/one.m4s", "/two.m4s")) fake.on(path) { MockResponse().setResponseCode(206).setBody("x") }
        val quality = AudioQuality("192k", "", 1)
        // 播放服务每次取地址都新建一个对象
        suspend fun next() = BiliAudio(client).resolve(song(), quality).url
        assertEquals("https://a.bilivideo.com/one.m4s", next())
        next()
        assertEquals("试通过的地址不用每拖一次都再试", 1, fake.count("/one.m4s"))
        BiliAudio.reportBroken("https://a.bilivideo.com/one.m4s")
        assertEquals("https://b.bilivideo.com/two.m4s", next())
        BiliAudio.reportBroken("https://b.bilivideo.com/two.m4s")
        assertEquals("B 站自己的都坏了才用边缘节点", "https://x.edge.example.cn:4483/edge.m4s", next())
        BiliAudio.reportBroken("https://x.edge.example.cn:4483/edge.m4s")
        assertEquals("全坏过就从头再试，不能直接放弃", "https://a.bilivideo.com/one.m4s", next())
    }

    @Test
    fun `preferred quality never jumps above what the user asked for`() = runBlocking {
        serveVideo()
        val audio = BiliAudio(client)
        assertEquals("64k", audio.preferred(song(), "standard"))
        assertEquals("192k", audio.preferred(song(), "exhigh"))
        assertEquals("hires", audio.preferred(song(), "lossless"))
    }

    @Test
    fun `a removed video says so instead of falling back to another source`() = runBlocking {
        fake.json("/x/web-interface/wbi/view", """{"code":62002,"message":"稿件不可见"}""")
        try {
            BiliAudio(client).qualities(song())
            fail("应当失败")
        } catch (e: IOException) {
            assertEquals("视频已失效", e.message)
        }
    }

    @Test
    fun `songs keep the storage label older versions understand`() {
        val item = VideoItem(bvid = bvid, aid = 1, title = "合集", cover = "https://c", upName = "UP", durationSec = 1)
        val detail = VideoDetail(
            item = item, desc = "", cid = 22,
            pages = listOf(BiliPageInfo(cid = 22, page = 1, part = "一"), BiliPageInfo(cid = 23, page = 2, part = "二")),
            stat = BiliStat(), owner = BiliOwner()
        )
        val songs = BiliMusic.allPages(detail)
        assertEquals(listOf(bvid, "${bvid}_p2"), songs.map { it.hash })
        assertEquals("二 - 合集", songs[1].nm)
        assertEquals("animemusic-bilibili", songs[1].source)
        assertEquals(bvid to 2, BiliMusic.parse(songs[1]))
        assertEquals("单个视频直接用标题", "合集", BiliMusic.of(item).nm)
        assertEquals("两种入口得到同一首歌", BiliMusic.of(item).id, songs[0].id)
    }

    @Test
    fun `lyrics need a close enough title`() = runBlocking {
        val line = listOf(top.nekoh2o.player.data.model.LyricLine(0.0, "故事的小黄花"))
        fun finder(vararg names: String) = BiliLyrics(
            client, searchSongs = { names.mapIndexed { i, name -> Song(i + 1L, name, "") } },
            lyricOf = { if (it == 2L) line else emptyList() }
        )
        assertEquals("取最像的那首", line, finder("完全无关", "晴天").find(song()).lines)
        assertTrue(finder("完全无关", "大海").find(song()).lines.isEmpty())
    }

    @Test
    fun `lyrics are searched by the real song title`() {
        assertEquals("晴天", BiliAudio.songTitle("【4K】《晴天》现场版"))
        assertEquals("周杰伦 晴天", BiliAudio.songTitle("【Hi-Res】周杰伦 晴天 官方 MV"))
        assertEquals("全是修饰时用原标题", "【MV】", BiliAudio.songTitle("【MV】"))
    }
}
