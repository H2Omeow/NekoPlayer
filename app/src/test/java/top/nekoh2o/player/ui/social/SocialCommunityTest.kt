package top.nekoh2o.player.ui.social

import android.app.Application
import android.net.Uri
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.RecordedRequest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.social.SocialReaction
import top.nekoh2o.player.data.social.summary
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/** 点赞、回复、发动态、通知、发现、举报，以及私信里的图片、歌单和引用。 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28], application = Application::class)
class SocialCommunityTest : SocialServerTest() {
    private val community get() = social.community

    private fun post(id: String, at: Int, more: String = "") =
        """{"type":"post","id":"$id","user":{"id":"1","nickname":"小鱼干"},"text":"第 $at 条","createdAt":$at,"likes":2,"replies":1,"liked":false$more}"""

    private fun feed(vararg items: String) {
        on("GET /social/feed") { request ->
            val before = request.requestUrl!!.queryParameter("before")?.toInt() ?: Int.MAX_VALUE
            val rows = items.filter { Regex("\"createdAt\":(\\d+)").find(it)!!.groupValues[1].toInt() < before }.take(2)
            """{"code":0,"items":[${rows.joinToString(",")}]}"""
        }
        on("GET /social/listening") { """{"code":0,"listening":[]}""" }
    }

    private fun loadFeed() {
        start()
        social.loadFeed()
        waitFor("动态") { !state.feedLoading }
    }

    private fun field(request: RecordedRequest, name: String) = body(request)[name]!!.jsonPrimitive.content

    // ==================== 点赞 ====================

    @Test
    fun `a like shows at once and goes back when it fails`() {
        feed(post("t1", 9))
        loadFeed()
        val item = state.feed.single()
        fail("POST /social/items/t1/like", 500, "服务器忙")
        community.toggleLike(item)
        assertEquals(SocialReaction(3, 1, true), state.reaction(item))
        waitFor("失败原因") { state.toast == "服务器忙" }
        assertEquals("没成要变回去", SocialReaction(2, 1, false), state.reaction(item))
        on("POST /social/items/t1/like") { """{"code":0,"liked":true,"likes":8,"replies":4}""" }
        community.toggleLike(item)
        waitFor("服务器的数目") { state.reaction(item) == SocialReaction(8, 4, true) }
    }

    @Test
    fun `quick taps end on what the user last wanted`() {
        feed(post("t1", 9))
        loadFeed()
        val item = state.feed.single()
        val gate = CountDownLatch(1)
        on("POST /social/items/t1/like") { request ->
            gate.await(5, TimeUnit.SECONDS)
            val liked = field(request, "liked").toBoolean()
            """{"code":0,"liked":$liked,"likes":${if (liked) 3 else 2},"replies":1}"""
        }
        community.toggleLike(item)
        waitFor("第一次已经发出") { sent("POST", "/social/items/t1/like").size == 1 }
        community.toggleLike(item)
        assertEquals(SocialReaction(2, 1, false), state.reaction(item))
        gate.countDown()
        waitFor("补发取消") { sent("POST", "/social/items/t1/like").size == 2 }
        waitFor("最后的样子") { state.reaction(item) == SocialReaction(2, 1, false) }
        assertEquals(listOf("true", "false"), sent("POST", "/social/items/t1/like").map { field(it, "liked") })
    }

    // ==================== 动态列表 ====================

    @Test
    fun `the feed keeps loading older posts until there are none`() {
        feed(post("t3", 30), post("t2", 20), post("t1", 10))
        loadFeed()
        assertEquals(listOf("t3", "t2"), state.feed.map { it.id })
        val first = sent("GET", "/social/feed").first().requestUrl!!
        assertEquals("1" to "1", first.queryParameter("playlists") to first.queryParameter("posts"))
        community.loadMoreFeed()
        waitFor("第二页") { state.feed.size == 3 && !state.feedLoadingMore }
        community.loadMoreFeed()
        waitFor("到底了") { !state.feedMore }
        // 回到这一页时补新的，翻过的还在
        feed(post("t4", 40), post("t3", 30), post("t2", 20), post("t1", 10))
        social.loadFeed(keepOlder = true)
        waitFor("补上新的") { state.feed.map { it.id } == listOf("t4", "t3", "t2", "t1") }
    }

    @Test
    fun `an old server without likes or paging still works`() {
        on("GET /social/feed") {
            """{"code":0,"items":[{"type":"favorite","id":"a1","user":{"id":"1"},"song":{"id":1,"nm":"晴天"},"createdAt":5}]}"""
        }
        loadFeed()
        assertNull("没有点赞数，不显示点赞和回复", state.reaction(state.feed.single()))
        community.loadMoreFeed()
        waitFor("同一页不再重复读") { !state.feedMore }
        assertEquals(1, state.feed.size)

        community.loadDiscover()
        waitFor("发现页说明") { state.discoverError != null }
        assertEquals("服务器还没更新，这个功能暂时用不了。", state.discoverError)
        community.openNotices()
        waitFor("通知说明") { state.panels.single().error == "服务器还没更新，这个功能暂时用不了。" }
        assertEquals(0, state.badge)
        assertNull("自己跑的请求失败了不出声", state.toast)
    }

    // ==================== 发动态 ====================

    @Test
    fun `a failed post keeps everything and retries with the same number`() {
        start()
        community.openPost()
        community.writePost("今天的歌")
        community.attachSong(Song(id = 5, nm = "晴天", ar = "周杰伦", source = "netease"))
        community.setAudience("mutual")
        on("POST /social/images") { """{"code":0,"image":{"key":"k1","url":"https://x/1.jpg","width":10,"height":20}}""" }
        community.postPictures.add(listOf(Uri.parse("content://pic/1")))
        community.submitPost()
        assertEquals("图片还没传完，稍等一下。", state.post?.error)
        waitFor("图片传好") { state.postPictures.singleOrNull()?.image != null }
        assertEquals("image/jpeg", sent("POST", "/social/images").single().getHeader("Content-Type"))
        fail("POST /social/posts", 500, "服务器忙")
        community.submitPost()
        waitFor("失败原因") { state.post?.error == "服务器忙" && state.post?.sending == false }
        assertEquals("今天的歌", state.post?.text)
        assertEquals(1, state.postPictures.size)
        community.closePost()
        community.openPost()
        assertEquals("关掉再打开还在", "今天的歌", state.post?.text)
        on("POST /social/posts") { """{"code":0,"item":${post("t9", 99, ""","owned":true""")}}""" }
        community.submitPost()
        waitFor("发成了") { !state.composing && state.feed.firstOrNull()?.id == "t9" }
        val requests = sent("POST", "/social/posts")
        assertEquals("没送到的重发要用原来的编号", field(requests[0], "clientId"), field(requests[1], "clientId"))
        val body = body(requests[1])
        assertEquals("mutual", body["audience"]!!.jsonPrimitive.content)
        assertEquals("k1", body["images"]!!.jsonArray.single().jsonPrimitive.content)
        assertEquals("晴天", body["song"]!!.jsonObject["nm"]!!.jsonPrimitive.content)
        assertTrue(state.postPictures.isEmpty())
        community.openPost()
        assertEquals("记住上次选的", "mutual", state.post?.audience)
        assertEquals("", state.post?.text)
    }

    @Test
    fun `changing a failed post makes it a new one`() {
        start()
        community.openPost()
        fail("POST /social/posts", 500, "服务器忙")
        for (text in listOf("一", "二")) {
            community.writePost(text)
            community.submitPost()
            waitFor("失败") { state.post?.error != null }
        }
        val ids = sent("POST", "/social/posts").map { field(it, "clientId") }
        assertNotEquals(ids[0], ids[1])
    }

    @Test
    fun `being muted says why and until when`() {
        start()
        community.openPost()
        community.writePost("在吗")
        replies["POST /social/posts"] = {
            MockResponse().setResponseCode(403).setBody("""{"code":403,"msg":"你被禁言了","mute":{"until":4102444800000,"reason":"刷屏"}}""")
        }
        community.submitPost()
        waitFor("禁言说明") { state.post?.error != null }
        val lines = state.post!!.error!!.lines()
        assertEquals(listOf("你被禁言了", "原因：刷屏"), lines.take(2))
        assertEquals(3, lines.size)
    }

    @Test
    fun `pictures can be retried, removed and are limited to nine`() {
        start()
        community.openPost()
        fail("POST /social/images", 500, "服务器忙")
        community.postPictures.add((1..11).map { Uri.parse("content://pic/$it") })
        assertEquals(9, state.postPictures.size)
        assertNotNull(state.post?.error)
        waitFor("都没传成") { state.postPictures.all { it.error == "服务器忙" } }
        community.submitPost()
        assertTrue("有图没传成不能发", sent("POST", "/social/posts").isEmpty())
        on("POST /social/images") { """{"code":0,"image":{"key":"k","url":"u"}}""" }
        val first = state.postPictures.first().id
        state.postPictures.drop(1).forEach { community.postPictures.remove(it.id) }
        community.postPictures.retry(first)
        waitFor("重试成了") { state.postPictures.single().image?.key == "k" }
    }

    @Test
    fun `songs on this phone cannot be attached`() {
        start()
        community.openPost()
        community.attachSong(Song(id = 1, nm = "录音", ar = "我", source = "local"))
        assertNull(state.post?.song)
        assertNotNull(state.post?.error)
    }

    @Test
    fun `deleting a post removes it everywhere`() {
        feed(post("t1", 9, ""","owned":true"""))
        on("GET /social/items/t1") { """{"code":0,"item":${post("t1", 9, ""","owned":true""")}}""" }
        on("GET /social/items/t1/replies") { """{"code":0,"replies":[],"cursor":0,"more":false}""" }
        on("DELETE /social/posts/t1") { """{"code":0}""" }
        loadFeed()
        community.openItem("t1", state.feed.single())
        community.deletePost(state.feed.single())
        waitFor("都没了") { state.feed.isEmpty() && state.panels.isEmpty() }
    }

    // ==================== 详情和回复 ====================

    private fun reply(id: Int, more: String = "") =
        """{"id":"r$id","target":"t1","user":{"id":"2","nickname":"阿橘"},"text":"回复 $id","createdAt":$id$more}"""

    private fun detail(): SocialPanel.Item = state.panels.last() as SocialPanel.Item

    @Test
    fun `replies page forward and answering one keeps the count right`() {
        on("GET /social/items/t1") { """{"code":0,"item":${post("t1", 9)}}""" }
        on("GET /social/items/t1/replies") { request ->
            if (request.requestUrl!!.queryParameter("after") == "0") """{"code":0,"replies":[${reply(1)}],"cursor":7,"more":true}"""
            else """{"code":0,"replies":[${reply(2, ""","replyTo":{"id":"r1","user":{"id":"2"},"text":""}""")}],"cursor":8,"more":false}"""
        }
        start()
        community.openItem("t1")
        waitFor("第一页") { detail().item != null && detail().replies.size == 1 && !detail().loading }
        community.loadReplies(detail().key)
        waitFor("第二页") { detail().replies.size == 2 && !detail().more }
        assertEquals("7", sent("GET", "/social/items/t1/replies").last().requestUrl!!.queryParameter("after"))
        assertEquals("被回复的那条已经删了", "", detail().replies[1].replyTo?.text)

        community.replyTo(detail().key, detail().replies[0])
        fail("POST /social/items/t1/replies", 500, "服务器忙")
        val results = mutableListOf<Boolean>()
        community.sendReply(detail().key, "好听") { results += it }
        waitFor("失败") { results.size == 1 }
        assertEquals("r1", detail().replyTo?.id)
        on("POST /social/items/t1/replies") { """{"code":0,"reply":${reply(3, ""","owned":true""")}}""" }
        community.sendReply(detail().key, "好听") { results += it }
        waitFor("发成了") { results == listOf(false, true) }
        val requests = sent("POST", "/social/items/t1/replies")
        assertEquals(field(requests[0], "clientId"), field(requests[1], "clientId"))
        assertEquals("r1", field(requests[1], "replyTo"))
        assertNull(detail().replyTo)
        assertEquals(listOf("r1", "r2", "r3"), detail().replies.map { it.id })
        assertEquals(2, state.reaction(detail().item!!)?.replies)

        on("DELETE /social/replies/r3") { """{"code":0}""" }
        community.deleteReply(detail().key, detail().replies.last())
        waitFor("删掉了") { detail().replies.size == 2 }
        assertEquals(1, state.reaction(detail().item!!)?.replies)
    }

    @Test
    fun `a post that is gone says so`() {
        feed(post("t1", 9))
        fail("GET /social/items/t1", 404, "动态不存在或看不到")
        fail("GET /social/items/t1/replies", 404, "动态不存在或看不到")
        loadFeed()
        community.openItem("t1", state.feed.single())
        waitFor("说明") { detail().error == "动态不存在或看不到" }
        assertNull(detail().item)
        assertTrue(state.feed.isEmpty())
    }

    // ==================== 通知 ====================

    private fun notice(id: Int, kind: String, more: String = "") =
        """{"id":$id,"kind":"$kind","actor":{"id":"2","nickname":"阿橘"},"target":"t1","createdAt":$id$more}"""

    /** 三条通知，一页两条；[read] 是看到第几条。 */
    private fun noticeRoutes(): () -> Int {
        var read = 1
        val all = listOf(notice(3, "like"), notice(2, "commentLike", ""","about":{"type":"comment","song":{"id":5,"nm":"晴天"}}"""), notice(1, "以后的新种类"))
        on("GET /social/notices") { request ->
            val before = request.requestUrl!!.queryParameter("before")?.toInt() ?: 99
            val rows = (3 downTo 1).filter { it < before }
            """{"code":0,"notices":[${rows.take(2).joinToString(",") { all[3 - it] }}],"more":${rows.size > 2},"unread":${3 - read}}"""
        }
        on("POST /social/notices/read") { request ->
            read = field(request, "upTo").toInt()
            """{"code":0,"unread":${3 - read}}"""
        }
        return { read }
    }

    private fun notices() = state.panels.last() as SocialPanel.Notices

    @Test
    fun `unread notices count on the badge until the list is opened`() {
        val read = noticeRoutes()
        start()
        waitFor("未读数") { state.noticeUnread == 2 }
        assertEquals(2, state.badge)
        assertEquals("没打开列表，不能算看过", 1, read())
        social.setForeground(true)
        community.openNotices()
        waitFor("标成已读") { state.noticeUnread == 0 }
        assertEquals(3, read())
        community.loadNotices(notices().key)
        waitFor("更早的") { notices().notices.size == 3 && !notices().more }
        assertEquals("不认识的种类不显示", listOf(3L, 2L), notices().notices.filter { it.known }.map { it.id })
        assertNull(community.noticeAction(notices().notices[2]))
        community.noticeAction(notices().notices[1])!!()
        assertEquals("晴天", (state.panels.last() as SocialPanel.Comments).song.nm)
        social.back()
        community.noticeAction(notices().notices[0])!!()
        assertEquals("t1", detail().itemId)
        social.back()
        assertTrue("返回一层是通知列表", state.panels.last() is SocialPanel.Notices)
    }

    @Test
    fun `a pushed notice raises the badge without another request`() {
        val event = """{"notice":${notice(8, "reply", ""","text":"好听"""")},"unread":4}"""
        replies["GET /social/events"] = {
            MockResponse().setHeader("Content-Type", "text/event-stream").setBody("event: notice\ndata: $event\n\n")
        }
        start()
        social.setForeground(true)
        waitFor("推送的通知") { state.noticeUnread == 4 }
        assertEquals(4, state.badge)
    }

    // ==================== 私信 ====================

    private val chat = """{"id":"c1","peerId":"1","peer":{"id":"1","nickname":"小鱼干"},"unread":0,"updatedAt":5}"""

    private fun openChat(vararg messages: String) {
        on("GET /social/conversations") { """{"code":0,"conversations":[$chat]}""" }
        on("GET /social/conversations/c1/messages") { """{"code":0,"messages":[${messages.joinToString(",")}],"conversation":$chat}""" }
        on("POST /social/conversations/c1/read") { """{"code":0,"unread":0}""" }
        start()
        social.openChat("1")
        waitFor("聊天内容") { state.messages.size == messages.size && !state.messagesLoading }
    }

    private fun message(seq: Int, more: String) =
        """{"id":"m$seq","seq":$seq,"conversationId":"c1","senderId":"1","kind":"text","createdAt":$seq,$more}"""

    @Test
    fun `attachments and quotes are read, and withdrawing clears the quote`() {
        openChat(
            message(1, """"text":"[图片]","attachment":{"type":"images","caption":"","images":[{"key":"k","url":"u","width":1,"height":2}]}"""),
            message(2, """"text":"[歌单] 夜里","attachment":{"type":"playlist","caption":"听听","playlist":{"id":"x","name":"夜里","count":3}}"""),
            message(3, """"text":"好看","quote":{"id":"m1","seq":1,"name":"小鱼干","kind":"images","text":""}""")
        )
        val (images, playlist, quoting) = state.messages
        assertEquals("u", images.attachment!!.images.single().url)
        assertEquals("[图片]", images.summary())
        assertEquals("[歌单] 夜里 听听", playlist.summary())
        assertEquals("[图片]", quoting.quote!!.summary())
        on("DELETE /social/messages/m1") { """{"code":0}""" }
        social.quote(images)
        social.deleteMessage("m1")
        waitFor("撤回") { state.messages[0].deleted }
        assertNull(state.messages[0].attachment)
        assertTrue(state.messages[2].quote!!.deleted)
        assertNull("正在引用的也撤回了", state.quoting)

        on("GET /social/messages/m2/playlist") { """{"code":0,"playlist":{"id":"x","name":"夜里","count":1,"songs":[{"id":1,"nm":"晴天"}]}}""" }
        social.openPlaylist(playlist)
        waitFor("歌单内容") { (state.panels.last() as SocialPanel.Playlist).playlist?.songs?.size == 1 }
    }

    @Test
    fun `pictures go out with the caption and the quote`() {
        openChat(message(1, """"text":"在吗""""))
        on("POST /social/images") { """{"code":0,"image":{"key":"k1","url":"u"}}""" }
        social.quote(state.messages.single())
        social.chatPictures.add(listOf(Uri.parse("content://pic/1")))
        waitFor("图片传好") { state.chatPictures.singleOrNull()?.image != null }
        fail("POST /social/messages", 500, "服务器忙")
        val results = mutableListOf<Boolean>()
        social.sendText("看") { results += it }
        waitFor("失败") { results.size == 1 }
        assertEquals("没发成图片还在", 1, state.chatPictures.size)
        on("POST /social/messages") { """{"code":0,"message":${message(2, """"text":"看","owned":true""")}}""" }
        social.sendText("看") { results += it }
        waitFor("发成了") { results == listOf(false, true) }
        val requests = sent("POST", "/social/messages")
        assertEquals(field(requests[0], "clientId"), field(requests[1], "clientId"))
        assertEquals("images" to "m1", field(requests[1], "kind") to field(requests[1], "replyTo"))
        assertEquals("k1", body(requests[1])["images"]!!.jsonArray.single().jsonPrimitive.content)
        assertTrue(state.chatPictures.isEmpty())
        assertNull(state.quoting)
    }

    @Test
    fun `my playlist is sent without the songs others cannot play`() {
        openChat(message(1, """"text":"在吗""""))
        local.createPlaylist("夜里", listOf(Song(id = 1, nm = "晴天", ar = "周杰伦", source = "netease"), Song(id = 2, nm = "录音", ar = "我", source = "local")))
        on("POST /social/messages/playlist") { """{"code":0,"message":${message(2, """"text":"[歌单] 夜里","owned":true""")}}""" }
        social.sendPlaylist(local.playlists.first { it.name == "夜里" })
        waitFor("发成了") { state.messages.size == 2 }
        val body = body(sent("POST", "/social/messages/playlist").single())
        assertEquals("1", body["to"]!!.jsonPrimitive.content)
        assertTrue(body["replyTo"].let { it == null || it is JsonNull })
        assertEquals(1, body["playlist"]!!.jsonObject["songs"]!!.jsonArray.size)
    }

    // ==================== 发现、举报、设置 ====================

    @Test
    fun `discover lists songs, playlists and people`() {
        on("GET /social/discover") {
            """{"code":0,"songs":[{"song":{"id":1,"nm":"晴天"},"platform":"网易云音乐","listeners":3,"plays":9}],
                "playlists":[{"id":"x","name":"夜里","count":3,"likes":2}],
                "people":[{"id":"8","nickname":"阿橘","isFollowing":true,"recent":{"id":2,"nm":"稻香"}}]}"""
        }
        start()
        community.loadDiscover()
        waitFor("发现") { state.discover != null }
        val found = state.discover!!
        assertEquals(3, found.songs.single().listeners)
        assertEquals(2, found.playlists.single().likes)
        assertEquals("稻香", found.people.single().recent?.nm)
        assertTrue(state.isFollowing(found.people.single()))
    }

    @Test
    fun `a report that fails stays open with the reason`() {
        start()
        community.openReport("r5")
        fail("POST /social/reports", 429, "举报太频繁了")
        community.submitReport("spam", " 广告 ")
        waitFor("失败原因") { state.reporting?.error == "举报太频繁了" }
        assertFalse(state.reporting!!.busy)
        on("POST /social/reports") { """{"code":0}""" }
        community.submitReport("spam", "广告")
        waitFor("交上去了") { state.reporting == null }
        val body = body(sent("POST", "/social/reports").first())
        assertEquals(listOf("r5", "spam", "广告"), listOf("target", "reason", "note").map { body[it]!!.jsonPrimitive.content })
    }

    @Test
    fun `the discover switch is sent as a boolean`() {
        on("PUT /social/preferences") { """{"code":0,"preferences":{"discoverable":false}}""" }
        start()
        social.setDiscoverable(false)
        waitFor("保存了") { state.preferences?.discoverable == false }
        val sent = sent("PUT", "/social/preferences").single()
        assertEquals("""{"discoverable":false}""", sent.body.clone().readUtf8())
    }
}
