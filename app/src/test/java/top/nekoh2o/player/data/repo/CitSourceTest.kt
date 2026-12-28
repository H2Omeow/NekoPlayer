package top.nekoh2o.player.data.repo

import kotlinx.coroutines.runBlocking
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.*
import org.junit.Test
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.plugins.PluginState
import top.nekoh2o.player.data.plugins.withUsableSource
import top.nekoh2o.player.data.sync.SyncCodec
import top.nekoh2o.player.data.sync.songKey
import top.nekoh2o.player.playback.UnplayableSongException
import java.io.IOException

/** Cit 音源：只问一次、超了不重试、用不了就照官方的放。 */
class CitSourceTest {
    private val song = Song(123, "夜曲", "歌手", via = "cit")
    private val official = AudioQuality("lossless", "无损", 3)

    private class Server(vararg val replies: CitReply) {
        val asked = ArrayList<Triple<String, String, JsonObject?>>()
        val tokens = ArrayList<String>()
        var failure: Exception? = null
        suspend fun send(method: String, path: String, token: String, body: JsonObject?): CitReply {
            asked += Triple(method, path, body); tokens += token
            failure?.let { throw it }
            return replies[(asked.size - 1).coerceAtMost(replies.lastIndex)]
        }
    }

    private fun reply(status: Int, text: String?) = CitReply(status, text?.let { Json.parseToJsonElement(it).jsonObject })
    private fun found(url: String = "https://audio.test/a.flac") = reply(200,
        """{"code":0,"data":{"url":"$url","quality":"flac","size":9,"usage":{"used":4,"limit":50,"wait":0}}}""")
    private fun refused(status: Int, reason: String, message: String) =
        reply(status, """{"code":$status,"msg":"$message","reason":"$reason"}""")
    private val full = reply(429, """{"code":429,"msg":"现在用 Cit 的人太多，请 20 秒后再试","reason":"cit","retryAfter":20,
        "usage":{"used":50,"limit":50,"wait":20000}}""")

    private var now = 1_000_000L
    private var token = "my-token"
    private fun cit(server: Server) = CitSource({ token }, server::send, { now })
    private val officialAsked = ArrayList<Song>()
    private fun repository(cit: CitSource, works: Boolean = true) = SongQualityRepository(
        { asked, _ -> officialAsked += asked; listOf(official) },
        { _, quality, _ -> if (works) ResolvedAudio(quality, "https://official.test/a.flac") else null }, cit
    )

    @Test fun asksOnceForTheWantedQualityWithTheLogin() = runBlocking {
        val server = Server(found())
        val source = cit(server)
        val audio = repository(source).resolvePlayback(song, "lossless")!!
        assertEquals("https://audio.test/a.flac", audio.url)
        assertEquals("缓存要和官方的分开", "cit-flac", audio.quality.id)
        assertEquals("""{"plat":"wy","id":"123","quality":"flac"}""", server.asked.single().third.toString())
        assertEquals(listOf("my-token"), server.tokens)
        assertTrue(officialAsked.isEmpty())
        assertEquals(4 to 50, source.state.value.run { used to limit })
    }

    @Test fun reopeningTheSameSongDoesNotCountAgain() = runBlocking {
        val server = Server(found("https://audio.test/1"), found("https://audio.test/2"), found("https://audio.test/3"))
        val source = cit(server)
        repeat(3) { source.resolve(song, "lossless") }
        assertEquals(1, server.asked.size)
        source.reportBroken("https://audio.test/1")
        assertEquals("https://audio.test/2", source.resolve(song, "lossless").url)
        token = "other"
        assertEquals("换了账号要重新核对", "https://audio.test/3", source.resolve(song, "lossless").url)
        now += 6 * 60_000
        source.resolve(song, "lossless")
        assertEquals(4, server.asked.size)
    }

    @Test fun addressesThatKeepFailingGoOfficial() = runBlocking {
        val server = Server(found("https://audio.test/1"), found("https://audio.test/2"), found("https://audio.test/3"))
        val source = cit(server)
        val repository = repository(source)
        for (number in 1..2) source.reportBroken(repository.resolvePlayback(song, "lossless")!!.url)
        assertEquals("https://official.test/a.flac", repository.resolvePlayback(song, "lossless")!!.url)
        assertEquals(2, server.asked.size)
    }

    @Test fun officialTakesOverWhenCitCannotBeUsed() = runBlocking {
        for ((answer, access) in listOf(
            refused(403, "cit_sponsor", "Cit 音源需要赞赏后使用") to CitAccess.SPONSOR,
            refused(401, "cit_login", "登录已失效，请重新登录") to CitAccess.LOGIN,
            refused(503, "cit_closed", "Cit 音源暂未开放") to CitAccess.CLOSED,
            refused(503, "cit_down", "账户中心暂时连不上，请稍后再试") to CitAccess.DOWN,
            reply(200, null) to CitAccess.CLOSED
        )) {
            val source = cit(Server(answer))
            val audio = repository(source).resolvePlayback(song, "lossless")!!
            assertEquals("https://official.test/a.flac", audio.url)
            assertEquals("lossless", audio.quality.id)
            assertEquals(access, source.state.value.access)
            assertFalse(source.state.value.note.isNullOrEmpty())
        }
        assertTrue(officialAsked.all { it.via == null })
    }

    @Test fun withoutLoginNothingIsSent() = runBlocking {
        token = ""
        val server = Server(found())
        assertEquals("https://official.test/a.flac", repository(cit(server)).resolvePlayback(song, "exhigh")!!.url)
        assertTrue(server.asked.isEmpty())
    }

    @Test fun bothFailingTellsWhatCitSaid() {
        val source = cit(Server(refused(404, "cit_none", "Cit 没有找到这首歌，换个来源试试")))
        val error = assertThrows(UnplayableSongException::class.java) {
            runBlocking { repository(source, works = false).resolvePlayback(song, "lossless") }
        }
        assertEquals("Cit 没有找到这首歌，换个来源试试", error.message)
    }

    @Test fun overTheLimitWaitsInsteadOfRetrying() {
        val server = Server(full, found())
        val source = cit(server)
        val repository = repository(source)
        repeat(3) {
            val error = assertThrows(CitBusyException::class.java) { runBlocking { repository.resolvePlayback(song, "lossless") } }
            assertEquals("现在用 Cit 的人太多，请 20 秒后再试", error.message)
        }
        assertEquals(1, server.asked.size)
        assertTrue("不能换成官方", officialAsked.isEmpty())
        now += 12_000
        assertEquals(8, source.state.value.waitSeconds(now))
        now += 9_000
        assertNull(source.busyText())
        assertEquals("https://audio.test/a.flac", runBlocking { repository.resolvePlayback(song, "lossless") }!!.url)
    }

    @Test fun downloadListsWithoutAskingAndRefusesOtherQualities() = runBlocking {
        val server = Server(found())
        val repository = repository(cit(server), works = false)
        assertEquals(listOf("hires", "flac", "320k", "192k", "128k"), repository.downloadable(song).map { it.id })
        assertTrue(server.asked.isEmpty())
        assertEquals("https://audio.test/a.flac", repository.resolveDownload(song, "lossless")!!.url)
        assertThrows(IOException::class.java) { runBlocking { repository.resolveDownload(song, "hires") } }
        assertEquals(2, server.asked.size)
    }

    @Test fun kugouUsesItsHashAndQualityNames() = runBlocking {
        val server = Server(found())
        val hash = "ab".repeat(16)
        cit(server).resolve(Song(9, "", "", source = "kugou", hash = hash, via = "cit"), "exhigh")
        assertEquals("""{"plat":"kg","id":"$hash","quality":"320k"}""", server.asked.single().third.toString())
        assertEquals(
            listOf("128k", "192k", "320k", "flac", "hires", "hires", "hires"),
            listOf("standard", "higher", "320", "flac", "high", "jymaster", "super").map(CitSource::serverQuality)
        )
    }

    @Test fun readsEveryState() = runBlocking {
        fun state(access: String) = reply(200, """{"code":0,"data":{"access":"$access","usage":{"used":3,"limit":50,"wait":0}}}""")
        for ((answer, access) in listOf(
            state("ok") to CitAccess.OK, state("closed") to CitAccess.CLOSED, state("sponsor") to CitAccess.SPONSOR,
            state("login") to CitAccess.LOGIN, reply(401, """{"code":401,"msg":"未登录"}""") to CitAccess.LOGIN,
            reply(200, null) to CitAccess.CLOSED, reply(404, null) to CitAccess.CLOSED, reply(502, null) to CitAccess.DOWN
        )) assertEquals(access, cit(Server(answer)).run { refresh(); state.value.access })
        val offline = cit(Server().apply { failure = IOException("x") })
        offline.refresh()
        assertEquals(CitAccess.DOWN, offline.state.value.access)
    }

    @Test fun theMarkIsKeptButTheSongIsTheSame() {
        val plain = song.copy(via = null)
        assertEquals(songKey(plain), songKey(song))
        val cloud = SyncCodec.encodeSongs(listOf(song, plain))
        assertEquals("cit", SyncCodec.decodeSongs(cloud).songs[0].via)
        assertFalse("官方的歌上传的内容和以前一样", "via" in (cloud[1] as JsonObject))
        assertEquals(song, Json.decodeFromString<Song>(Json.encodeToString(song)))
        assertEquals(listOf(song), CitSource.tag("cit:wy", listOf(plain)))
        assertEquals(listOf(plain), CitSource.tag("netease", listOf(plain)))
        assertEquals("kugou", CitSource.searchSource("cit:kg"))
    }

    private val qishui = """{"code":0,"data":{"songs":[
        {"id":"6817324313184569345","title":"起风了","artist":"买辣椒也用券","album":"","artwork":"https://img.test/a"},
        {"id":"","title":"没有编号"},{"id":"9","title":"只有歌名"}],"usage":{"used":7,"limit":50,"wait":0}}}"""

    @Test fun qishuiAndMiguAreSearchedThroughTheServer() = runBlocking {
        val server = Server(reply(200, qishui), found())
        val source = cit(server)
        val songs = source.search("cit:qs", "起风了")
        assertEquals("/cloud/cit/search", server.asked[0].second)
        assertEquals("""{"plat":"qs","keyword":"起风了"}""", server.asked[0].third.toString())
        assertEquals(listOf("起风了", "只有歌名"), songs.map { it.nm })
        assertEquals(7, source.state.value.used)
        val first = songs.first()
        assertEquals(listOf("animemusic-qishui", "qishui", "6817324313184569345", "cit"), listOf(first.source, first.providerSource, first.providerMediaId, first.via))
        assertEquals("云同步后还是这首", first.copy(albumId = ""), SyncCodec.decodeSongs(SyncCodec.encodeSongs(listOf(first))).songs.single().copy(albumId = ""))
        source.resolve(first, "lossless")
        assertEquals("""{"plat":"qs","id":"6817324313184569345","quality":"flac"}""", server.asked[1].third.toString())
        val migu = cit(Server(reply(200, qishui))).search("cit:mg", "x").first()
        assertEquals("animemusic-mg", migu.source)
        assertTrue(CitSource.ownSong(migu) && !CitSource.ownSong(song))
    }

    @Test fun searchSaysWhyItFailed() = runBlocking {
        for ((answer, text) in listOf(
            refused(503, "cit_day", "今天的 Cit 次数用完了，明天再来") to "今天的 Cit 次数用完了，明天再来",
            refused(403, "cit_sponsor", "Cit 音源需要赞赏后使用") to "Cit 音源需要赞赏后使用", reply(200, null) to "Cit 音源暂未开放"
        )) assertEquals(text, runCatching { cit(Server(answer)).search("cit:qs", "x") }.exceptionOrNull()?.message)
        val busy = cit(Server(full))
        assertTrue(runCatching { busy.search("cit:qs", "x") }.exceptionOrNull() is CitBusyException)
        token = ""
        val server = Server(reply(200, qishui))
        assertEquals("Cit 音源需要登录后使用", runCatching { cit(server).search("cit:qs", "x") }.exceptionOrNull()?.message)
        assertTrue(server.asked.isEmpty())
    }

    @Test fun whenTheDayIsUsedUpOfficialTakesOver() = runBlocking {
        val source = cit(Server(refused(503, "cit_day", "今天的 Cit 次数用完了，明天再来")))
        assertEquals("https://official.test/a.flac", repository(source).resolvePlayback(song, "lossless")!!.url)
        assertEquals("今天的 Cit 次数用完了，明天再来", source.state.value.note)
    }

    @Test fun lyricsAreOnlyBorrowedFromTheSameVersion() {
        fun same(title: String, artist: String, other: String, by: String) = SameSong.matches(title, artist, other, by)
        assertTrue(same("孤勇者(《英雄联盟：双城之战》动画剧集中文主题曲)", "陈奕迅", "孤勇者", "陈奕迅"))
        assertTrue(same("Shape of You", "Ed Sheeran", "shape of you", "Ed Sheeran / x"))
        assertFalse(same("起风了 (旧版)", "买辣椒也用券", "起风了", "买辣椒也用券"))
        assertFalse(same("起风了（Live）", "买辣椒也用券", "起风了", "买辣椒也用券"))
        assertFalse(same("起风了", "暖心姐", "起风了", "买辣椒也用券"))
        assertFalse(same("晴天", "周杰伦", "晴天娃娃", "周杰伦"))
        assertFalse(same("晴天", "", "晴天", "周杰伦"))
    }

    @Test fun theChosenSourceSurvivesRestart() {
        assertEquals("cit:qs", PluginState(selectedSource = "cit:qs").withUsableSource().selectedSource)
        assertEquals("cit:kg", PluginState(selectedSource = "cit:kg").withUsableSource().selectedSource)
        assertEquals("netease", PluginState(selectedSource = "cit:kw").withUsableSource().selectedSource)
    }
}
