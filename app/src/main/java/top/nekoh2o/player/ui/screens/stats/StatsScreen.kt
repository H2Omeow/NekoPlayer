package top.nekoh2o.player.ui.screens.stats

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.text.DateFormat
import java.util.Date
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.nekoh2o.player.data.stats.BarStep
import top.nekoh2o.player.data.stats.StatDates
import top.nekoh2o.player.data.stats.StatItem
import top.nekoh2o.player.data.stats.StatKind
import top.nekoh2o.player.data.stats.StatRange
import top.nekoh2o.player.data.stats.StatRank
import top.nekoh2o.player.data.stats.StatSpan
import top.nekoh2o.player.data.stats.StatsCenter
import top.nekoh2o.player.data.stats.StatsReport
import top.nekoh2o.player.data.stats.statsReport
import top.nekoh2o.player.diagnostics.AppLog
import top.nekoh2o.player.i18n.NekoI18n
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.ChipRow
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.components.PageContentPadding
import top.nekoh2o.player.ui.components.SettingsSection
import top.nekoh2o.player.ui.components.SettingsSwitchTile
import top.nekoh2o.player.ui.components.SettingsTile
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 记录的来历，页面最下面如实说明。 */
data class StatsOrigin(val since: Long? = null, val songsBefore: Int = 0, val videosBefore: Int = 0, val recording: Boolean = true)

/** 听歌和看视频的统计。 */
@Composable
fun StatsScreen(onOpen: (List<StatItem>, Int) -> Unit, onBack: () -> Unit) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val recording by StatsCenter.enabled.collectAsState()
    var kind by rememberSaveable { mutableStateOf(StatKind.MUSIC) }
    var span by rememberSaveable { mutableStateOf(StatSpan.MONTH) }
    var back by rememberSaveable { mutableIntStateOf(0) }
    var report by remember { mutableStateOf<StatsReport?>(null) }
    var first by remember { mutableStateOf<Int?>(null) }
    var version by remember { mutableIntStateOf(0) }
    var clearing by remember { mutableStateOf(false) }
    val today = remember(version) { StatDates.of(System.currentTimeMillis()) }

    suspend fun load() {
        val (day, read) = StatsCenter.io {
            val oldest = first ?: read().days.keys.firstOrNull() ?: today
            val range = StatRange.of(span, back, today, oldest)
            val from = minOf(range.before(today)?.from ?: range.from, range.from)
            oldest to statsReport(read(from, range.to), kind, range, today)
        }
        first = day
        report = read
    }
    LaunchedEffect(kind, span, back, version) {
        load()
        // 网易云的歌单里不带专辑名，来看统计时才去问一次
        if (kind == StatKind.MUSIC && report?.let { StatsCenter.findAlbums(it) } == true) load()
    }

    StatsContent(
        report = report, today = today, kind = kind, span = span,
        canGoBack = first?.let { it < (report?.range?.from ?: 0) } == true,
        origin = remember(version, recording, report) {
            StatsOrigin(StatsCenter.store.since, StatsCenter.songsBefore, StatsCenter.videosBefore, recording)
        },
        onKind = { kind = it }, onSpan = { span = it; back = 0 },
        onShift = { back = (back + it).coerceAtLeast(0) },
        onOpen = onOpen, onRecording = StatsCenter::setEnabled, onClear = { clearing = true },
        onShare = { report?.let { scope.launch { shareStats(context, it, today) } } }, onBack = onBack
    )
    if (clearing) NekoAlertDialog(
        onDismissRequest = { clearing = false },
        title = { Text(tr("清空统计记录？")) },
        text = { Text(tr("这台手机上记下的听歌和看视频时长都会删掉，不能恢复。播放历史、收藏和歌单不受影响。")) },
        confirmButton = {
            TextButton(onClick = {
                clearing = false
                scope.launch {
                    StatsCenter.clear()
                    first = null
                    back = 0
                    version++
                }
            }) { Text(tr("清空"), color = MaterialTheme.colorScheme.error) }
        },
        dismissButton = { TextButton(onClick = { clearing = false }) { Text(tr("取消")) } }
    )
}

@Composable
fun StatsContent(
    report: StatsReport?, today: Int, kind: StatKind, span: StatSpan, canGoBack: Boolean, origin: StatsOrigin,
    onKind: (StatKind) -> Unit, onSpan: (StatSpan) -> Unit, onShift: (Int) -> Unit, onOpen: (List<StatItem>, Int) -> Unit,
    onRecording: (Boolean) -> Unit, onClear: () -> Unit, onShare: () -> Unit, onBack: () -> Unit
) {
    Column(Modifier.fillMaxSize()) {
        DetailTopBar(tr("统计"), onBack) {
            if (report?.empty == false) IconButton(onClick = onShare) { Icon(Icons.Outlined.Share, contentDescription = tr("分享")) }
        }
        BoxWithConstraints(Modifier.fillMaxSize()) {
            val wide = maxWidth >= 720.dp
            Column(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(PageContentPadding),
                verticalArrangement = Arrangement.spacedBy(NekoSpace.lg)
            ) {
                Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    NekoChip(tr("音乐"), kind == StatKind.MUSIC, { onKind(StatKind.MUSIC) })
                    NekoChip(tr("视频"), kind == StatKind.VIDEO, { onKind(StatKind.VIDEO) })
                    Spacer(Modifier.weight(1f))
                }
                RangePicker(report?.range, span, today, canGoBack, onSpan, onShift)
                when {
                    report == null -> Box(Modifier.fillMaxWidth().padding(NekoSpace.xxl), Alignment.Center) { CircularProgressIndicator() }
                    report.empty -> EmptyState(
                        Icons.Outlined.BarChart,
                        if (kind == StatKind.MUSIC) tr("这段时间没有听歌记录") else tr("这段时间没有看视频记录"),
                        description = if (origin.recording) tr("放上十几秒就会开始记，过一会儿再来看。") else tr("记录已经关掉了，在下面打开后才会开始记。")
                    )
                    else -> Report(report, wide, onOpen)
                }
                SettingsSection(title = tr("记录"), description = originText(origin)) {
                    SettingsSwitchTile(
                        tr("记录听歌和看视频"), origin.recording, onRecording, subtitle = tr("只存在这台手机上，不会上传")
                    )
                    SettingsTile(tr("清空统计记录"), destructive = true, onClick = onClear)
                }
            }
        }
    }
}

private fun originText(origin: StatsOrigin): String = buildList {
    origin.since?.let {
        add(tr("从 {date} 开始记录。", "date" to DateFormat.getDateInstance(DateFormat.LONG, NekoI18n.currentLocale()).format(Date(it))))
    }
    if (origin.songsBefore > 0) add(tr("更早听过的 {count} 首歌没有时间和时长，没有算进来。", "count" to origin.songsBefore))
    if (origin.videosBefore > 0) add(tr("更早看过的 {count} 个视频按看到的位置估算。", "count" to origin.videosBefore))
    add(tr("暂停和拖动不算时长，倍速按真实时间算。"))
}.joinToString("")

@Composable
private fun RangePicker(
    range: StatRange?, span: StatSpan, today: Int, canGoBack: Boolean, onSpan: (StatSpan) -> Unit, onShift: (Int) -> Unit
) = Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
    ChipRow(
        StatSpan.entries, span, ::spanLabel, onSpan, contentPadding = PaddingValues(0.dp)
    )
    if (range != null && range.span != StatSpan.ALL) Row(verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = { onShift(1) }, enabled = canGoBack) {
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, contentDescription = tr("往前"))
        }
        Text(
            rangeLabel(range, today), style = MaterialTheme.typography.titleMedium, textAlign = TextAlign.Center,
            modifier = Modifier.weight(1f)
        )
        IconButton(onClick = { onShift(-1) }, enabled = range.to < today) {
            Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = tr("往后"))
        }
    }
}

@Composable
private fun Report(report: StatsReport, wide: Boolean, onOpen: (List<StatItem>, Int) -> Unit) {
    val music = report.kind == StatKind.MUSIC
    Panel {
        Text(if (music) tr("一共听了") else tr("一共看了"), style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        Text(statTime(report.totals.seconds), style = MaterialTheme.typography.displaySmall, fontWeight = FontWeight.SemiBold)
        changeText(report)?.let { Text(it, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant) }
        val lines = summary(report)
        if (lines.isNotEmpty()) Column(Modifier.padding(top = NekoSpace.md), verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
            lines.forEach { Text(it, style = MaterialTheme.typography.bodyLarge) }
        }
    }
    Tiles(report, wide)
    TwoPanes(wide, {
        Panel(when (report.step) {
            BarStep.DAY -> tr("每天")
            BarStep.MONTH -> tr("每月")
            BarStep.YEAR -> tr("每年")
        }) {
            BarChart(
                report.bars.map { it.seconds }, { barTick(report, it) }, { barLabel(report.bars[it].date, report.step) },
                tr("时长的柱状图，一共 {time}", "time" to statTime(report.totals.seconds))
            )
        }
    }, {
        Panel(tr("一天里的什么时候")) {
            BarChart(
                report.hours, { if (it % 6 == 0) "$it:00" else "" }, ::hourLabel,
                tr("各个钟点的时长，最多的是{time}", "time" to hourLabel(report.peakHour ?: 0))
            )
        }
    })
    TwoPanes(wide, { Ranking(report, onOpen) }, { Sources(report) })
}

/** 宽屏左右两栏，窄屏上下排。 */
@Composable
private fun TwoPanes(wide: Boolean, first: @Composable () -> Unit, second: @Composable () -> Unit) {
    if (wide) Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.lg)) {
        Box(Modifier.weight(1f)) { first() }
        Box(Modifier.weight(1f)) { second() }
    } else {
        first()
        second()
    }
}

@Composable
private fun Panel(title: String? = null, content: @Composable () -> Unit) = Surface(
    shape = RoundedCornerShape(NekoRadius.card), color = MaterialTheme.colorScheme.surfaceContainerLow, modifier = Modifier.fillMaxWidth()
) {
    Column(Modifier.padding(NekoSpace.lg)) {
        if (title != null) Text(title, style = MaterialTheme.typography.titleMedium, modifier = Modifier.padding(bottom = NekoSpace.sm))
        content()
    }
}

@Composable
private fun Tiles(report: StatsReport, wide: Boolean) {
    val now = report.totals
    val old = report.previous
    val music = report.kind == StatKind.MUSIC
    fun gap(value: Int, before: Int?) = before?.let { value - it }?.takeIf { it != 0 }?.let { if (it > 0) "+$it" else "−${-it}" }
    val tiles = listOf(
        Triple(if (music) tr("歌曲") else tr("视频"), "${now.items}", gap(now.items, old?.items)),
        Triple(if (music) tr("歌手") else tr("UP 主"), "${now.artists}", gap(now.artists, old?.artists)),
        Triple(if (music) tr("听歌的天数") else tr("看视频的天数"), "${now.activeDays}", gap(now.activeDays, old?.activeDays)),
        Triple(tr("最长连续天数"), "${report.streak}", null),
        Triple(if (music) tr("听完率") else tr("看完率"), report.finishRate?.let(::percent) ?: "–", null),
        Triple(if (music) tr("平均每天听") else tr("平均每天看"), statTime(now.seconds / now.activeDays.coerceAtLeast(1)), null)
    )
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        tiles.chunked(if (wide) 6 else 2).forEach { row ->
            Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                row.forEach { (name, value, change) ->
                    Surface(
                        shape = RoundedCornerShape(NekoRadius.card), color = MaterialTheme.colorScheme.surfaceContainerLow,
                        modifier = Modifier.weight(1f)
                    ) {
                        Column(Modifier.padding(NekoSpace.md)) {
                            Text(
                                name, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1, overflow = TextOverflow.Ellipsis
                            )
                            Row(verticalAlignment = Alignment.Bottom) {
                                Text(value, style = MaterialTheme.typography.titleLarge, maxLines = 1, modifier = Modifier.weight(1f, fill = false))
                                if (change != null) Text(
                                    change, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.padding(start = NekoSpace.xs, bottom = 3.dp)
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

private enum class RankTab { ITEMS, ARTISTS, ALBUMS }

@Composable
private fun Ranking(report: StatsReport, onOpen: (List<StatItem>, Int) -> Unit) {
    val music = report.kind == StatKind.MUSIC
    var tab by rememberSaveable { mutableStateOf(RankTab.ITEMS) }
    var all by rememberSaveable(tab, report.range.from) { mutableStateOf(false) }
    val tabs = if (music && report.topAlbums.isNotEmpty()) RankTab.entries else listOf(RankTab.ITEMS, RankTab.ARTISTS)
    val shown = tab.takeIf { it in tabs } ?: RankTab.ITEMS
    val rows = when (shown) {
        RankTab.ITEMS -> report.topItems
        RankTab.ARTISTS -> report.topArtists
        RankTab.ALBUMS -> report.topAlbums
    }
    Panel(if (music) tr("听得最多") else tr("看得最多")) {
        ChipRow(tabs, shown, {
            when (it) {
                RankTab.ITEMS -> if (music) tr("歌曲") else tr("视频")
                RankTab.ARTISTS -> if (music) tr("歌手") else tr("UP 主")
                RankTab.ALBUMS -> tr("专辑")
            }
        }, { tab = it }, contentPadding = PaddingValues(0.dp))
        val most = rows.firstOrNull()?.seconds ?: 0
        val playable = rows.mapNotNull { it.item?.takeIf(::canOpen) }
        rows.take(if (all) rows.size else 5).forEachIndexed { index, rank ->
            RankRow(index + 1, rank, most, round = shown == RankTab.ARTISTS, onClick = playable.indexOf(rank.item).takeIf { it >= 0 }?.let { { onOpen(playable, it) } })
        }
        if (shown == RankTab.ALBUMS) Text(
            tr("有些歌查不到专辑，没有算进来。"), style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(top = NekoSpace.xs)
        )
        if (rows.size > 5) TextButton(onClick = { all = !all }) { Text(if (all) tr("收起") else tr("看更多")) }
    }
}

private fun canOpen(item: StatItem) = item.source != "mv"

@Composable
private fun RankRow(place: Int, rank: StatRank, most: Int, round: Boolean, onClick: (() -> Unit)?) = Row(
    Modifier.fillMaxWidth().clip(RoundedCornerShape(NekoRadius.control))
        .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier).padding(vertical = NekoSpace.sm),
    verticalAlignment = Alignment.CenterVertically
) {
    Text("$place", style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.width(24.dp))
    Artwork(rank.cover.ifBlank { null }, size = 44.dp, shape = if (round) CircleShape else RoundedCornerShape(NekoRadius.cover))
    Column(Modifier.weight(1f).padding(start = NekoSpace.md)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(rank.name, style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val detail = listOf(rank.detail, if (rank.plays > 0) tr("{count} 遍", "count" to rank.plays) else "").filter { it.isNotBlank() }.joinToString(" · ")
                Text(
                    detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis
                )
            }
            Text(statTime(rank.seconds), style = MaterialTheme.typography.bodySmall, modifier = Modifier.padding(start = NekoSpace.sm))
        }
        ShareBar(rank.seconds / most.coerceAtLeast(1).toFloat(), Modifier.padding(top = NekoSpace.xs))
    }
}

@Composable
private fun Sources(report: StatsReport) = Panel(tr("来源")) {
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.md)) {
        report.sources.take(8).forEach { (source, seconds) ->
            val part = seconds / report.totals.seconds.coerceAtLeast(1).toDouble()
            Column {
                Row {
                    Text(sourceName(source), style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                    Text("${percent(part)} · ${statTime(seconds)}", style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
                ShareBar(part.toFloat(), Modifier.padding(top = NekoSpace.xs))
            }
        }
    }
}

/** 画成图片，交给系统分享。 */
private suspend fun shareStats(context: Context, report: StatsReport, today: Int) {
    val made = withContext(Dispatchers.IO) { runCatching { StatsImage.save(context, report, today) } }
    val uri = made.getOrNull()
    if (uri == null) {
        AppLog.warn("stats", "图片没有做出来", made.exceptionOrNull())
        Toast.makeText(context, tr("图片没有做出来，请再试一次"), Toast.LENGTH_SHORT).show()
        return
    }
    val share = Intent(Intent.ACTION_SEND).setType("image/png")
        .putExtra(Intent.EXTRA_STREAM, uri).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    // 选分享到哪里的系统界面也要能看到图
    share.clipData = ClipData.newRawUri(null, uri)
    context.startActivity(Intent.createChooser(share, tr("分享统计")))
}
