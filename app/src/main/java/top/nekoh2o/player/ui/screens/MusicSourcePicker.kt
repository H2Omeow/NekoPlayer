package top.nekoh2o.player.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.LockClock
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.VolunteerActivism
import androidx.compose.material3.Button
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.repo.CitAccess
import top.nekoh2o.player.data.repo.CitState
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

private val official = listOf("netease", "kugou")

/** 经 Cit 取地址的来源。 */
internal fun citSources(): List<MusicSource> = listOf(
    MusicSource("cit:wy", tr("网易云音乐")), MusicSource("cit:kg", tr("酷狗音乐")),
    MusicSource("cit:qs", tr("汽水音乐")), MusicSource("cit:mg", tr("咪咕音乐"))
)

internal fun citName(source: String) = "Cit · " + citSources().firstOrNull { it.id == source }?.name.orEmpty()

internal fun isCit(source: String) = source.startsWith("cit:")

/** 现在选的来源，点开分三组选。 */
@Composable
internal fun SourceButton(sources: List<MusicSource>, selected: String, onClick: () -> Unit, modifier: Modifier = Modifier) {
    val name = if (isCit(selected)) citName(selected)
    else sources.firstOrNull { it.id == selected }?.name.orEmpty()
    Surface(
        onClick = onClick, modifier = modifier,
        shape = RoundedCornerShape(NekoRadius.control), color = MaterialTheme.colorScheme.surfaceContainerHigh
    ) {
        Row(
            Modifier.heightIn(min = 44.dp).padding(horizontal = NekoSpace.md),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)
        ) {
            val muted = MaterialTheme.colorScheme.onSurfaceVariant
            Icon(Icons.Filled.LibraryMusic, null, Modifier.size(18.dp), tint = muted)
            Text(tr("选择源"), style = MaterialTheme.typography.bodyMedium, color = muted)
            Text(
                name, Modifier.weight(1f, fill = false), style = MaterialTheme.typography.bodyMedium,
                fontWeight = FontWeight.SemiBold, maxLines = 1, overflow = TextOverflow.Ellipsis
            )
            Icon(Icons.Filled.ExpandMore, null, Modifier.size(20.dp), tint = muted)
        }
    }
}

@Composable
internal fun SourcePanel(
    sources: List<MusicSource>,
    selected: String,
    cit: CitState,
    onPick: (String) -> Unit,
    onManage: () -> Unit
) {
    val closed = cit.access == CitAccess.CLOSED
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState())
            .padding(start = NekoSpace.xl, end = NekoSpace.xl, bottom = NekoSpace.xl),
        verticalArrangement = Arrangement.spacedBy(NekoSpace.xl)
    ) {
        SourceGroup(tr("官方"), "", sources.filter { it.id in official }, selected, onPick)
        SourceGroup(tr("旧音源"), tr("可能不稳定"), sources.filter { it.id !in official }, selected, onPick) {
            TextButton(onClick = onManage, colors = NekoDefaults.textButtonColors()) { Text(tr("音源管理")) }
        }
        SourceGroup(
            "Cit",
            if (closed) tr("暂未开放") else listOfNotNull(
                tr("赞赏可用"),
                if (cit.limit > 0) tr("最近一分钟 {used} / {limit} 次", "used" to cit.used, "limit" to cit.limit) else null
            ).joinToString(" · "),
            citSources(), selected, onPick, enabled = !closed
        )
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SourceGroup(
    title: String,
    hint: String,
    items: List<MusicSource>,
    selected: String,
    onPick: (String) -> Unit,
    enabled: Boolean = true,
    extra: @Composable () -> Unit = {}
) = Column {
    FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        Text(title, style = MaterialTheme.typography.titleSmall)
        if (hint.isNotEmpty()) Text(
            hint, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
    FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        items.forEach { NekoChip(it.name, it.id == selected, { onPick(it.id) }, enabled = enabled) }
        extra()
    }
}

/** 选着 Cit 时挂在来源下面：全站次数用了多少，超了还要等几秒。 */
@Composable
internal fun CitUsage(cit: CitState, now: Long, modifier: Modifier = Modifier) {
    if (cit.limit <= 0) return
    val wait = cit.waitSeconds(now)
    val colors = MaterialTheme.colorScheme
    val tint = if (wait > 0) colors.error else colors.primary
    Column(modifier.widthIn(max = 440.dp), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        Text(
            if (wait > 0) tr("次数用完了，{count} 秒后再试", "count" to wait)
            else tr("全站最近一分钟取了 {used} / {limit} 次", "used" to cit.used, "limit" to cit.limit),
            style = MaterialTheme.typography.bodySmall,
            color = if (wait > 0) colors.error else colors.onSurfaceVariant
        )
        LinearProgressIndicator(
            progress = { (cit.used.toFloat() / cit.limit).coerceIn(0f, 1f) },
            modifier = Modifier.fillMaxWidth(), color = tint, trackColor = colors.surfaceContainerHighest,
            drawStopIndicator = {}
        )
        cit.note?.let {
            Text(
                tr("上一首走的是官方：{reason}", "reason" to it),
                style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant
            )
        }
    }
}

/** 现在用不了 Cit，要代替搜索结果说明原因。 */
internal fun citBlocked(access: CitAccess) = access != CitAccess.OK && access != CitAccess.UNKNOWN

@Composable
internal fun CitNotice(access: CitAccess, onLogin: () -> Unit, onSponsor: () -> Unit, onRetry: () -> Unit) = when (access) {
    CitAccess.LOGIN -> EmptyState(
        Icons.Filled.Person, tr("登录后才能用 Cit"), description = tr("Cit 音源只给赞赏过的账号用。")
    ) { Button(onClick = onLogin) { Text(tr("去登录")) } }
    CitAccess.SPONSOR -> EmptyState(
        Icons.Filled.VolunteerActivism, tr("赞赏后才能用 Cit"), description = tr("这个账号还没有赞赏，或者已经到期。")
    ) { Button(onClick = onSponsor) { Text(tr("去赞赏")) } }
    CitAccess.DOWN -> EmptyState(
        Icons.Filled.CloudOff, tr("暂时确认不了赞赏"), description = tr("服务器连不上，请稍后再试。")
    ) { Button(onClick = onRetry) { Text(tr("重试")) } }
    else -> EmptyState(Icons.Filled.LockClock, tr("Cit 音源暂未开放"), description = tr("先用别的来源吧。"))
}
