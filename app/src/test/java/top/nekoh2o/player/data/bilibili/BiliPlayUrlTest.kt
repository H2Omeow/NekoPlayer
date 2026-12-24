package top.nekoh2o.player.data.bilibili

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.Dispatcher
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.mockwebserver.RecordedRequest
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/**
 * 取流：fnval=1 的 MP4 只有 360P/720P（登录了也一样），所以改成先要 DASH。
 * 这里固定选流规则（编码优先级、清晰度回退、过滤 HDR/杜比/8K、音频取最高码率）和没有 DASH 时的回退。
 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class BiliPlayUrlTest {

    private val json = Json { ignoreUnknownKeys = true; coerceInputValues = true }

    private fun data(text: String): BiliPlayData = json.decodeFromString(text)

    /** 一个典型的登录后 DASH 响应：1080P+ / 1080P 各有 AVC 和 HEVC，720P 只有 HEVC，另有 HDR。 */
    private val dashJson = """
        {
          "quality": 80,
          "accept_quality": [125, 112, 80, 64, 32, 16],
          "accept_description": ["HDR 真彩", "高清 1080P+", "高清 1080P", "高清 720P", "清晰 480P", "流畅 360P"],
          "dash": {
            "video": [
              {"id": 125, "base_url": "https://v/hdr.m4s", "codecid": 12, "bandwidth": 9000},
              {"id": 112, "base_url": "https://v/112-hevc.m4s", "codecid": 12, "bandwidth": 3000},
              {"id": 112, "baseUrl": "https://v/112-avc.m4s", "backupUrl": ["https://b/112-avc.m4s"], "codecid": 7, "bandwidth": 5000},
              {"id": 80, "base_url": "https://v/80-avc.m4s", "backup_url": ["https://b/80-avc.m4s"], "codecid": 7, "bandwidth": 2500},
              {"id": 80, "base_url": "https://v/80-hevc.m4s", "codecid": 12, "bandwidth": 1500},
              {"id": 64, "base_url": "https://v/64-hevc.m4s", "codecid": 12, "bandwidth": 900},
              {"id": 32, "base_url": "https://v/32-av1.m4s", "codecid": 13, "bandwidth": 400}
            ],
            "audio": [
              {"id": 30216, "base_url": "https://a/64k.m4s", "bandwidth": 64000},
              {"id": 30280, "base_url": "https://a/192k.m4s", "backup_url": null, "bandwidth": 192000},
              {"id": 30232, "base_url": "https://a/132k.m4s", "bandwidth": 132000}
            ]
          }
        }
    """.trimIndent()

    private val all = setOf(VideoCodecs.AVC, VideoCodecs.HEVC, VideoCodecs.AV1)

    @Test
    fun picksRequestedQualityPreferringAvcAndBestAudio() {
        val s = BiliClient.pickDash(data(dashJson), 112, all)!!
        assertEquals(112, s.quality)
        assertEquals("https://v/112-avc.m4s", s.url)
        assertEquals("https://b/112-avc.m4s", s.backupUrl)
        assertEquals(VideoCodecs.AVC, s.codecId)
        assertEquals("https://a/192k.m4s", s.audioUrl)
        assertEquals("", s.audioBackupUrl)
        assertEquals("高清 1080P+", s.qualityLabel)
    }

    @Test
    fun qualityMenuOnlyListsPlayableStreamsAndDropsHdr() {
        val s = BiliClient.pickDash(data(dashJson), 80, all)!!
        assertEquals(listOf(112, 80, 64, 32), s.acceptQuality)
        assertEquals(listOf("高清 1080P+", "高清 1080P", "高清 720P", "清晰 480P"), s.acceptLabels)
    }

    @Test
    fun unsupportedCodecsAreSkipped() {
        // 只能解 AVC：720P 只有 HEVC、480P 只有 AV1，菜单里不该出现
        val s = BiliClient.pickDash(data(dashJson), 64, setOf(VideoCodecs.AVC))!!
        assertEquals(listOf(112, 80), s.acceptQuality)
        // 请求 720P 但没有，退到不超过它的最高档也没有，只能用最低档 1080P
        assertEquals(80, s.quality)
        assertEquals("https://v/80-avc.m4s", s.url)
    }

    @Test
    fun fallsBackToHighestBelowRequested() {
        // 请求 4K：没有，用不超过 4K 的最高档 1080P+
        assertEquals(112, BiliClient.pickDash(data(dashJson), 120, all)!!.quality)
        // 请求 720P：有 HEVC 版本
        val s = BiliClient.pickDash(data(dashJson), 64, all)!!
        assertEquals(64, s.quality)
        assertEquals(VideoCodecs.HEVC, s.codecId)
    }

    @Test
    fun noDashOrNoPlayableStreamReturnsNull() {
        assertNull(BiliClient.pickDash(data("""{"quality":64,"durl":[{"url":"https://m/1.mp4"}]}"""), 80, all))
        val onlyHdr = """{"dash":{"video":[{"id":126,"base_url":"https://v/dv.m4s","codecid":12}],"audio":[]}}"""
        assertNull(BiliClient.pickDash(data(onlyHdr), 80, all))
    }

    @Test
    fun peerNodesAreTriedLast() {
        val peer = "https://xy1x2x3x4xy.mcdn.bilivideo.cn:8082/a.m4s"
        assertEquals(
            listOf("https://upos.bilivideo.com/a.m4s?from=.mcdn.bilivideo.cn", "https://b/a.m4s", peer),
            steadyFirst(listOf(peer, "https://upos.bilivideo.com/a.m4s?from=.mcdn.bilivideo.cn", "", "https://b/a.m4s", peer))
        )
    }

    @Test
    fun durlKeepsMp4Behaviour() {
        val s = BiliClient.pickDurl(
            data(
                """{"quality":64,"accept_quality":[64,16],"accept_description":["高清 720P","流畅 360P"],
                   "durl":[{"url":"https://m/720.mp4","backup_url":["https://b/720.mp4"]}]}"""
            )
        )
        assertEquals("https://m/720.mp4", s.url)
        assertEquals("https://b/720.mp4", s.backupUrl)
        assertEquals("", s.audioUrl)
        assertEquals("高清 720P", s.qualityLabel)
    }

    // ==================== 整条请求链路 ====================

    private val server = MockWebServer()
    private val fnvals = mutableListOf<String>()
    private var playReply: (String) -> String = { "" }

    @Before
    fun setUp() {
        server.dispatcher = object : Dispatcher() {
            override fun dispatch(request: RecordedRequest): MockResponse {
                val url = request.requestUrl!!
                return when (url.encodedPath) {
                    "/x/web-interface/nav" -> MockResponse().setBody(
                        """{"code":-101,"data":{"isLogin":false,"wbi_img":{
                           "img_url":"https://i0.hdslb.com/bfs/wbi/7cd084941338484aae1ad9425b84077c.png",
                           "sub_url":"https://i0.hdslb.com/bfs/wbi/4932caff0ff746eab6f01bf08b70ac45.png"}}}"""
                    )
                    "/x/player/wbi/playurl" -> {
                        val fnval = url.queryParameter("fnval").orEmpty()
                        fnvals += fnval
                        MockResponse().setBody(playReply(fnval))
                    }
                    else -> MockResponse().setBody("""{"code":0,"message":"0"}""")
                }
            }
        }
        server.start()
        val http = OkHttpClient.Builder().addInterceptor { chain ->
            val original = chain.request()
            val url = original.url.newBuilder().scheme("http").host(server.hostName).port(server.port).build()
            chain.proceed(original.newBuilder().url(url).build())
        }.build()
        client = BiliClient(http)
        BiliSession.init(RuntimeEnvironment.getApplication())
        BiliSession.logout()
    }

    private lateinit var client: BiliClient

    @After
    fun tearDown() {
        BiliSession.logout()
        server.shutdown()
    }

    @Test
    fun requestsDashFirst() = runBlocking {
        playReply = { """{"code":0,"data":$dashJson}""" }
        val s = client.playUrl("BV1xx", 42, 80, all)
        assertEquals(listOf("4048"), fnvals)
        assertEquals("https://v/80-avc.m4s", s.url)
        assertEquals("https://a/192k.m4s", s.audioUrl)
    }

    @Test
    fun fallsBackToMp4WhenDashMissing() = runBlocking {
        playReply = { fnval ->
            if (fnval == "1") """{"code":0,"data":{"quality":64,"durl":[{"url":"https://m/720.mp4"}]}}"""
            else """{"code":0,"data":{"quality":64}}"""
        }
        val s = client.playUrl("BV1xx", 42, 80, all)
        assertEquals(listOf("4048", "1"), fnvals)
        assertEquals("https://m/720.mp4", s.url)
        assertTrue(s.audioUrl.isEmpty())
    }
}
