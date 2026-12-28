package top.nekoh2o.player.data.repo

import java.io.IOException
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import top.nekoh2o.player.data.bilibili.BiliLyrics
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.bilibili.BiliSession
import top.nekoh2o.player.data.bilibili.FakeBiliServer
import top.nekoh2o.player.data.bilibili.subtitleUrl
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.store.LyricFixStore

@RunWith(RobolectricTestRunner::class)
@Config(manifest = Config.NONE, sdk = [28])
class BiliSongLyricsTest {
    private val fake = FakeBiliServer()
    private val site = MockWebServer()
    private val bvid = "BV1aa411c7mD"
    private val song = Song(1, "【4K】随便起的标题", "UP", source = BiliMusic.SOURCE, hash = bvid, providerMediaId = bvid)
    private val fixes by lazy { LyricFixStore(RuntimeEnvironment.getApplication()) }
    private val shared by lazy { SharedLyrics(site.url("/").toString()) { OkHttpClient() } }
    private fun text(i: Int) = kotlin.random.Random(i).let { r -> (0 until 7).map { (0x4e00 + r.nextInt(3000)).toChar() }.joinToString("") }
    private val original = (0 until 12).map { LyricLine(10.0 + it * 5, text(it)) }
    private val searched = mutableListOf<String>()
    private var made = emptyList<LyricLine>()
    private fun lyrics() = BiliSongLyrics(fixes, shared, BiliLyrics(
        fake.client, searchSongs = { searched += it; listOf(Song(7, "晴天", "翻唱"), Song(8, "晴天", "周杰伦")) },
        lyricOf = { if (it == 8L) original else listOf(LyricLine(0.0, "别的歌")) }
    ), generated = { made })

    @Before
    fun setUp() {
        RuntimeEnvironment.getApplication().getSharedPreferences("lyric_fixes", 0).edit().clear().commit()
        BiliSession.init(RuntimeEnvironment.getApplication())
        BiliSession.importCookie("SESSDATA=secret; bili_jct=x; DedeUserID=1")
        site.start()
        fake.json("/x/web-interface/wbi/view", """{"code":0,"data":{"bvid":"$bvid","aid":9,"cid":22,"title":"t","pages":[{"cid":22,"page":1,"part":"一"}]}}""")
        fake.json("/x/player/wbi/v2", """{"code":0,"data":{"bgm_info":{"music_id":"MA400","music_title":"发现《晴天》"}}}""")
        fake.json("/x/copyright-music-publicity/bgm/detail", """{"code":0,"data":{"music_title":"晴天","origin_artist":"周杰伦"}}""")
        fake.json("/x/v2/dm/view", """{"code":0,"data":{"subtitle":{"subtitles":[{"lan":"ai-zh","subtitle_url":"//aisubtitle.hdslb.com/bfs/x?auth_key=1"}]}}}""")
        fake.json("/bfs/x", original.joinToString(",", """{"body":[""", "]}") { """{"from":${it.time + 14},"to":${it.time + 17},"content":"♪ ${it.text} ♪"}""" })
    }

    @After
    fun tearDown() { BiliSession.logout(); fake.close(); site.shutdown() }

    private fun nothingShared() = site.enqueue(MockResponse().setBody("""{"code":0,"lyric":null}"""))

    @Test
    fun `lyrics follow the recognised song and the subtitles of the video`() = runBlocking {
        val found = lyrics().choose(song, LyricSource.MATCHED)!!
        assertEquals(LyricOrigin.ALIGNED, found.origin)
        assertEquals(24.0, found.lines[0].time, 0.1)
        assertEquals("歌名用 B 站认出来的，不用视频标题", listOf("晴天 周杰伦"), searched)
        assertEquals("22", fake.query("/x/v2/dm/view", "oid"))
        assertNull("字幕文件不用带登录信息", fake.last("/bfs/x").getHeader("Cookie"))
        assertEquals("选过的来源下次还用", LyricOrigin.ALIGNED, lyrics().load(song).origin)
        assertEquals("选了别的来源就不用问本站", 0, site.requestCount)
    }

    @Test
    fun `the subtitles of the video are used first`() = runBlocking {
        nothingShared()
        val found = lyrics().load(song)
        assertEquals(LyricOrigin.SUBTITLE, found.origin)
        assertEquals("音符记号去掉，时间就是字幕的时间", LyricLine(24.0, original[0].text), found.lines[0])
        assertTrue("有字幕就不用去网易云找", searched.isEmpty())
        assertEquals("/social/lyrics?video=$bvid", site.takeRequest().path)
    }

    @Test
    fun `choosing a source that has nothing keeps the previous choice`() = runBlocking {
        fake.json("/x/v2/dm/view", """{"code":0,"data":{"subtitle":{"subtitles":[]}}}""")
        assertNull(lyrics().choose(song, LyricSource.SUBTITLE))
        nothingShared()
        assertNull(lyrics().choose(song, LyricSource.CORRECTED))
        assertNull(fixes.source(song))
    }

    @Test
    fun `human subtitles come before automatic and translated ones`() = runBlocking {
        fake.json("/x/v2/dm/view", """{"code":0,"data":{"subtitle":{"subtitles":[
            {"lan":"ai-zh","ai_type":1,"subtitle_url":"//aisubtitle.hdslb.com/bfs/x"},
            {"lan":"ai-ja","ai_type":0,"subtitle_url":"//aisubtitle.hdslb.com/bfs/x"},
            {"lan":"zh-CN","ai_type":0,"subtitle_url":"//i0.hdslb.com/bfs/human"}]}}}""")
        fake.json("/bfs/human", """{"body":[{"from":1,"to":2,"content":"[音乐]"},{"from":3,"to":5,"content":"花の匂い\n花的香气"},{"from":6,"to":8,"content":"一句话\n换了行"}]}""")
        assertEquals(
            listOf(LyricLine(3.0, "花の匂い", translation = "花的香气"), LyricLine(6.0, "一句话 换了行")),
            lyrics().choose(song, LyricSource.SUBTITLE)!!.lines
        )
    }

    @Test
    fun `without subtitles the original timing is kept and said so`() = runBlocking {
        nothingShared()
        fake.json("/x/v2/dm/view", """{"code":0,"data":{"subtitle":{"subtitles":[]}}}""")
        val found = lyrics().load(song)
        assertEquals(LyricOrigin.UNALIGNED, found.origin)
        assertEquals(original, found.lines)
    }

    @Test
    fun `a correction on the site wins and a missing endpoint does not break anything`() = runBlocking {
        val byOthers = """{"code":0,"lyric":{"lyric":"[00:03.00]修正过","translation":"","userName":"小明","owned":false}}"""
        site.enqueue(MockResponse().setBody(byOthers))
        assertEquals("视频有字幕时默认用字幕", LyricOrigin.SUBTITLE, lyrics().load(song).origin)
        fake.json("/x/v2/dm/view", """{"code":0,"data":{"subtitle":{"subtitles":[]}}}""")
        site.enqueue(MockResponse().setBody(byOthers))
        val fixed = lyrics().load(song)
        assertEquals(listOf("修正过"), fixed.lines.map { it.text })
        assertEquals("小明", fixed.author)
        assertFalse(fixed.owned)
        assertTrue(searched.isEmpty())
        site.enqueue(MockResponse().setResponseCode(404).setBody("<html>"))
        assertEquals(LyricOrigin.UNALIGNED, lyrics().load(song).origin)
    }

    @Test
    fun `generated lyrics come after shared ones and before a search`() = runBlocking {
        made = listOf(LyricLine(2.0, "听出来的"))
        nothingShared()
        assertEquals("有字幕就用字幕", LyricOrigin.SUBTITLE, lyrics().load(song).origin)
        fake.json("/x/v2/dm/view", """{"code":0,"data":{"subtitle":{"subtitles":[]}}}""")
        site.enqueue(MockResponse().setBody("""{"code":0,"lyric":{"lyric":"[00:03.00]修正过","translation":"","userName":"小明","owned":false}}"""))
        assertEquals(LyricOrigin.SHARED, lyrics().load(song).origin)
        nothingShared()
        val found = lyrics().load(song)
        assertEquals(LyricOrigin.GENERATED to made, found.origin to found.lines)
        assertTrue("有生成的就不用去网易云找", searched.isEmpty())
        fixes.setCorrection(song, top.nekoh2o.player.lyric.LyricFormat.encode(listOf(LyricLine(2.0, "改对了"))))
        assertEquals("自己改过的最优先", LyricOrigin.MINE, lyrics().load(song).origin)
    }

    @Test
    fun `a correction stays on this device until the site accepts it`() = runBlocking {
        val mine = listOf(LyricLine(5.0, "我改的"))
        fixes.setSource(song, LyricSource.SUBTITLE)
        site.enqueue(MockResponse().setResponseCode(401).setBody("""{"code":401,"msg":"请先登录本站账号"}"""))
        try { lyrics().save(song, mine, LyricSaveTo.EVERYONE); fail("应当失败") } catch (e: IOException) { assertEquals("请先登录本站账号", e.message) }
        val local = lyrics().load(song)
        assertEquals(LyricOrigin.MINE, local.origin)
        assertEquals("我改的", local.lines.single().text)

        site.enqueue(MockResponse().setBody("""{"code":0,"lyric":{"lyric":"[00:05.000]我改的","translation":"","userName":"我","owned":true}}"""))
        val saved = lyrics().save(song, mine, LyricSaveTo.EVERYONE)
        assertEquals(LyricOrigin.SHARED, saved.origin)
        assertNull("传上去后以本站为准", fixes.correction(song))
        site.takeRequest()
        val request = site.takeRequest()
        assertEquals("PUT", request.method)
        assertTrue(request.body.readUtf8().contains("\"video\":\"$bvid\""))
    }

    @Test
    fun `a correction kept private is never sent`() = runBlocking {
        val mine = listOf(LyricLine(5.0, "我改的"))
        assertEquals(LyricOrigin.MINE, lyrics().save(song, mine, LyricSaveTo.DEVICE).origin)
        assertEquals(mine, lyrics().load(song).lines)
        assertEquals(0, site.requestCount)
    }

    @Test
    fun `a correction synced to the account wins over shared ones and has its own address`() = runBlocking {
        val mine = listOf(LyricLine(5.0, "我改的"))
        val stored = """{"lyric":"[00:05.000]我改的","translation":""}"""
        site.enqueue(MockResponse().setBody("""{"code":0,"mine":$stored}"""))
        assertEquals(LyricOrigin.SYNCED, lyrics().save(song, mine, LyricSaveTo.ACCOUNT).origin)
        assertEquals("/social/lyrics/mine", site.takeRequest().path)
        assertNull("存进账号后本机不用再留一份", fixes.correction(song))
        site.enqueue(MockResponse().setBody("""{"code":0,"lyric":{"lyric":"[00:03.00]别人的","userName":"小明"},"mine":$stored}"""))
        val loaded = lyrics().load(song)
        assertEquals(LyricOrigin.SYNCED to mine, loaded.origin to loaded.lines)
        assertTrue(loaded.owned)

        site.enqueue(MockResponse().setResponseCode(404).setBody("Not Found"))
        try { lyrics().save(song, mine, LyricSaveTo.ACCOUNT); fail() } catch (_: IOException) {}
        assertEquals("本站没更新时留在本机", mine, fixes.correction(song))
    }

    @Test
    fun `a time adjustment belongs to one version of the lyrics`() {
        fixes.setOffset(song, original, 1500)
        assertEquals(1500, LyricFixStore(RuntimeEnvironment.getApplication()).offset(song, original))
        assertEquals(0, fixes.offset(song, original.drop(1)))
        fixes.setOffset(song, original, 0)
        assertEquals(0, fixes.offset(song, original))
    }

    @Test
    fun `subtitle files only come from bilibili`() {
        assertEquals("https://aisubtitle.hdslb.com/a?auth_key=1", subtitleUrl("http://aisubtitle.hdslb.com/a?auth_key=1"))
        assertNull(subtitleUrl("https://example.com/a"))
        assertNull(subtitleUrl(""))
    }
}
