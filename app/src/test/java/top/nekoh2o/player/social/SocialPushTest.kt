package top.nekoh2o.player.social

import android.app.Application
import android.app.Notification
import android.app.NotificationManager
import android.net.Uri
import com.jakewharton.retrofit2.converter.kotlinx.serialization.asConverterFactory
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import retrofit2.Retrofit
import top.nekoh2o.player.AppVisibility
import top.nekoh2o.player.SocialDeepLink
import top.nekoh2o.player.SocialDeepLinks
import top.nekoh2o.player.data.social.SocialApi
import top.nekoh2o.player.data.social.SocialConversation
import top.nekoh2o.player.data.social.SocialMessage
import top.nekoh2o.player.data.social.SocialRepository
import java.util.concurrent.ConcurrentHashMap

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28], application = Application::class)
class SocialPushTest {
    private val app = RuntimeEnvironment.getApplication()
    private val routes = ConcurrentHashMap<String, String>()
    private val server = MockWebServer().apply {
        dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest) = routes[request.requestUrl!!.encodedPath]
                ?.let { MockResponse().setHeader("Content-Type", "application/json").setBody(it) }
                ?: MockResponse().setResponseCode(404).setBody("""{"code":404,"msg":"没有这个接口"}""")
        }
        start()
    }
    private val repo = Json { ignoreUnknownKeys = true; coerceInputValues = true }.let { json ->
        SocialRepository(
            Retrofit.Builder().baseUrl(server.url("/")).addConverterFactory(json.asConverterFactory("application/json".toMediaType()))
                .build().create(SocialApi::class.java)
        )
    }

    @After
    fun tearDown() {
        AppVisibility.onStop()
        server.shutdown()
    }

    private fun chat(id: String, seq: Int, unread: Int, more: String = "\"text\":\"第 $seq 条\"") =
        """{"id":"$id","peerId":"peer-$id","unread":$unread,"lastMessage":{"id":"m$seq","seq":$seq,"conversationId":"$id",
            "senderId":"peer-$id","sender":{"id":"peer-$id","nickname":"小猫"},$more}}"""

    /** 看一次，返回通知栏里现在有哪些。 */
    private fun sweep(vararg chats: String): List<String> = runBlocking {
        routes["/social/conversations"] = """{"code":0,"conversations":[${chats.joinToString(",")}]}"""
        SocialPush.sweep(app, repo)
        shown()
            .map { "${it.extras.getString(Notification.EXTRA_TITLE)}：${it.extras.getCharSequence(Notification.EXTRA_TEXT)}" }
    }

    private fun shown(): List<Notification> = shadowOf(app.getSystemService(NotificationManager::class.java)).allNotifications

    private fun notice(id: Int, kind: String, more: String = "") =
        """{"id":$id,"kind":"$kind","actor":{"id":"7","nickname":"小猫"},"target":"t$id"$more}"""

    private fun notices(unread: Int, vararg notices: String) {
        routes["/social/notices"] = """{"code":0,"notices":[${notices.joinToString(",")}],"more":false,"unread":$unread}"""
    }

    private fun Notification.link() = shadowOf(contentIntent).savedIntent.data.toString()

    @Test
    fun `点赞和回复也提醒，点开去那条动态`() {
        notices(1, notice(4, "reply", ""","text":"好听""""))
        assertEquals(listOf("小猫 回复了你：好听"), sweep())
        assertEquals("nekoplayer://item?id=t4", shown().single().link())
        assertEquals("提醒过的不再提醒", 1, sweep().size)
    }

    @Test
    fun `攒了几条通知只弹一条，点开看列表`() {
        notices(3, notice(6, "follow"), notice(5, "like"), notice(4, "以后的新种类"))
        assertEquals(1, sweep().size)
        assertEquals("nekoplayer://notices", shown().single().link())
        assertEquals("小猫 关注了你", shown().single().extras.getString(Notification.EXTRA_TITLE))
    }

    @Test
    fun `看过的和在软件里已经看得到的通知不提醒`() {
        SocialPush.seen(app, emptyList(), notice = 5)
        notices(1, notice(5, "like"))
        assertEquals(0, sweep().size)
        notices(0, notice(6, "like", ""","read":true"""))
        assertEquals(0, sweep().size)
        notices(1, notice(7, "follow"))
        assertEquals(1, sweep().size)
        assertEquals("nekoplayer://user?id=7", shown().single().link())
    }

    @Test
    fun `通知里的链接认得出来`() {
        assertEquals(SocialDeepLink.Notices, SocialDeepLinks.parse(Uri.parse("nekoplayer://notices")))
        assertEquals(SocialDeepLink.Item("t4"), SocialDeepLinks.parse(Uri.parse("nekoplayer://item?id=t4")))
        assertEquals(null, SocialDeepLinks.parse(Uri.parse("nekoplayer://item?id=../x")))
    }

    @Test
    fun `新私信只提醒一次，已读的和自己发的不提醒`() {
        assertEquals(emptyList<String>(), sweep(chat("a", 1, 0), chat("b", 2, 1, "\"text\":\"我发的\",\"owned\":true"), chat("c", 3, 1, "\"deleted\":true")))
        val first = sweep(chat("a", 4, 1))
        assertEquals(1, first.size)
        assertEquals(true, first[0].endsWith("第 4 条"))
        assertEquals(first, sweep(chat("a", 4, 1)))
        val second = sweep(chat("a", 6, 3))
        assertEquals(2, second.size)
        assertEquals(true, second.any { "3" in it.substringBefore("：") && it.endsWith("第 6 条") })
    }

    @Test
    fun `离开软件前已经看得到的不提醒，之后来的才提醒`() {
        SocialPush.seen(app, listOf(SocialConversation(id = "a", unread = 2, lastMessage = SocialMessage(id = "m5", seq = 5, conversationId = "a"))))
        assertEquals(0, sweep(chat("a", 5, 2)).size)
        assertEquals(1, sweep(chat("a", 7, 3, "\"kind\":\"song\",\"song\":{\"id\":\"1\",\"nm\":\"晴天\"}")).size)
    }

    @Test
    fun `软件开着时不弹通知`() {
        AppVisibility.onStart()
        assertEquals(0, sweep(chat("z", 9, 1)).size)
    }
}
