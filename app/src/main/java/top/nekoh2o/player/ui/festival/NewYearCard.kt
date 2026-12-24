package top.nekoh2o.player.ui.festival

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.compose.animation.animateContentSize
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.State
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.layout.FirstBaseline
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import top.nekoh2o.player.data.festival.FestivalTime
import top.nekoh2o.player.data.festival.FestivalZone
import top.nekoh2o.player.data.festival.NewYear
import top.nekoh2o.player.data.festival.NewYearMoment
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace
import kotlin.math.roundToInt

/** 卡片上不用每秒变的部分；跳秒时只重画数字。 */
private data class Face(
    val year: Int,
    val arrived: Boolean,
    val lastMinute: Boolean,
    /** 12 月 31 日。 */
    val lastDay: Boolean,
    /** 当地日期，如 2027-01-01。 */
    val date: String,
    val days: Int,
    val line: String
) {
    constructor(moment: NewYearMoment) : this(
        moment.year, moment.arrived, moment.lastMinute, moment.month == 12 && moment.day == 31, moment.date,
        moment.days, moment.line()
    )
}

private val NewYearMoment.lastMinute get() = secondsLeft in 1..60

/** 倒计时下面那句话，每天换一句。 */
internal fun NewYearMoment.line(): String = when {
    lastMinute -> tr("一起数")
    secondsLeft in 1..3_600 -> tr("快到了，先把歌点好")
    month == 12 && day == 31 -> tr("今年的最后一天，想用哪首歌收尾？")
    month == 12 -> when (day % 4) {
        0 -> tr("把今年循环最多的那首，再听一遍吧")
        1 -> tr("旧年的最后几天，慢慢听")
        2 -> tr("今年喜欢过的歌，明年也还在这里")
        else -> tr("列一张跨年歌单吧，零点前正好放完")
    }
    day == 1 -> tr("新一年的第一首歌，想听什么？")
    day == 2 -> tr("愿今年常有好歌作伴")
    else -> tr("假期最后一天，也要好好听歌")
}

/** 主页最上面的跨年倒计时，点开可以改按哪里的时间数。 */
@Composable
fun NewYearCard(
    time: FestivalTime,
    /** 被别的页面挡住时传 false，不再跳秒。 */
    running: Boolean,
    /** 问一次这一年的烟花放过没有，没放过返回 true。 */
    celebrate: (year: Int) -> Boolean,
    extras: NewYearExtras,
    modifier: Modifier = Modifier
) {
    val moment = rememberMoment(time, running)
    val current by remember(moment) { derivedStateOf { moment.value?.let(::Face) } }
    val face = current ?: return
    val colors = MaterialTheme.colorScheme
    val context = LocalContext.current

    // 零点那一刻在整个屏幕上放过了，这里就不再放；之后才打开应用的，在这里放一次
    var fireworks by remember { mutableStateOf(false) }
    LaunchedEffect(face.arrived, face.year) {
        if (face.arrived) fireworks = celebrate(face.year) && !savesPower(context)
    }

    Surface(
        modifier.fillMaxWidth().clip(RoundedCornerShape(NekoRadius.artwork))
            .clickable(onClickLabel = tr("倒计时按哪里的时间"), role = Role.Button) { extras.onOpen(NewYearPage.TIME) },
        shape = RoundedCornerShape(NekoRadius.artwork),
        color = colors.primaryContainer,
        contentColor = colors.onPrimaryContainer
    ) {
        Box {
            Lanterns(Modifier.align(Alignment.TopEnd).padding(end = NekoSpace.lg))
            if (face.lastMinute) Column(
                Modifier.fillMaxWidth().padding(NekoSpace.lg),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Text(tr("距离 {year} 年还有", "year" to face.year), style = MaterialTheme.typography.titleSmall)
                ClockText(
                    { moment.value?.secondsLeft?.toString().orEmpty() }, "60",
                    MaterialTheme.typography.displaySmall.copy(fontSize = 72.sp, lineHeight = 84.sp, color = colors.primary)
                )
                Text(face.line, style = MaterialTheme.typography.bodyMedium)
            } else Column(
                Modifier.fillMaxWidth().animateContentSize().padding(NekoSpace.lg),
                verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)
            ) {
                if (face.arrived) Text(
                    tr("{year} 年，新年快乐", "year" to face.year),
                    style = MaterialTheme.typography.headlineSmall, color = colors.primary,
                    modifier = Modifier.padding(end = LanternsWidth)
                ) else {
                    Text(
                        tr("距离 {year} 年还有", "year" to face.year),
                        style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(end = LanternsWidth)
                    )
                    Row {
                        if (face.days > 0) Text(
                            tr("{count} 天", "count" to face.days),
                            style = MaterialTheme.typography.headlineSmall, color = colors.primary,
                            modifier = Modifier.alignByBaseline().padding(end = NekoSpace.sm)
                        )
                        // 读屏只念到分钟，不跟着跳秒
                        val spoken by remember(moment) { derivedStateOf { moment.value?.clock.orEmpty().dropLast(3) } }
                        ClockText(
                            { moment.value?.clock.orEmpty() }, "00:00:00",
                            MaterialTheme.typography.displaySmall.copy(color = colors.primary),
                            Modifier.alignByBaseline().semantics { contentDescription = spoken }
                        )
                    }
                }
                Text(face.line, style = MaterialTheme.typography.bodyMedium)
                Row(
                    Modifier.padding(top = NekoSpace.xs),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(NekoSpace.xs)
                ) {
                    Icon(Icons.Outlined.Schedule, contentDescription = null, modifier = Modifier.size(14.dp))
                    Text(
                        time.label(), style = MaterialTheme.typography.labelMedium,
                        maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f)
                    )
                    if (!face.arrived && !extras.hasPlan(face.lastDay)) PickSongButton(extras)
                }
                if (face.arrived) NewYearActions(extras, face.date)
                else if (extras.hasPlan(face.lastDay)) MidnightRow(face.year, extras)
            }
            if (fireworks) Fireworks(CardShow, Modifier.matchParentSize()) { fireworks = false }
        }
    }
}

/** 卡片角上写按哪里的时间数，如「本机时间 · UTC+8」。 */
private fun FestivalTime.label(): String {
    val offset = offset()
    val city = zone.toIntOrNull()?.let { chosen -> FestivalZone.all.firstOrNull { it.first == chosen } }
    return listOfNotNull(
        if (fromDevice) tr("本机时间") else null,
        city?.let { tr(it.second) },
        FestivalZone.label(offset)
    ).joinToString(" · ")
}

/** 对齐整秒跳一次；看不见、应用在后台时停下。 */
@Composable
private fun rememberMoment(time: FestivalTime, running: Boolean): State<NewYearMoment?> {
    val lifecycle = LocalLifecycleOwner.current.lifecycle
    val moment = remember(time) { mutableStateOf(time.moment()) }
    LaunchedEffect(time, running, lifecycle) {
        if (running) lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                val local = time.local()
                moment.value = NewYear.at(local)
                delay(NewYear.untilTick(local))
            }
        }
    }
    return moment
}

/**
 * 会跳动的数字。每个数字占一样宽，跳秒时不会左右抖；[text] 只在画的时候读，所以变了也不用重新排版。
 */
@Composable
private fun ClockText(text: () -> String, longest: String, style: TextStyle, modifier: Modifier = Modifier) {
    val measurer = rememberTextMeasurer(cacheSize = 0)
    val density = LocalDensity.current
    val glyphs = remember(measurer, style, density) {
        "0123456789:".associateWith { measurer.measure(it.toString(), style, density = density) }
    }
    val digit = remember(glyphs) { glyphs.filterKeys { it != ':' }.values.maxOf { it.size.width } }
    fun width(char: Char) = if (char == ':') glyphs.getValue(char).size.width else digit
    val width = longest.sumOf(::width)
    val sample = glyphs.getValue('0')
    Layout(
        content = {},
        modifier = modifier.drawBehind {
            val now = text()
            var x = (width - now.sumOf(::width)) / 2f
            for (char in now) {
                val glyph = glyphs.getValue(char)
                drawText(glyph, topLeft = Offset(x + (width(char) - glyph.size.width) / 2f, 0f))
                x += width(char)
            }
        }
    ) { _, _ -> layout(width, sample.size.height, mapOf(FirstBaseline to sample.firstBaseline.roundToInt())) {} }
}
