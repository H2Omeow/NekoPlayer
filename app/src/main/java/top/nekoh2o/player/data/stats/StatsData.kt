package top.nekoh2o.player.data.stats

import java.util.Calendar
import java.util.TreeMap
import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import top.nekoh2o.player.data.model.Song

enum class StatKind(val prefix: String) { MUSIC("m:"), VIDEO("v:") }

/** 听过的歌或看过的视频，同一个月里只存一份。 */
@Serializable
data class StatItem(
    /** `m:` 开头是歌，`v:` 开头是视频。 */
    @SerialName("i") val key: String,
    @SerialName("n") val name: String,
    /** 歌手或 UP 主。 */
    @SerialName("a") val artist: String = "",
    @SerialName("b") val album: String = "",
    @SerialName("c") val cover: String = "",
    /** 音源；视频是 bilibili、mv 或 local。 */
    @SerialName("s") val source: String = "",
    /** 点一下要能接着放。 */
    @SerialName("g") val song: Song? = null
) {
    val kind: StatKind get() = if (key.startsWith(StatKind.VIDEO.prefix)) StatKind.VIDEO else StatKind.MUSIC
}

/** 某一天里某一首：放了多久（秒）、几遍、放完几遍。 */
class Tally(var seconds: Int = 0, var plays: Int = 0, var finished: Int = 0)

class StatDay {
    val items = HashMap<String, Tally>()
    private val hours = HashMap<StatKind, IntArray>()

    /** 一天 24 小时里各放了多少秒。 */
    fun hours(kind: StatKind): IntArray = hours.getOrPut(kind) { IntArray(24) }

    fun add(key: String, hour: Int, seconds: Int, plays: Int, finished: Int) {
        val tally = items.getOrPut(key) { Tally() }
        tally.seconds += seconds
        tally.plays += plays
        tally.finished += finished
        hours(if (key.startsWith(StatKind.VIDEO.prefix)) StatKind.VIDEO else StatKind.MUSIC)[hour.coerceIn(0, 23)] += seconds
    }
}

/** 读出来的一段记录；日期写成 20261227 这样的数。 */
class StatsData(val items: MutableMap<String, StatItem> = HashMap(), val days: TreeMap<Int, StatDay> = TreeMap()) {
    fun day(date: Int): StatDay = days[date] ?: StatDay().also { days[date] = it }
}

/** 日期的加减。不用 java.time，老安卓没有。 */
object StatDates {
    fun of(ms: Long): Int = of(Calendar.getInstance().apply { timeInMillis = ms })
    fun of(at: Calendar): Int = at.get(Calendar.YEAR) * 10000 + (at.get(Calendar.MONTH) + 1) * 100 + at.get(Calendar.DAY_OF_MONTH)

    /** 当天中午，躲开夏令时。 */
    fun calendar(date: Int): Calendar = Calendar.getInstance().apply {
        clear()
        set(date / 10000, date / 100 % 100 - 1, date % 100, 12, 0)
    }

    fun plus(date: Int, days: Int): Int = of(calendar(date).apply { add(Calendar.DAY_OF_MONTH, days) })
    fun plusMonths(date: Int, months: Int): Int = of(calendar(date).apply { add(Calendar.MONTH, months) })

    /** [from] 到 [to] 差几天。 */
    fun between(from: Int, to: Int): Int =
        Math.round((calendar(to).timeInMillis - calendar(from).timeInMillis) / 86_400_000.0).toInt()

    /** 星期一是 0。 */
    fun weekday(date: Int): Int = (calendar(date).get(Calendar.DAY_OF_WEEK) + 5) % 7
}
