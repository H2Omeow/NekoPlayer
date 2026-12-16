package top.nekoh2o.player.data.bilibili

import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CancellationException
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.plugins.GatewayPlaybackHeaders
import top.nekoh2o.player.data.repo.AnimemusicRepository
import top.nekoh2o.player.data.repo.AudioQuality
import top.nekoh2o.player.data.repo.MusicRepository
import top.nekoh2o.player.data.repo.ResolvedAudio
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 一条音轨和它的全部地址（主地址在前）。 */
internal data class BiliTrack(val quality: AudioQuality, val urls: List<String>)

/**
 * B 站视频的声音，全部由本机直接找 B 站要。
 *
 * 【不要】改成走聚合音源：那个接口不稳定，也不能当失败后的备用。
 */
class BiliAudio(
    private val api: BiliClient = BiliClient(),
    /** 只有找歌词时才用得到。 */
    private val searchSongs: suspend (String) -> List<Song> = { MusicRepository().search(it, 0, 10) },
    private val lyricOf: suspend (Long) -> List<LyricLine> = { MusicRepository().lyric(it) }
) {
    suspend fun qualities(song: Song): List<AudioQuality> = tracks(song).map { it.quality }

    /** [qualities] 里最接近用户偏好的那档：不超过偏好的最高一档，都超过就取最低的。 */
    suspend fun preferred(song: Song, preference: String): String {
        val wanted = when (preference) {
            "standard" -> 0
            "higher", "exhigh" -> 1
            else -> Int.MAX_VALUE
        }
        val choices = qualities(song)
        return (choices.filter { it.rank <= wanted }.maxByOrNull { it.rank } ?: choices.minBy { it.rank }).id
    }

    suspend fun resolve(song: Song, quality: AudioQuality): ResolvedAudio {
        val track = tracks(song).let { all -> all.firstOrNull { it.quality.id == quality.id } ?: all.first() }
        val url = track.urls.firstOrNull { reachable(it) } ?: run {
            // 地址可能过期了，重新取一次再试
            recent.remove(BiliMusic.parse(song))
            tracks(song).firstOrNull { it.quality.id == track.quality.id }?.urls?.firstOrNull { reachable(it) }
        }
        return ResolvedAudio(
            track.quality, url ?: throw IOException(tr("B 站的音频服务器暂时连不上，请稍后重试")),
            GatewayPlaybackHeaders.forPlatform("bilibili")
        )
    }

    private suspend fun reachable(url: String): Boolean = try {
        api.probe(url)
    } catch (e: CancellationException) {
        throw e
    } catch (_: IOException) {
        false
    }

    private suspend fun tracks(song: Song): List<BiliTrack> {
        val key = BiliMusic.parse(song) ?: throw IOException(tr("这首歌缺少 B 站视频编号"))
        recent[key]?.takeIf { System.currentTimeMillis() - it.first < FRESH_MS }?.let { return it.second }
        val found = try {
            val (bvid, page) = key
            val pages = api.view(bvid).pages
            // UP 主删掉过分 P 时，编号可能已经对不上
            val cid = (pages.firstOrNull { it.page == page } ?: throw IOException(tr("这个分 P 已经不在了"))).cid
            api.audioTracks(bvid, cid)
        } catch (e: BiliHttpException) {
            throw IOException(reason(e), e)
        }
        if (found.isEmpty()) throw IOException(tr("这个视频没有可以播放的声音"))
        recent[key] = System.currentTimeMillis() to found
        return found
    }

    private fun reason(e: BiliHttpException): String = when (e.code) {
        -404, 62002, 62004, 62012 -> tr("视频已失效")
        -101, -403, 10403 -> tr("需要登录 B 站账号才能播放")
        -352, -412, 412, -799 -> tr("B 站暂时限制了访问，登录后再试")
        else -> e.message.ifBlank { tr("B 站返回错误 {code}", "code" to e.code) }
    }

    // ==================== 歌词 ====================

    /** 用网易云按标题找歌词；找不到像的就当没有。 */
    suspend fun lyric(song: Song): List<LyricLine> {
        val title = songTitle(song.nm)
        if (title.isBlank()) return emptyList()
        val match = searchSongs(title)
            .map { it to AnimemusicRepository.titleScore(title, it.nm) }
            .maxByOrNull { it.second }
            ?.takeIf { it.second >= 0.5 } ?: return emptyList()
        return lyricOf(match.first.id)
    }

    companion object {
        private const val FRESH_MS = 30 * 60_000L
        /** 最近取到的音轨，探测和播放共用，免得同一首歌反复请求。 */
        private val recent = ConcurrentHashMap<Pair<String, Int>, Pair<Long, List<BiliTrack>>>()

        internal fun clearRecent() = recent.clear()

        /** 视频标题里的歌名：有书名号取里面的，否则去掉【】和括号里的修饰。 */
        internal fun songTitle(title: String): String {
            Regex("《([^》]+)》").find(title)?.let { return it.groupValues[1].trim() }
            val plain = title
                .replace(Regex("""【[^】]*】|\[[^]]*]|（[^）]*）|\([^)]*\)"""), " ")
                .replace(Regex("""(?i)\b(official|music video|mv|4k|1080p|60fps|hi-?res|lyrics?|live)\b|官方|完整版|无损|动态歌词|歌词版"""), " ")
                .replace(Regex("""\s+"""), " ").trim()
            return plain.ifBlank { title.trim() }
        }
    }
}

/** DASH 音轨从好到差；没有 DASH 时用 MP4 整段的声音。 */
internal suspend fun BiliClient.audioTracks(bvid: String, cid: Long): List<BiliTrack> {
    suspend fun play(fnval: String) = data(
        "https://api.bilibili.com/x/player/wbi/playurl?" + signed(
            linkedMapOf("bvid" to bvid, "cid" to cid.toString(), "qn" to "80", "fnval" to fnval, "fnver" to "0", "fourk" to "1")
        )
    )
    val dash = play("4048")
    val streams = dash.list("dash", "audio") + listOfNotNull(dash.at("dash", "flac", "audio") as? JsonObject)
    val tracks = streams.mapNotNull { stream ->
        val quality = when (stream.int("id")) {
            30251 -> AudioQuality("hires", "Hi-Res", 3)
            30280 -> AudioQuality("192k", tr("较高 192k"), 1)
            30232 -> AudioQuality("128k", tr("标准 128k"), 0)
            30216 -> AudioQuality("64k", tr("流畅 64k"), -1)
            else -> return@mapNotNull null
        }
        BiliTrack(quality, addresses(stream, "base_url", "baseUrl", "backup_url", "backupUrl"))
    }.filter { it.urls.isNotEmpty() }.distinctBy { it.quality.id }.sortedByDescending { it.quality.rank }
    if (tracks.isNotEmpty()) return tracks
    val whole = play("1").list("durl").firstOrNull() ?: return emptyList()
    return listOf(BiliTrack(AudioQuality("128k", tr("标准 128k"), 0), addresses(whole, "url", "url", "backup_url", "backupUrl")))
        .filter { it.urls.isNotEmpty() }
}

private fun addresses(node: JsonElement, snake: String, camel: String, backup: String, backupCamel: String): List<String> =
    (listOf(node.text(snake).ifBlank { node.text(camel) }) +
        node.list(backup).ifEmpty { node.list(backupCamel) }.map { it.text() })
        .filter { it.startsWith("http") }.distinct()
