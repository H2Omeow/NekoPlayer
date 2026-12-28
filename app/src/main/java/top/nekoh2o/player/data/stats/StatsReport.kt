package top.nekoh2o.player.data.stats

import kotlin.math.max
import kotlin.math.min

enum class StatSpan { WEEK, MONTH, YEAR, ALL }

/** 看哪一段，两头都算。 */
data class StatRange(val span: StatSpan, val from: Int, val to: Int) {
    companion object {
        /** [back] 是往前翻了几段；[first] 是最早有记录的那天，只有「全部」用得到。 */
        fun of(span: StatSpan, back: Int, today: Int, first: Int = today): StatRange = when (span) {
            StatSpan.WEEK -> StatDates.plus(today, -StatDates.weekday(today) - 7 * back).let { StatRange(span, it, StatDates.plus(it, 6)) }
            StatSpan.MONTH -> StatDates.plusMonths(today / 100 * 100 + 1, -back)
                .let { StatRange(span, it, StatDates.plus(StatDates.plusMonths(it, 1), -1)) }
            StatSpan.YEAR -> (today / 10000 - back).let { StatRange(span, it * 10000 + 101, it * 10000 + 1231) }
            StatSpan.ALL -> StatRange(span, min(first, today), today)
        }
    }

    /** 用来比较的上一段。这一段还没过完时，只和上一段的同样天数比；[today] 之后才开始的没有。 */
    fun before(today: Int): StatRange? {
        if (span == StatSpan.ALL) return null
        val previous = when (span) {
            StatSpan.WEEK -> StatRange(span, StatDates.plus(from, -7), StatDates.plus(from, -1))
            StatSpan.MONTH -> StatRange(span, StatDates.plusMonths(from, -1), StatDates.plus(from, -1))
            else -> StatRange(span, from - 10000, to - 10000)
        }
        if (today !in from..to || today == to) return previous
        return previous.copy(to = min(previous.to, StatDates.plus(previous.from, StatDates.between(from, today))))
    }
}

/** 柱状图的一根：[date] 是那天，按月、按年时是那个月、那年的第一天。 */
data class StatBar(val date: Int, val seconds: Int)

enum class BarStep { DAY, MONTH, YEAR }

/** 排行里的一项。歌手和专辑没有 [item] 可放，[cover] 用他们听得最多的那首的。 */
data class StatRank(val name: String, val detail: String, val cover: String, val seconds: Int, val plays: Int, val item: StatItem? = null)

/** 合计的几个数，两段之间拿来比。 */
data class StatTotals(
    val seconds: Int = 0, val plays: Int = 0, val finished: Int = 0, val items: Int = 0, val artists: Int = 0, val activeDays: Int = 0
)

data class StatsReport(
    val kind: StatKind,
    val range: StatRange,
    val totals: StatTotals,
    /** 上一段；没有可比的是 null。 */
    val previous: StatTotals?,
    /** 上一段只算了同样的天数。 */
    val partial: Boolean,
    val streak: Int,
    val bars: List<StatBar>,
    val step: BarStep,
    val hours: List<Int>,
    val topItems: List<StatRank>,
    val topArtists: List<StatRank>,
    val topAlbums: List<StatRank>,
    /** 音源和时长，多的在前。 */
    val sources: List<Pair<String, Int>>,
    val busiest: StatBar?,
    /** 周末平均每天是平时的几倍；天数太少看不出来是 null。 */
    val weekend: Double?
) {
    val empty get() = totals.seconds == 0
    /** 听完的占几成；一遍都没有是 null。 */
    val finishRate: Double? get() = if (totals.plays == 0) null else min(1.0, totals.finished / totals.plays.toDouble())
    /** 最常听的那个小时。 */
    val peakHour: Int? get() = hours.indices.maxByOrNull { hours[it] }?.takeIf { hours[it] > 0 }
}

/** 几个人合唱时每人都算。 */
fun splitArtists(text: String): List<String> =
    if (text == "AC/DC") listOf(text) else text.split('/', '、', ';', '；').map { it.trim() }.filter { it.isNotEmpty() }.distinct()

private const val TOP = 20

/** 从记录里算出一页统计。桌面端 stats_report.dart 是同一套算法，两边用同一份测试数据。 */
fun statsReport(data: StatsData, kind: StatKind, range: StatRange, today: Int): StatsReport {
    val until = min(range.to, today)
    val days = data.days.subMap(range.from, true, max(range.from, until), true)
    val merged = HashMap<String, Tally>()
    val hours = IntArray(24)
    val perDay = LinkedHashMap<Int, Int>()
    for ((date, day) in days) {
        var seconds = 0
        for ((key, tally) in day.items) {
            if (!key.startsWith(kind.prefix)) continue
            seconds += tally.seconds
            val sum = merged.getOrPut(key) { Tally() }
            sum.seconds += tally.seconds
            sum.plays += tally.plays
            sum.finished += tally.finished
        }
        if (seconds == 0) continue
        perDay[date] = seconds
        day.hours(kind).forEachIndexed { hour, value -> hours[hour] += value }
    }

    val artists = HashMap<String, Group>()
    val albums = HashMap<String, Group>()
    val sources = HashMap<String, Int>()
    // 时长一样时按编号排，每次打开顺序都一样
    val ranked = merged.entries.sortedWith(compareByDescending<Map.Entry<String, Tally>> { it.value.seconds }.thenBy { it.key })
    for ((key, tally) in ranked) {
        val item = data.items[key] ?: continue
        val names = splitArtists(item.artist)
        for (name in names) artists.getOrPut(name) { Group(name, "", item.cover) }.add(tally)
        if (item.album.isNotBlank()) {
            albums.getOrPut(item.album + "\n" + names.firstOrNull().orEmpty()) { Group(item.album, item.artist, item.cover) }.add(tally)
        }
        sources[item.source] = (sources[item.source] ?: 0) + tally.seconds
    }
    val before = range.before(today)
    val old = before?.let { totals(data, kind, it) }?.takeIf { it.seconds > 0 }
    val (step, bars) = bars(perDay, range, until)
    return StatsReport(
        kind = kind, range = range, totals = totals(data, kind, range.copy(to = max(range.from, until))),
        previous = old, partial = before != null && range.to > today && today >= range.from,
        streak = streak(perDay.keys), bars = bars, step = step, hours = hours.toList(),
        topItems = ranked.take(TOP).mapNotNull { (key, tally) ->
            data.items[key]?.let { StatRank(it.name, it.artist, it.cover, tally.seconds, tally.plays, it) }
        },
        topArtists = rank(artists), topAlbums = rank(albums),
        sources = sources.entries.sortedWith(compareByDescending<Map.Entry<String, Int>> { it.value }.thenBy { it.key }).map { it.key to it.value },
        busiest = perDay.entries.maxByOrNull { it.value }?.let { StatBar(it.key, it.value) },
        weekend = weekend(perDay, range.from, until)
    )
}

private class Group(val name: String, val detail: String, val cover: String) {
    var seconds = 0
    var plays = 0
    fun add(tally: Tally) {
        seconds += tally.seconds
        plays += tally.plays
    }
}

private fun rank(groups: Map<String, Group>) = groups.values
    .sortedWith(compareByDescending<Group> { it.seconds }.thenBy { it.name }).take(TOP)
    .map { StatRank(it.name, it.detail, it.cover, it.seconds, it.plays) }

private fun totals(data: StatsData, kind: StatKind, range: StatRange): StatTotals {
    var seconds = 0
    var plays = 0
    var finished = 0
    var active = 0
    val keys = HashSet<String>()
    for (day in data.days.subMap(range.from, true, range.to, true).values) {
        var any = false
        for ((key, tally) in day.items) {
            if (!key.startsWith(kind.prefix)) continue
            keys += key
            seconds += tally.seconds
            plays += tally.plays
            finished += tally.finished
            any = any || tally.seconds > 0
        }
        if (any) active++
    }
    val artists = keys.flatMapTo(HashSet()) { splitArtists(data.items[it]?.artist.orEmpty()) }
    return StatTotals(seconds, plays, finished, keys.size, artists.size, active)
}

/** 最长连着几天。 */
private fun streak(days: Collection<Int>): Int {
    var best = 0
    var run = 0
    var last = 0
    for (day in days) {
        run = if (last != 0 && StatDates.plus(last, 1) == day) run + 1 else 1
        best = max(best, run)
        last = day
    }
    return best
}

private fun bars(perDay: Map<Int, Int>, range: StatRange, until: Int): Pair<BarStep, List<StatBar>> {
    val byMonth = HashMap<Int, Int>()
    for ((day, seconds) in perDay) byMonth[day / 100] = (byMonth[day / 100] ?: 0) + seconds
    fun months(from: Int, to: Int): List<StatBar> {
        val out = ArrayList<StatBar>()
        var month = from / 100 * 100 + 1
        while (month <= to) {
            out += StatBar(month, byMonth[month / 100] ?: 0)
            month = StatDates.plusMonths(month, 1)
        }
        return out
    }
    return when (range.span) {
        StatSpan.WEEK, StatSpan.MONTH -> BarStep.DAY to (0..StatDates.between(range.from, range.to)).map {
            val day = StatDates.plus(range.from, it)
            StatBar(day, perDay[day] ?: 0)
        }
        StatSpan.YEAR -> BarStep.MONTH to months(range.from, range.to)
        StatSpan.ALL -> {
            val count = (until / 10000 - range.from / 10000) * 12 + until / 100 % 100 - range.from / 100 % 100 + 1
            if (count > 24) BarStep.YEAR to (range.from / 10000..until / 10000).map { year ->
                StatBar(year * 10000 + 101, byMonth.entries.sumOf { if (it.key / 100 == year) it.value else 0 })
            }
            // 刚用没几个月时补上前面的，不然只有孤零零一根
            else BarStep.MONTH to months(if (count < 6) StatDates.plusMonths(until / 100 * 100 + 1, -5) else range.from, until)
        }
    }
}

private fun weekend(perDay: Map<Int, Int>, from: Int, until: Int): Double? {
    val first = perDay.keys.firstOrNull() ?: return null
    val start = max(from, first)
    val length = StatDates.between(start, until) + 1
    if (length < 14) return null
    var free = 0
    var freeDays = 0
    var busy = 0
    for (index in 0 until length) {
        val day = StatDates.plus(start, index)
        val seconds = perDay[day] ?: 0
        if (StatDates.weekday(day) >= 5) {
            free += seconds
            freeDays++
        } else busy += seconds
    }
    val busyDays = length - freeDays
    if (busy == 0 || busyDays == 0 || freeDays == 0) return null
    return (free / freeDays.toDouble()) / (busy / busyDays.toDouble())
}
