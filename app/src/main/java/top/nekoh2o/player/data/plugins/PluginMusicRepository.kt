package top.nekoh2o.player.data.plugins

import top.nekoh2o.player.i18n.NekoI18n.tr

import kotlinx.coroutines.withTimeout
import top.nekoh2o.player.PlayerApp
import top.nekoh2o.player.data.bilibili.BiliAudio
import top.nekoh2o.player.data.bilibili.BiliClient
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.AudioQuality
import top.nekoh2o.player.data.repo.BiliSongLyrics
import top.nekoh2o.player.data.repo.ResolvedAudio
import java.io.IOException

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

    suspend fun search(id: String, keyword: String, page: Int): PluginSearchPage = withTimeout(20_000) {
        val source = source(id)
        if (id == BiliMusic.SOURCE) {
            val found = BiliClient().search(keyword, page = page)
            return@withTimeout PluginSearchPage(found.items.map(BiliMusic::of), found.hasMore && found.items.isNotEmpty())
        }
        adapter(source).search(source, keyword, page)
    }

    suspend fun qualities(song: Song): List<AudioQuality> {
        if (BiliMusic.isBili(song)) return bili.qualities(song)
        val source = source(song.source)
        return adapter(source).qualities(source, song)
    }

    suspend fun resolve(song: Song, quality: AudioQuality): ResolvedAudio? = withTimeout(20_000) {
        if (BiliMusic.isBili(song)) return@withTimeout bili.resolve(song, quality)
        val source = source(song.source)
        adapter(source).resolve(source, song, quality)
    }

    suspend fun lyric(song: Song): List<LyricLine> = withTimeout(30_000) {
        if (BiliMusic.isBili(song)) return@withTimeout BiliSongLyrics().load(song).lines
        val source = source(song.source)
        adapter(source).lyric(source, song)
    }

    suspend fun preferred(song: Song, preference: String): String {
        if (BiliMusic.isBili(song)) return bili.preferred(song, preference)
        val source = source(song.source)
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
