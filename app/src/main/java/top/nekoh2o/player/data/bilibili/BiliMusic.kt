package top.nekoh2o.player.data.bilibili

import top.nekoh2o.player.data.model.Song

/**
 * 把 B 站视频当歌曲：歌单、收藏、播放队列里存的就是普通的 [Song]。
 *
 * [SOURCE] 沿用以前「B站」音源的标记，这样云同步和旧版本都认得；
 * 播放、下载和歌词都由本机直接找 B 站要，不经过聚合音源。
 */
object BiliMusic {
    const val SOURCE = "animemusic-bilibili"
    const val PROVIDER = "bilibili"

    fun isBili(song: Song): Boolean = song.source == SOURCE

    /** 歌曲编号：BV 号，第 2P 起是 `BV号_p2`。 */
    fun mediaId(bvid: String, page: Int): String = if (page <= 1) bvid else "${bvid}_p$page"

    /** 拆回 BV 号和第几 P；不是 B 站的编号时返回 null。 */
    fun parse(song: Song): Pair<String, Int>? {
        val raw = song.providerMediaId.ifBlank { song.hash }
        val match = Regex("""(BV[0-9A-Za-z]{10})(?:_p(\d{1,4}))?""").find(raw) ?: return null
        return match.groupValues[1] to (match.groupValues[2].toIntOrNull() ?: 1)
    }

    private fun song(bvid: String, page: Int, title: String, artist: String, cover: String): Song {
        val id = mediaId(bvid, page)
        return Song(
            id = stableId(id), nm = title, ar = artist, pc = cover.ifBlank { null },
            source = SOURCE, hash = id, albumId = "B站视频", providerSource = PROVIDER, providerMediaId = id
        )
    }

    /** 列表里的视频，只知道标题，按第 1P 处理。 */
    fun of(item: VideoItem): Song = song(item.bvid, 1, item.title, item.upName, item.cover)

    fun of(detail: VideoDetail, pageIndex: Int): Song {
        val page = detail.pages.getOrNull(pageIndex)
        val multiple = detail.pages.size > 1
        val title = if (multiple && !page?.part.isNullOrBlank()) "${page!!.part} - ${detail.item.title}" else detail.item.title
        return song(detail.item.bvid, page?.page ?: 1, title, detail.item.upName, detail.item.cover)
    }

    fun allPages(detail: VideoDetail): List<Song> =
        if (detail.pages.size <= 1) listOf(of(detail, 0)) else detail.pages.indices.map { of(detail, it) }

    /** 和旧音源搜出来的同一个视频用同一个编号，歌单里才不会出现两份。 */
    internal fun stableId(id: String): Long {
        val value = ("$PROVIDER:$id").hashCode().toLong()
        return if (value == 0L) 1L else value
    }
}
