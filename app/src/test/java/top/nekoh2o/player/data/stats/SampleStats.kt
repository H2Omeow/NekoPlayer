package top.nekoh2o.player.data.stats

import top.nekoh2o.player.data.model.Song

/** 几个月的假记录，截图用。 */
object SampleStats {
    fun data(songs: List<Song>): StatsData {
        val data = StatsData()
        val music = songs.distinctBy { it.id }.mapIndexed { index, song -> StatsCenter.song(song).copy(album = if (index % 3 == 0) "" else "专辑 ${index / 4 + 1}") }
        val videos = (0 until 12).map { StatsCenter.video("BV$it", "第 $it 期：把旧电脑改成家里的影音中心", "UP 主 ${it % 4}", "") }
        (music + videos).forEach { data.items[it.key] = it }
        var day = 20260920
        var seed = 7
        fun next(limit: Int): Int { seed = (seed * 1103515245 + 12345) and 0x7fffffff; return (seed shr 8) % limit }
        while (day <= 20261218) {
            if (next(8) != 0) repeat(4 + next(14)) {
                val item = music[next(music.size) * next(100) / 100]
                val done = next(10) < 7
                data.day(day).add(item.key, (18 + next(9)) % 24, if (done) 200 + next(90) else 30 + next(90), 1, if (done) 1 else 0)
            }
            if (next(3) == 0) repeat(1 + next(4)) {
                data.day(day).add(videos[next(videos.size)].key, 12 + next(12), 200 + next(1200), 1, next(2))
            }
            day = StatDates.plus(day, 1)
        }
        return data
    }
}
