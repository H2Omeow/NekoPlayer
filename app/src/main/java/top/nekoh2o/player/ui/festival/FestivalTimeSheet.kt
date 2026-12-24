package top.nekoh2o.player.ui.festival

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.RadioButton
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.festival.FestivalTime
import top.nekoh2o.player.data.festival.FestivalZone
import top.nekoh2o.player.ui.components.NekoBottomSheet
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.theme.NekoSpace
import kotlin.math.abs

/** 倒计时按哪里的时间数。改了马上生效，也会记住。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun FestivalTimeSheet(
    time: FestivalTime,
    useNetwork: Boolean,
    onUseNetwork: (Boolean) -> Unit,
    onZone: (String) -> Unit,
    onDismiss: () -> Unit
) {
    NekoBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) { FestivalTimeContent(time, useNetwork, onUseNetwork, onZone) }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun FestivalTimeContent(
    time: FestivalTime,
    useNetwork: Boolean,
    onUseNetwork: (Boolean) -> Unit,
    onZone: (String) -> Unit
) {
    val chosen = time.zone.toIntOrNull()
    Column(Modifier.fillMaxWidth().padding(bottom = NekoSpace.lg)) {
        Column(Modifier.padding(horizontal = NekoSpace.xl)) {
            Text(tr("倒计时按哪里的时间"), style = MaterialTheme.typography.titleLarge)
            Group(tr("时间来源"))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                NekoChip(tr("网络时间"), useNetwork, { onUseNetwork(true) })
                NekoChip(tr("本机时间"), !useNetwork, { onUseNetwork(false) })
            }
            if (useNetwork && time.fromDevice) Text(
                tr("还没连上网络时间，先按本机时间走。"),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant
            )
            Group(tr("时区"))
            FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                val auto = FestivalZone.label(time.offset(FestivalZone.AUTO))
                val device = FestivalZone.label(time.offset(FestivalZone.DEVICE))
                NekoChip(tr("自动") + " · $auto", time.zone == FestivalZone.AUTO, { onZone(FestivalZone.AUTO) })
                NekoChip(tr("跟随本机") + " · $device", time.zone == FestivalZone.DEVICE, { onZone(FestivalZone.DEVICE) })
                NekoChip(tr("手动选"), chosen != null, {
                    // 从现在用的时区开始选
                    val now = time.offset()
                    if (chosen == null) onZone(FestivalZone.all.minBy { abs(it.first - now) }.first.toString())
                })
            }
        }
        if (chosen != null) {
            val at = FestivalZone.all.indexOfFirst { it.first == chosen }
            HorizontalDivider(Modifier.padding(top = NekoSpace.sm), color = MaterialTheme.colorScheme.outlineVariant)
            LazyColumn(
                Modifier.fillMaxWidth().heightIn(max = 360.dp),
                state = rememberLazyListState((at - 2).coerceAtLeast(0)),
                contentPadding = PaddingValues(vertical = NekoSpace.sm)
            ) {
                items(FestivalZone.all, key = { it.first }) { (minutes, city) ->
                    ZoneRow(tr(city), FestivalZone.label(minutes), minutes == chosen) { onZone(minutes.toString()) }
                }
            }
        }
    }
}

@Composable
private fun Group(title: String) = Text(
    title,
    style = MaterialTheme.typography.labelLarge,
    color = MaterialTheme.colorScheme.onSurfaceVariant,
    modifier = Modifier.padding(top = NekoSpace.lg)
)

@Composable
private fun ZoneRow(city: String, offset: String, selected: Boolean, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().selectable(selected, role = Role.RadioButton, onClick = onClick)
            .padding(horizontal = NekoSpace.xl, vertical = NekoSpace.md),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
    ) {
        RadioButton(selected = selected, onClick = null)
        Text(city, style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f))
        Text(offset, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}
