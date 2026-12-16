package top.nekoh2o.player.data.bilibili

import okhttp3.OkHttpClient
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest

/** 本地假 B 站：所有请求都改道到这里，记下来逐条核对，绝不会真的发出去。 */
class FakeBiliServer : AutoCloseable {
    private val server = MockWebServer()
    val requests = java.util.concurrent.CopyOnWriteArrayList<RecordedRequest>()
    val replies = java.util.concurrent.ConcurrentHashMap<String, (RecordedRequest) -> MockResponse>()

    val http: OkHttpClient
    val client: BiliClient

    init {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                requests += request
                return replies[request.requestUrl!!.encodedPath]?.invoke(request)
                    ?: MockResponse().setBody("""{"code":0,"message":"0","data":{}}""")
            }
        }
        server.start()
        http = OkHttpClient.Builder().addInterceptor { chain ->
            val original = chain.request()
            val url = original.url.newBuilder().scheme("http").host(server.hostName).port(server.port).build()
            chain.proceed(original.newBuilder().url(url).header("X-Real-Host", original.url.host).build())
        }.build()
        client = BiliClient(http)
        json("/x/frontend/finger/spi", """{"code":0,"data":{"b_3":"DEVICE-3","b_4":"DEVICE-4"}}""")
        json("/x/web-interface/nav", """{"code":0,"data":{"isLogin":false,"wbi_img":{
            "img_url":"https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png",
            "sub_url":"https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png"}}}""")
    }

    fun json(path: String, body: String) { replies[path] = { MockResponse().setBody(body) } }
    fun on(path: String, reply: (RecordedRequest) -> MockResponse) { replies[path] = reply }

    fun last(path: String): RecordedRequest = requests.last { it.requestUrl!!.encodedPath == path }
    fun count(path: String): Int = requests.count { it.requestUrl!!.encodedPath == path }
    fun query(path: String, name: String): String? = last(path).requestUrl!!.queryParameter(name)

    fun form(path: String): Map<String, String> =
        last(path).body.clone().readUtf8().split('&').filter { '=' in it }.associate {
            java.net.URLDecoder.decode(it.substringBefore('='), "UTF-8") to
                java.net.URLDecoder.decode(it.substringAfter('='), "UTF-8")
        }

    override fun close() = server.shutdown()
}
