package top.nekoh2o.player.data.bilibili

import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.AnimemusicRepository
import top.nekoh2o.player.data.repo.MusicRepository
import top.nekoh2o.player.lyric.LyricAligner
import top.nekoh2o.player.lyric.SubtitleCue
import top.nekoh2o.player.lyric.subtitleLyrics

/** 自动找到的歌词；[aligned] 表示时间已经按视频对过。 */
data class FoundLyrics(val lines: List<LyricLine>, val aligned: Boolean)

/**
 * 给 B 站视频找歌词：歌名用 B 站识别出的背景音乐，认不出时看标题，到网易云取歌词，
 * 再用 B 站自动生成的字幕把时间对到这个视频上。
 *
 * 字幕也能直接当歌词用：时间一定对得上这个视频，只是自动生成的字可能听错。
 */
class BiliLyrics(
    private val api: BiliClient = BiliClient(),
    private val searchSongs: suspend (String) -> List<Song> = { MusicRepository().search(it, 0, 10) },
    private val lyricOf: suspend (Long) -> List<LyricLine> = { MusicRepository().lyric(it) }
) {
    /** 直接用视频的字幕当歌词；没有字幕时是空的，连不上时抛出原因。 */
    suspend fun subtitles(song: Song): List<LyricLine> {
        val place = locate(song) ?: return emptyList()
        var failure: Throwable? = null
        for (track in api.subtitles(place.bvid, place.aid, place.cid)) {
            attempt { subtitleLyrics(api.subtitleCues(track)) }
                .onSuccess { if (it.isNotEmpty()) return it }
                .onFailure { failure = failure ?: it }
        }
        // 一份取不到就换下一份；全都没有时，没取到的不能说成没有
        failure?.let { throw it }
        return emptyList()
    }

    suspend fun find(song: Song): FoundLyrics = coroutineScope {
        val startedAt = System.currentTimeMillis()
        val place = orNull { locate(song) }
        val cues = async { place?.let { orNull { cuesOf(it) } }.orEmpty() }
        val music = place?.let { orNull { api.backgroundMusic(song.hash, it.aid, it.cid) } }
        val title = BiliAudio.songTitle(song.nm)
        // 合集里一个视频好几首歌，识别出的背景音乐不一定是这一 P 的
        val known = music?.takeIf { place.single || AnimemusicRepository.titleScore(it.title, title) >= 0.5 }

        val candidates = ranked(known, title)
        var plain = emptyList<LyricLine>()
        var best: LyricAligner.Fit? = null
        for (candidate in candidates) {
            val lines = orNull { lyricOf(candidate.id) }.orEmpty()
            if (lines.isEmpty()) continue
            if (plain.isEmpty()) plain = lines
            val tracks = cues.await()
            if (tracks.isEmpty()) break
            for (track in tracks) {
                val fit = LyricAligner.align(lines, track) ?: continue
                if (fit.score > (best?.score ?: 0.0)) best = fit
            }
            if (best?.excellent == true || System.currentTimeMillis() - startedAt > SEARCH_BUDGET_MS) break
        }
        cues.cancel()
        best?.let { FoundLyrics(it.lines, aligned = true) } ?: FoundLyrics(plain, aligned = false)
    }

    /** 用来对时间的字幕：最好的三份，取不到的跳过。 */
    private suspend fun cuesOf(place: Place): List<List<SubtitleCue>> = coroutineScope {
        api.subtitles(place.bvid, place.aid, place.cid).take(3)
            .map { async { attempt { api.subtitleCues(it) }.getOrDefault(emptyList()) } }
            .awaitAll().filter { it.isNotEmpty() }
    }

    private class Place(val bvid: String, val aid: Long, val cid: Long, val single: Boolean)

    private suspend fun locate(song: Song): Place? {
        val (bvid, page) = BiliMusic.parse(song) ?: return null
        val detail = api.view(bvid)
        val cid = detail.pages.firstOrNull { it.page == page }?.cid ?: return null
        return Place(bvid, detail.item.aid, cid, detail.pages.size <= 1)
    }

    private suspend fun ranked(known: BackgroundMusic?, title: String): List<Song> {
        val found = LinkedHashMap<Long, Pair<Song, Double>>()
        suspend fun look(keyword: String, name: String, artist: String) {
            if (name.isBlank()) return
            for (song in searchSongs(keyword.take(80))) {
                val score = AnimemusicRepository.titleScore(name, song.nm)
                if (score < 0.5) continue
                val same = artist.isNotBlank() && AnimemusicRepository.titleScore(artist, song.ar) >= 0.8
                val total = score + if (same) 0.5 else 0.0
                if (total > (found[song.id]?.second ?: 0.0)) found[song.id] = song to total
            }
        }
        if (known != null) orNull { look("${known.title} ${known.artist}".trim(), known.title, known.artist) }
        if (found.isEmpty()) look(title, title, "")
        return found.values.sortedByDescending { it.second }.map { it.first }.take(MAX_CANDIDATES)
    }

    private suspend fun <T> orNull(action: suspend () -> T): T? = attempt(action).getOrNull()

    private companion object {
        const val MAX_CANDIDATES = 4
        const val SEARCH_BUDGET_MS = 9_000L
    }
}

internal data class BackgroundMusic(val title: String, val artist: String)

/** B 站识别出的背景音乐；没认出来是 null。 */
internal suspend fun BiliClient.backgroundMusic(mediaId: String, aid: Long, cid: Long): BackgroundMusic? {
    val bvid = mediaId.substringBefore("_p")
    val params = linkedMapOf("aid" to aid.toString(), "bvid" to bvid, "cid" to cid.toString())
    val info = data("https://api.bilibili.com/x/player/wbi/v2?${signed(params)}").at("bgm_info")
    val id = info.text("music_id").takeIf { it.matches(Regex("[A-Za-z0-9]{1,40}")) } ?: return null
    val detail = data("https://api.bilibili.com/x/copyright-music-publicity/bgm/detail?music_id=$id")
    return BackgroundMusic(detail.text("music_title"), detail.text("origin_artist")).takeIf { it.title.isNotBlank() }
}
