package top.nekoh2o.player.ui.social

import android.app.Application
import android.net.Uri
import android.os.Looper
import com.jakewharton.retrofit2.converter.kotlinx.serialization.asConverterFactory
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import retrofit2.Retrofit
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.LocalStore
import top.nekoh2o.player.data.social.SocialApi
import top.nekoh2o.player.data.social.SocialRepository
import top.nekoh2o.player.data.social.SocialSseConnection
import java.time.Duration
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.CountDownLatch

/** 对着本地假服务器跑真实的接口层：地址、请求内容和返回格式都一起核对。没定义的地址答 404，和旧服务器一样。 */
abstract class SocialServerTest {
    protected val server = MockWebServer()
    protected val replies = ConcurrentHashMap<String, (RecordedRequest) -> MockResponse>()
    protected val requests = CopyOnWriteArrayList<RecordedRequest>()
    protected val app = RuntimeEnvironment.getApplication()
    protected val local = LocalStore(app)
    protected val played = mutableListOf<Triple<List<String>, Int, Long>>()
    protected val social: SocialViewModel
    protected val shrunk = mutableListOf<Uri>()
    protected val state get() = social.state.value
    protected val released = CountDownLatch(1)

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
            connect = { SocialSseConnection(client.newCall(Request.Builder().url(server.url("/social/events")).build())) },
            // 不真的读图片，内容就是它的地址
            shrink = { shrunk += it; it.toString().toByteArray() }
        )
    }

    @After
    fun tearDown() {
        released.countDown()
        social.stop()
        idle()
        server.shutdown()
    }

    protected fun on(route: String, body: (RecordedRequest) -> String) {
        replies[route] = { MockResponse().setBody(body(it)) }
    }

    protected fun fail(route: String, status: Int, msg: String) {
        replies[route] = { MockResponse().setResponseCode(status).setBody("""{"code":$status,"msg":"$msg"}""") }
    }

    protected fun idle() = shadowOf(Looper.getMainLooper()).idle()

    protected fun waitFor(what: String, millis: Long = 5_000, done: () -> Boolean) {
        val end = System.nanoTime() + millis * 1_000_000
        while (true) {
            idle()
            if (done()) return
            check(System.nanoTime() < end) { "没等到：$what；提示=${state.toast}；请求=${requests.map { "${it.method} ${it.path}" }}" }
            Thread.sleep(5)
        }
    }

    /** 让主线程的时钟往前走，触发到点的任务。 */
    protected fun advance(seconds: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(seconds))

    protected fun sent(method: String, path: String) =
        requests.filter { it.method == method && it.requestUrl!!.encodedPath == path }

    protected fun body(request: RecordedRequest): JsonObject =
        Json.parseToJsonElement(request.body.clone().readUtf8()).jsonObject

    protected fun start() {
        social.start("me")
        waitFor("登录后的第一轮请求") { !state.loadingConversations && state.published != null }
    }
}
