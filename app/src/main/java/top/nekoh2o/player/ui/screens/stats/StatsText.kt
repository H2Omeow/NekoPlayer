package top.nekoh2o.player.ui.screens.stats

import android.text.format.DateFormat
import java.text.SimpleDateFormat
import kotlin.math.abs
import kotlin.math.roundToInt
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.repo.AnimemusicRepository
import top.nekoh2o.player.data.stats.BarStep
import top.nekoh2o.player.data.stats.StatDates
import top.nekoh2o.player.data.stats.StatKind
import top.nekoh2o.player.data.stats.StatRange
import top.nekoh2o.player.data.stats.StatSpan
import top.nekoh2o.player.data.stats.StatsReport
import top.nekoh2o.player.i18n.NekoI18n
import top.nekoh2o.player.i18n.NekoI18n.tr

internal fun statTime(seconds: Int): String {
    val minutes = (seconds + 30) / 60
    return when {
        minutes < 1 -> if (seconds > 0) tr("不到 1 分钟") else tr("{count} 分钟", "count" to 0)
        minutes < 60 -> tr("{count} 分钟", "count" to minutes)
        minutes % 60 == 0 || minutes >= 6000 -> tr("{count} 小时", "count" to (minutes / 60.0).roundToInt())
        else -> tr("{hours} 小时 {minutes} 分", "hours" to minutes / 60, "minutes" to minutes % 60)
    }
}

/** 按 [fields]（如 yMMMM）写日期，顺序跟着语言走。 */
internal fun statDate(date: Int, fields: String): String {
    val locale = NekoI18n.currentLocale()
    // 单独写星期几时系统给的是 c，意思和 E 一样，只是 E 到处都认
    val pattern = DateFormat.getBestDateTimePattern(locale, fields).replace('c', 'E')
    return SimpleDateFormat(pattern, locale).format(StatDates.calendar(date).time)
}

internal fun spanLabel(span: StatSpan) = when (span) {
    StatSpan.WEEK -> tr("按周")
    StatSpan.MONTH -> tr("按月")
    StatSpan.YEAR -> tr("按年")
    StatSpan.ALL -> tr("全部")
}

internal fun rangeLabel(range: StatRange, today: Int): String = when (range.span) {
    StatSpan.WEEK -> if (today in range.from..range.to) tr("本周")
    else statDate(range.from, "MMMd") + " – " + statDate(range.to, "MMMd")
    StatSpan.MONTH -> statDate(range.from, "yMMMM")
    StatSpan.YEAR -> statDate(range.from, "y")
    StatSpan.ALL -> tr("全部")
}

internal fun barLabel(date: Int, step: BarStep) = when (step) {
    BarStep.DAY -> statDate(date, "MMMd")
    BarStep.MONTH -> statDate(date, "yMMM")
    BarStep.YEAR -> statDate(date, "y")
}

/** 柱子下面的字；放不下每个都写时返回空的。 */
internal fun barTick(report: StatsReport, index: Int): String {
    val date = report.bars[index].date
    return when {
        report.step == BarStep.YEAR -> (date / 10000).toString()
        report.step == BarStep.MONTH -> (date / 100 % 100).toString()
        report.range.span == StatSpan.WEEK -> statDate(date, "EEEEE")
        else -> (date % 100).let { if (it == 1 || it % 5 == 0) it.toString() else "" }
    }
}

/** 「晚上 11 点」。 */
internal fun hourLabel(hour: Int): String {
    val name = "hour" to if (hour > 12) hour - 12 else hour
    return when (hour) {
        in 0..5 -> if (hour == 0) tr("半夜 12 点") else tr("凌晨 {hour} 点", name)
        in 6..11 -> tr("上午 {hour} 点", name)
        12 -> tr("中午 12 点")
        in 13..17 -> tr("下午 {hour} 点", name)
        else -> tr("晚上 {hour} 点", name)
    }
}

/** 和上一段比的一句；没有可比的、差得很少是 null。 */
internal fun changeText(report: StatsReport): String? {
    val previous = report.previous ?: return null
    val gap = report.totals.seconds - previous.seconds
    if (abs(gap) < 60) return null
    val time = "time" to statTime(abs(gap))
    val more = gap > 0
    return when (report.range.span) {
        StatSpan.WEEK -> if (report.partial) {
            if (more) tr("比上周同期多了 {time}", time) else tr("比上周同期少了 {time}", time)
        } else if (more) tr("比前一周多了 {time}", time) else tr("比前一周少了 {time}", time)
        StatSpan.MONTH -> if (report.partial) {
            if (more) tr("比上个月同期多了 {time}", time) else tr("比上个月同期少了 {time}", time)
        } else if (more) tr("比前一个月多了 {time}", time) else tr("比前一个月少了 {time}", time)
        else -> if (report.partial) {
            if (more) tr("比去年同期多了 {time}", time) else tr("比去年同期少了 {time}", time)
        } else if (more) tr("比前一年多了 {time}", time) else tr("比前一年少了 {time}", time)
    }
}

/** 几句话的小结，最多四句。 */
internal fun summary(report: StatsReport): List<String> = buildList {
    val music = report.kind == StatKind.MUSIC
    report.peakHour?.let {
        val hour = "time" to hourLabel(it)
        add(if (music) tr("最常在{time}听歌", hour) else tr("最常在{time}看视频", hour))
    }
    report.topItems.firstOrNull()?.takeIf { it.plays >= 3 }?.let {
        add(
            if (music) tr("《{title}》放得最多，一共 {count} 遍", "title" to it.name, "count" to it.plays)
            else tr("《{title}》看得最久，用了 {time}", "title" to it.name, "time" to statTime(it.seconds))
        )
    }
    report.topArtists.firstOrNull()?.takeIf { report.totals.artists >= 3 }?.let {
        val share = (it.seconds * 100.0 / report.totals.seconds).roundToInt()
        if (share >= 20) add(
            if (music) tr("有 {percent}% 的时间在听 {name}", "percent" to share, "name" to it.name)
            else tr("有 {percent}% 的时间在看 {name}", "percent" to share, "name" to it.name)
        )
    }
    report.weekend?.let {
        if (it >= 1.4) add(if (music) tr("周末听得比平时多") else tr("周末看得比平时多"))
        else if (it <= 0.7) add(if (music) tr("周末反而听得少") else tr("周末反而看得少"))
    }
    report.busiest?.takeIf { report.totals.activeDays >= 3 }?.let {
        val params = arrayOf<Pair<String, Any?>>("date" to statDate(it.date, "MMMd"), "time" to statTime(it.seconds))
        add(if (music) tr("{date}听得最久，有 {time}", *params) else tr("{date}看得最久，有 {time}", *params))
    }
}.take(4)

internal fun sourceName(source: String): String = when (source) {
    "netease" -> tr("网易云")
    "kugou" -> tr("酷狗")
    "local" -> tr("本地文件")
    "bilibili" -> tr("B站")
    "mv" -> "MV"
    "" -> tr("其他")
    BiliMusic.SOURCE -> tr("B站")
    else -> if (source.startsWith("animemusic-")) AnimemusicRepository.label(source.removePrefix("animemusic-")) else source
}
