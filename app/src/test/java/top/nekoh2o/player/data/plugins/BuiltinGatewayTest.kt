package top.nekoh2o.player.data.plugins

import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.*
import org.junit.Assert.*
import org.junit.Test
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.ui.screens.musicSources

/** 内置音源的服务停了之后：默认关着，歌改问官方，歌自己记的东西不动。 */
class BuiltinGatewayTest {
    private val json = Json { ignoreUnknownKeys = true; encodeDefaults = true }
    private fun builtin(platform: String) = MusicPlugin("animemusic-$platform", BUILTIN_SUBSCRIPTION, platform, "", "animemusic/1",
        buildJsonObject { put("platform", platform) })
    private val builtins = listOf("kg", "kw", "wy", "bilibili").map(::builtin)
    private fun turnedOn(state: PluginState) = state.copy(subscriptions = state.subscriptions.map { it.copy(enabled = true) })
    private fun song(platform: String, id: String) = Song(7, "歌", "人", "cover", "animemusic-$platform", id, albumAudioId = 9,
        providerSource = platform, providerMediaId = id)
    private val hash = "0123456789ABCDEF0123456789abcdef"

    @Test fun oldStateIsTurnedOffOnceThenFollowsTheUser() {
        val old = """{"subscriptions":[{"id":"mine","name":"我的","location":"https://a.test/x.json"},
            {"id":"$BUILTIN_SUBSCRIPTION","name":"内置","location":"","builtIn":true,"enabled":true}],"selectedSource":"animemusic-kg"}"""
        val first = json.decodeFromString<PluginState>(old).withBuiltins(builtins).withUsableSource()
        assertTrue(first.gatewayOff)
        assertFalse(first.subscriptions.single { it.builtIn }.enabled)
        assertTrue("用户自己加的不动", first.subscriptions.single { !it.builtIn }.enabled)
        assertEquals("netease", first.selectedSource)

        val reopened = json.decodeFromString<PluginState>(json.encodeToString(turnedOn(first).copy(selectedSource = "animemusic-kg")))
            .withBuiltins(builtins).withUsableSource()
        assertTrue("用户自己又打开的听用户的", reopened.subscriptions.single { it.builtIn }.enabled)
        assertEquals("animemusic-kg", reopened.selectedSource)
    }

    @Test fun freshInstallStartsWithItOff() {
        val state = PluginState().withBuiltins(builtins)
        assertFalse(state.subscriptions.single().enabled)
        assertEquals(4, state.plugins.size)
        assertEquals(state, state.withBuiltins(builtins))
    }

    @Test fun biliIsAlwaysThereAndOnlyOnce() {
        val off = PluginState().withBuiltins(builtins)
        val official = listOf("netease", "kugou", BiliMusic.SOURCE)
        assertEquals(official, musicSources(off).map { it.id })
        assertEquals(official + listOf("animemusic-kg", "animemusic-kw", "animemusic-wy"), musicSources(turnedOn(off)).map { it.id })
        assertEquals(BiliMusic.SOURCE, off.copy(selectedSource = BiliMusic.SOURCE).withUsableSource().selectedSource)
    }

    @Test fun neteaseAndKugouSongsGoToTheOfficialSide() {
        val netease = reachableSong(song("wy", "186016"), emptyList())
        assertEquals("netease" to 186016L, netease.source to netease.id)
        val kugou = reachableSong(song("kg", hash), emptyList())
        assertEquals(listOf("kugou", hash, 9L), listOf(kugou.source, kugou.hash, kugou.albumAudioId))
        // 早先存的歌没有单独记编号
        assertEquals(186016L, reachableSong(song("wy", "186016").copy(providerMediaId = ""), emptyList()).id)
    }

    @Test fun othersStayAsTheyAre() {
        for (item in listOf(song("kg", "not-a-hash"), song("wy", "abc"), song("kw", "123"), song("bilibili", "BV1xx411c7mD"),
            Song(1, "歌", "人"), Song(1, "歌", "人", source = "plugin-abc:kg", hash = hash)))
            assertSame(item, reachableSong(item, emptyList()))
        // 用户自己又打开了，照旧走它
        val on = PluginStore.sources(turnedOn(PluginState().withBuiltins(builtins)))
        val gateway = song("wy", "186016")
        assertSame(gateway, reachableSong(gateway, on))
    }

    @Test fun lxSongsCarryTheFieldsScriptsNeed() {
        fun source(platform: String) = PluginSource("plugin-lx:$platform", "", MusicPlugin("plugin-lx", "s", "", "", "lx", JsonObject(emptyMap())), platform)
        val netease = LxAdapter.lxSong(source("wy"), Song(186016, "晴天", "周杰伦", "https://p.test/a.jpg"))!!
        assertEquals("plugin-lx:wy", netease.source)
        netease.rawPluginItem().let {
            assertEquals(listOf("186016", "186016", "晴天", "周杰伦", "wy"), listOf("songmid", "songId", "name", "singer", "source").map { k -> it.string(k) })
        }
        val kugou = LxAdapter.lxSong(source("kg"), Song(55, "晴天", "周杰伦", source = "kugou", hash = hash, albumId = "966846", albumAudioId = 55))!!
        assertEquals(hash, kugou.hash)
        assertEquals("wy 和 kg 的平台要记下来", "kg", kugou.providerSource)
        kugou.rawPluginItem().let {
            assertEquals(listOf(hash, "966846", "55"), listOf("hash", "albumId", "songmid").map { k -> it.string(k) })
        }
    }
}
