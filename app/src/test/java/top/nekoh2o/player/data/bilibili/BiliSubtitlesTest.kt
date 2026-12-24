package top.nekoh2o.player.data.bilibili

import kotlinx.coroutines.runBlocking
import okhttp3.mockwebserver.MockResponse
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
import top.nekoh2o.player.lyric.SubtitleCue

/** 视频字幕和章节：哪里取、先放哪一份、取不到时怎么办。 */
@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class BiliSubtitlesTest {
    private val fake = FakeBiliServer()
    private val client get() = fake.client
    private val bvid = "BV1aa411c7mD"
    private val open = "/x/v2/dm/view"
    private val player = "/x/player/wbi/v2"

    @Before fun setUp() {
        BiliSession.init(RuntimeEnvironment.getApplication())
        BiliSession.logout()
    }

    @After fun tearDown() {
        BiliSession.logout()
        fake.close()
    }

    private fun login() = assertTrue(BiliSession.importCookie("SESSDATA=sess; bili_jct=csrf-token; DedeUserID=42"))

    private fun track(language: String, translated: Int = 0) =
        """{"lan":"$language","lan_doc":"名字-$language","ai_type":$translated,"subtitle_url":"//aisubtitle.hdslb.com/$language.json"}"""

    private fun listing(vararg tracks: String) = """{"code":0,"data":{"subtitle":{"subtitles":[${tracks.joinToString(",")}]}}}"""

    private fun subtitles() = runBlocking { client.subtitles(bvid, 10, 22) }

    /** 很多视频只有自动生成的字幕，不登录也要拿得到。 */
    @Test fun `without login the generated subtitles are still found`() {
        fake.json(open, listing(track("ai-en", 1), track("ai-zh"), track("en-US"), track("zh-Hans")))
        assertEquals(listOf("zh-Hans", "en-US", "ai-zh", "ai-en"), subtitles().map { it.language })
        assertEquals("22", fake.query(open, "oid"))
        assertEquals("10", fake.query(open, "pid"))
        assertEquals(0, fake.count(player))
        assertEquals("https://aisubtitle.hdslb.com/zh-Hans.json", subtitles().first().url)
    }

    @Test fun `one failure is retried and none is not an error`() {
        var asked = 0
        fake.on(open) { if (asked++ == 0) MockResponse().setResponseCode(500) else MockResponse().setBody(listing(track("ai-zh"))) }
        assertEquals(listOf("ai-zh"), subtitles().map { it.language })
        fake.json(open, """{"code":0,"data":{}}""")
        assertTrue("真的没有字幕时是空的，不是失败", subtitles().isEmpty())
        fake.on(open) { MockResponse().setResponseCode(500) }
        assertTrue("取不到要说出来，不能当成没有", runCatching { subtitles() }.isFailure)
    }

    @Test fun `a signed in user also gets what the player page lists`() {
        login()
        fake.json(open, """{"code":0,"data":{}}""")
        fake.json(player, listing(track("ja")))
        assertEquals(listOf("ja"), subtitles().map { it.language })
        fake.on(open) { MockResponse().setResponseCode(500) }
        assertEquals("一个接口坏了就用另一个", listOf("ja"), subtitles().map { it.language })
    }

    @Test fun `addresses outside bilibili are ignored`() {
        assertEquals("https://i0.hdslb.com/a.json", subtitleUrl("http://i0.hdslb.com/a.json"))
        listOf("https://evil.com/a.json", "//hdslb.com.evil.com/a.json", "", "a.json").forEach { assertNull(it, subtitleUrl(it)) }
    }

    @Test fun `the wanted language is picked whoever wrote it`() {
        fun one(language: String) = BiliSubtitle(language, language, "https://x.hdslb.com/")
        val tracks = listOf(one("zh-Hans"), one("en-US"), one("ai-ja"))
        assertEquals("ai-ja", pickSubtitle(tracks, "ja")?.language)
        assertEquals("没有这种语言就用最好的那份", "zh-Hans", pickSubtitle(tracks, "ko")?.language)
        assertEquals("还没选过语言", "zh-Hans", pickSubtitle(tracks, "")?.language)
        assertNull(pickSubtitle(emptyList(), "zh"))
        assertEquals(listOf("zh", "zh-hant", "zh-hant", "zh", "en"), listOf("ai-zh", "zh-Hant", "zh-TW", "zh-CN", "en-US").map { one(it).family })
    }

    @Test fun `cues are ordered and shown only while they last`() {
        fake.json("/ai-zh.json", """{"body":[{"from":5,"to":7,"content":"第二句 "},{"from":1.5,"to":3,"content":"第一句"},{"to":9,"content":"坏的"}]}""")
        val cues = runBlocking { client.subtitleCues(BiliSubtitle("ai-zh", "中文", "https://aisubtitle.hdslb.com/ai-zh.json")) }
        assertEquals(listOf(SubtitleCue(1.5, 3.0, "第一句"), SubtitleCue(5.0, 7.0, "第二句 ")), cues)
        assertEquals(
            listOf("", "第一句", "第一句", "", "第二句", ""),
            listOf(0.0, 1.5, 2.99, 3.0, 6.0, 7.0).map { subtitleAt(cues, it) }
        )
        assertEquals("", subtitleAt(emptyList(), 1.0))
    }

    @Test fun `chapters keep only the ones made by the uploader`() = runBlocking {
        fake.json(player, """{"code":0,"data":{"last_play_time":3000,"last_play_cid":22,"view_points":[
            {"type":2,"from":0,"to":30,"content":" 开场 "},{"type":2,"from":30,"to":90,"content":"正片"},{"type":1,"from":5,"to":9,"content":"高能"}]}}""")
        val info = client.playerInfo(bvid, 10, 22)
        assertEquals(listOf(BiliChapter(0, 30_000, "开场"), BiliChapter(30_000, 90_000, "正片")), info.chapters)
    }
}
