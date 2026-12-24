package top.nekoh2o.player.ui.screens.cloud

import top.nekoh2o.player.data.cloud.CloudTasks
import androidx.compose.material.icons.outlined.Redeem
import androidx.compose.material.icons.outlined.PersonAdd
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.CheckCircle
import androidx.compose.material.icons.filled.Remove
import androidx.compose.material.icons.outlined.Bolt
import androidx.compose.material.icons.outlined.CalendarMonth
import androidx.compose.material.icons.outlined.FastForward
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.FilledTonalIconButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.cloud.CloudMeter
import top.nekoh2o.player.data.cloud.CloudState
import top.nekoh2o.player.data.cloud.cloudDate
import top.nekoh2o.player.data.cloud.cloudTime
import top.nekoh2o.player.data.cloud.formatBytes
import top.nekoh2o.player.data.cloud.formatLimit
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.SectionHeader
import top.nekoh2o.player.ui.components.StatusBadge
import top.nekoh2o.player.ui.theme.NekoSpace

@Composable
internal fun CloudCard(modifier: Modifier = Modifier, content: @Composable () -> Unit) {
    Card(
        modifier.fillMaxWidth(),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surfaceContainerLow)
    ) { content() }
}

/** 已用 / 上限 + 进度条。 */
@Composable
internal fun CloudMeterBar(label: String, meter: CloudMeter, onMeme: (String) -> Unit, modifier: Modifier = Modifier, note: String = "") {
    val colors = MaterialTheme.colorScheme
    Column(modifier) {
        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
            Text(label, style = MaterialTheme.typography.bodyMedium)
            MemeText(
                formatBytes(meter.used) + " / " + if (meter.limit > 0) formatLimit(meter.limit) else tr("不限"),
                onMeme,
                style = MaterialTheme.typography.bodyMedium.copy(fontWeight = FontWeight.SemiBold)
            )
        }
        LinearProgressIndicator(
            progress = { meter.fraction },
            modifier = Modifier.fillMaxWidth().padding(top = 6.dp).height(6.dp),
            color = if (meter.full) colors.error else colors.primary,
            drawStopIndicator = {}
        )
        if (note.isNotEmpty()) {
            Text(note, Modifier.padding(top = 4.dp), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
    }
}

private fun resetNote(meter: CloudMeter): String =
    if (meter.resetAt > 0) tr("{time} 恢复", "time" to cloudTime(meter.resetAt)) else tr("开始下载后计时")

@Composable
internal fun CloudQuotaContent(
    state: CloudState,
    busy: Boolean,
    onBorrow: () -> Unit,
    onUseCard: (String) -> Unit,
    onCheckIn: () -> Unit,
    onCopyInvite: () -> Unit,
    onEnterInvite: () -> Unit,
    onSponsor: () -> Unit,
    onMeme: (String) -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val tier = state.tier
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.md)) {
        CloudCard {
            Column(Modifier.padding(NekoSpace.lg), verticalArrangement = Arrangement.spacedBy(NekoSpace.md)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text(tr(tier.label), style = MaterialTheme.typography.titleLarge)
                        val size = formatBytes(state.available)
                        Text(
                            if (tier.free) tr("现在还能下载 {size}", "size" to size)
                            else tr("现在还能下载 {size} · {date} 到期", "size" to size, "date" to cloudDate(tier.expiresAt)),
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.onSurfaceVariant
                        )
                    }
                    OutlinedButton(onClick = onSponsor) { Text(if (tier.free) tr("提升额度") else tr("续期")) }
                }
                if (state.sitePaused) {
                    Text(tr("本站这个月的流量已用完，免费用户下月恢复。"), style = MaterialTheme.typography.bodyMedium, color = colors.error)
                }
                CloudMeterBar(tr("5 小时下载额度"), state.five, onMeme, note = resetNote(state.five))
                if (state.extra.limit > 0) {
                    CloudMeterBar(tr("预支的额度"), state.extra, onMeme, note = tr("没用完的部分会在 5 小时额度恢复时清空"))
                }
                CloudMeterBar(tr("每周下载额度"), state.week, onMeme, note = resetNote(state.week))
                CloudMeterBar(
                    tr("存储空间"), state.storage, onMeme,
                    note = if (state.fileLimit > 0) tr("{count} / {limit} 个文件", "count" to state.files, "limit" to state.fileLimit)
                    else tr("{count} 个文件，数量不限", "count" to state.files)
                )
            }
        }
        SectionHeader(tr("额度不够时"), Modifier.padding(top = NekoSpace.sm))
        CloudCard {
            Column {
                QuotaRow(
                    Icons.Outlined.FastForward, tr("预支 5 小时额度"),
                    if (state.borrowMax > 0) tr("从每周额度里提前拿，最多还能预支 {count} 份", "count" to state.borrowMax)
                    else tr("本周额度不够预支了"),
                    tr("预支"), !busy && state.borrowMax > 0, onBorrow
                )
                HorizontalDivider(Modifier.padding(horizontal = NekoSpace.lg))
                QuotaRow(
                    Icons.Outlined.Bolt, tr("5 小时重置卡 × {count}", "count" to state.fiveCards),
                    tr("立刻恢复全部 5 小时额度，可以攒着用"), tr("使用"), !busy && state.fiveCards > 0,
                    { onUseCard("five") }, gift = state.gifts.any { it.kind == "five" }
                )
                HorizontalDivider(Modifier.padding(horizontal = NekoSpace.lg))
                QuotaRow(
                    Icons.Outlined.CalendarMonth, tr("每周重置卡 × {count}", "count" to state.weekCards),
                    // 活动送的不算在「最多留 1 张」里
                    if (state.weekCards > 1) tr("立刻恢复全部每周额度") else tr("立刻恢复全部每周额度，最多留 1 张"),
                    tr("使用"), !busy && state.weekCards > 0,
                    { onUseCard("week") }, gift = state.gifts.any { it.kind == "week" }
                )
            }
        }
        DailyTasks(state.tasks, busy, onCheckIn)
        if (state.tasks.weekNeed > 0) WeeklyTasks(state.tasks, busy, onCopyInvite, onEnterInvite)
        Text(
            tr("上传不占下载额度。自己下载或打开网页链接下载，用下载者的额度；直接文件链接用分享者的额度。免费用户超过 180 天没登录会清理上传的文件，清理前 7 天会在消息里提醒，歌单、收藏和播放记录不受影响。"),
            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant
        )
    }
}

private fun taskIcon(done: Boolean): ImageVector = if (done) Icons.Filled.CheckCircle else Icons.Outlined.RadioButtonUnchecked

@Composable
private fun TaskDivider() = HorizontalDivider(Modifier.padding(horizontal = NekoSpace.lg))

@Composable
private fun TaskNote(text: String) =
    Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
private fun DailyTasks(tasks: CloudTasks, busy: Boolean, onCheckIn: () -> Unit) {
    fun status(done: Boolean) = if (done) tr("今天已完成") else tr("今天还没完成")
    SectionHeader(tr("每日任务"), Modifier.padding(top = NekoSpace.sm))
    CloudCard {
        Column {
            QuotaRow(
                taskIcon(tasks.checkedIn), tr("签到"), status(tasks.checkedIn),
                if (tasks.checkedIn) tr("已签到") else tr("签到"), !busy && !tasks.checkedIn, onCheckIn
            )
            if (tasks.listenNeed > 0) {
                TaskDivider()
                QuotaRow(
                    taskIcon(tasks.listened), tr("听歌 {minutes} 分钟", "minutes" to tasks.listenNeed / 60),
                    if (tasks.listened) tr("今天已完成") else tr("今天已听 {minutes} 分钟", "minutes" to tasks.listenSeconds / 60)
                )
            }
            TaskDivider()
            QuotaRow(taskIcon(tasks.transferred), tr("上传或下载 1 个文件"), status(tasks.transferred))
        }
    }
    if (tasks.weekNeed > 0) TaskNote(
        if (tasks.todayDone) tr("今天的 1 点已经拿到了。") else tr("三项里完成两项，今天就得 1 点。")
    )
}

@Composable
private fun WeeklyTasks(tasks: CloudTasks, busy: Boolean, onCopyInvite: () -> Unit, onEnterInvite: () -> Unit) {
    SectionHeader(tr("每周任务"), Modifier.padding(top = NekoSpace.sm))
    CloudCard {
        Column {
            QuotaRow(
                taskIcon(tasks.weekDone),
                if (tasks.ahead) tr("下周 {points} / {need} 点", "points" to tasks.points, "need" to tasks.weekNeed)
                else tr("本周 {points} / {need} 点", "points" to tasks.points, "need" to tasks.weekNeed),
                when {
                    tasks.weekDone -> tr("已完成，5 小时重置卡已送出")
                    tasks.ahead -> tr("本周靠邀请完成了，现在的点数算在下周")
                    else -> tr("满 {need} 点送 1 张 5 小时重置卡，{time} 截止", "need" to tasks.weekNeed, "time" to cloudTime(tasks.weekEndsAt))
                }
            )
            TaskDivider()
            QuotaRow(
                Icons.Outlined.CalendarMonth, tr("累计完成 {count} / {need} 周", "count" to tasks.weeks, "need" to tasks.weeksNeed),
                tr("每满 {need} 周送 1 张每周重置卡，中间断了也接着算", "need" to tasks.weeksNeed)
            )
            TaskDivider()
            QuotaRow(
                Icons.Outlined.PersonAdd, tr("邀请新用户"),
                when {
                    tasks.waiting > 0 -> tr("已邀请 {count} 人，{waiting} 人排队等下一周生效", "count" to tasks.invited, "waiting" to tasks.waiting)
                    tasks.invited > 0 -> tr("已邀请 {count} 人", "count" to tasks.invited)
                    else -> tr("我的邀请码：{code}", "code" to tasks.inviteCode)
                },
                tr("复制邀请码"), tasks.inviteCode.isNotEmpty(), onCopyInvite
            )
            if (tasks.canEnterInvite) {
                TaskDivider()
                QuotaRow(Icons.Outlined.Redeem, tr("填写邀请码"), tr("注册 14 天内可以填一次，帮朋友完成任务"), tr("填写"), !busy, onEnterInvite)
            }
            TaskDivider()
            QuotaRow(taskIcon(tasks.hidden), "???", if (tasks.hidden) tr("已完成") else "???")
        }
    }
    TaskNote(tr("新用户绑定森空岛并填了你的邀请码，你当天和当周的任务就直接完成，进入下一周。每周最多生效一次，多邀请的人会排队。"))
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun QuotaRow(
    icon: ImageVector,
    title: String,
    subtitle: String,
    action: String? = null,
    enabled: Boolean = true,
    onClick: () -> Unit = {},
    gift: Boolean = false
) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = NekoSpace.lg, vertical = NekoSpace.md),
        horizontalArrangement = Arrangement.spacedBy(NekoSpace.md),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(icon, contentDescription = null, Modifier.size(22.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        Column(Modifier.weight(1f)) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Text(title, Modifier.align(Alignment.CenterVertically), style = MaterialTheme.typography.bodyLarge)
                if (gift) StatusBadge(tr("新年礼物"), MaterialTheme.colorScheme.primary, Modifier.align(Alignment.CenterVertically))
            }
            Text(subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (action != null) FilledTonalButton(onClick = onClick, enabled = enabled) { Text(action) }
    }
}

/** 选预支几份，并写清楚代价。 */
@Composable
internal fun CloudBorrowDialog(state: CloudState, now: Long = System.currentTimeMillis(), onDismiss: () -> Unit, onConfirm: (Int) -> Unit) {
    var count by remember { mutableIntStateOf(1) }
    val hour = 3_600_000L
    val five = (state.five.resetAt.takeIf { it > 0 } ?: (now + 5 * hour)) + count * state.borrowHours * hour
    val week = (state.week.resetAt.takeIf { it > 0 } ?: (now + 168 * hour)) + count * state.borrowDays * 24 * hour
    val bytes = formatLimit(count * state.borrowBytes)
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("预支 5 小时额度")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Row(
                    Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(NekoSpace.xl, Alignment.CenterHorizontally),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    FilledTonalIconButton(onClick = { count-- }, enabled = count > 1) { Icon(Icons.Filled.Remove, tr("减少")) }
                    Text(tr("{count} 份", "count" to count), style = MaterialTheme.typography.headlineSmall)
                    FilledTonalIconButton(onClick = { count++ }, enabled = count < state.borrowMax) { Icon(Icons.Filled.Add, tr("增加")) }
                }
                listOf(
                    tr("马上多出") to bytes,
                    tr("每周额度扣掉") to bytes,
                    tr("5 小时额度推迟到") to cloudTime(five),
                    tr("每周额度推迟到") to cloudTime(week)
                ).forEach { (label, value) ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        Text(label)
                        Text(value, fontWeight = FontWeight.SemiBold)
                    }
                }
                Text(
                    tr("每份让 5 小时额度晚 {hours} 小时恢复、每周额度晚 {days} 天恢复。预支后不能撤销。", "hours" to state.borrowHours, "days" to state.borrowDays),
                    style = MaterialTheme.typography.bodySmall
                )
            }
        },
        confirmButton = { TextButton(onClick = { onConfirm(count) }) { Text(tr("确认预支")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}
