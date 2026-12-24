package top.nekoh2o.player.data.plugins

import top.nekoh2o.player.i18n.NekoI18n.tr

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.withTimeoutOrNull
import top.nekoh2o.player.PlayerApp
import top.nekoh2o.player.data.bilibili.BiliAudio
import top.nekoh2o.player.data.bilibili.BiliClient
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.AudioQuality
import top.nekoh2o.player.data.repo.BiliSongLyrics
import top.nekoh2o.player.data.repo.ResolvedAudio
import top.nekoh2o.player.playback.UnplayableSongException
import java.io.IOException

/** 超时按普通的失败抛出去；直接用 withTimeout 会被当成「任务取消了」，界面一直转圈。 */
private suspend fun <T> within(ms: Long, block: suspend CoroutineScope.() -> T): T =
    (withTimeoutOrNull(ms) { listOf(block()) } ?: throw IOException(tr("音源没有及时响应，请稍后再试"))).first()

class PluginMusicRepository {
    /** B 站的歌不走插件：插件关了也能放，音频、歌词都由本机直接取。 */
    private val bili by lazy { BiliAudio() }

    private suspend fun source(id: String): PluginSource {
        PluginStore.awaitReady()
        return PluginStore.source(id) ?: throw IOException(tr("音源已关闭或删除，请在音源管理中检查"))
    }

    private fun adapter(source: PluginSource): PluginAdapter = when (source.plugin.format) {
        "animemusic/1" -> AnimemusicAdapter()
        "lx" -> LxAdapter(PlayerApp.instance)
        else -> CommonJsAdapter(PlayerApp.instance)
    }

    suspend fun search(id: String, keyword: String, page: Int): PluginSearchPage = within(20_000) {
        if (id == BiliMusic.SOURCE) {
            val found = BiliClient().search(keyword, page = page)
            return@within PluginSearchPage(found.items.map(BiliMusic::of), found.hasMore && found.items.isNotEmpty())
        }
        val source = source(id)
        adapter(source).search(source, keyword, page)
    }

    private suspend fun source(song: Song): PluginSource {
        PluginStore.awaitReady()
        // 再试也没用，放列表时直接换下一首
        if (isBuiltinSong(song) && PluginStore.source(song.source) == null)
            throw UnplayableSongException(tr("内置音源的服务已经停了，这首歌暂时放不了。可以换个来源搜一下。"))
        return source(song.source)
    }

    suspend fun qualities(song: Song): List<AudioQuality> {
        if (BiliMusic.isBili(song)) return bili.qualities(song)
        val source = source(song)
        return adapter(source).qualities(source, song)
    }

    suspend fun resolve(song: Song, quality: AudioQuality): ResolvedAudio? = within(20_000) {
        if (BiliMusic.isBili(song)) return@within bili.resolve(song, quality)
        val source = source(song)
        adapter(source).resolve(source, song, quality)
    }

    suspend fun lyric(song: Song): List<LyricLine> = within(30_000) {
        if (BiliMusic.isBili(song)) return@within BiliSongLyrics().load(song).lines
        val source = source(song)
        adapter(source).lyric(source, song)
    }

    suspend fun preferred(song: Song, preference: String): String {
        if (BiliMusic.isBili(song)) return bili.preferred(song, preference)
        val source = source(song)
        if (source.plugin.format == "musicfree") return when (preference) {
            "standard", "higher" -> "low"
            "exhigh" -> "standard"
            "lossless" -> "high"
            "hires" -> "super"
            else -> preference
        }
        val choices = adapter(source).qualities(source, song)
        return choices.firstOrNull { qualityKey(it.id) == qualityKey(preference) }?.id ?: preference
    }
}
