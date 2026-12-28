package top.nekoh2o.player.ui.screens.storage

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.cloud.formatBytes
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.storage.StorageKeeper
import top.nekoh2o.player.data.storage.StorageKind
import top.nekoh2o.player.data.storage.StorageState
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.DetailPage
import top.nekoh2o.player.ui.components.InlineNotice
import top.nekoh2o.player.ui.components.SettingsSection
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 存储管理页里要交给主界面做的事。 */
class StorageActions(
    val cacheEnabled: Boolean,
    val onCacheEnabled: (Boolean) -> Unit,
    val play: (Song) -> Unit,
    val useWallpaper: (String) -> Unit
)

/** 存储管理：一共占了多少、哪一类占得多。点进去看单项和设置自动清理。 */
@Composable
fun StorageScreen(keeper: StorageKeeper, actions: StorageActions, onBack: () -> Unit) {
    var open by rememberSaveable { mutableStateOf<StorageKind?>(null) }
    val state by keeper.state.collectAsState()
    LaunchedEffect(keeper) { keeper.refresh() }
    BackHandler { if (open != null) open = null else onBack() }
    val kind = open
    if (kind == null) StorageHome(keeper, state, onOpen = { open = it }, onBack = onBack)
    else StorageKindScreen(keeper, state, kind, actions) { open = null }
}

private fun summary(state: StorageState, kind: StorageKind): String {
    if (kind in state.failed) return tr("没能读出来")
    val items = state.items[kind] ?: return tr("正在统计…")
    return when (kind) {
        StorageKind.APP -> tr("软件和你存的数据")
        StorageKind.ACCOUNT -> items.joinToString(tr("、")) { it.title }.ifEmpty { tr("没有登录") }
        else -> tr("{count} 项", "count" to items.size) + " · " + ruleLabel(state.rule(kind))
    }
}

@Composable
private fun StorageHome(keeper: StorageKeeper, state: StorageState, onOpen: (StorageKind) -> Unit, onBack: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    DetailPage(tr("存储管理"), onBack) {
        StorageNotice(keeper, state)
        Surface(
            shape = RoundedCornerShape(NekoRadius.card),
            color = colors.surfaceContainerLow,
            modifier = Modifier.fillMaxWidth()
        ) {
            Column(Modifier.padding(NekoSpace.lg)) {
                Text(tr("一共占用"), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant)
                Text(formatBytes(state.total), style = MaterialTheme.typography.headlineLarge)
                StorageBar(keeper.kinds.associateWith(state::size), Modifier.padding(top = NekoSpace.md))
                if (keeper.kinds.any { it !in state.items && it !in state.failed }) Text(
                    tr("正在统计…"),
                    style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                    modifier = Modifier.padding(top = NekoSpace.sm)
                )
            }
        }
        SettingsSection {
            keeper.kinds.forEach { kind ->
                Row(
                    Modifier.fillMaxWidth().clickable(role = Role.Button) { onOpen(kind) }
                        .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.md),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
                ) {
                    Box(Modifier.size(12.dp).background(kind.color, CircleShape))
                    Column(Modifier.weight(1f)) {
                        Text(kindLabel(kind), style = MaterialTheme.typography.bodyLarge)
                        Text(
                            summary(state, kind), maxLines = 2, overflow = TextOverflow.Ellipsis,
                            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                            modifier = Modifier.padding(top = 2.dp)
                        )
                    }
                    if (kind in state.items) Text(
                        formatBytes(state.size(kind)), style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant
                    )
                    Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, contentDescription = null, tint = colors.onSurfaceVariant)
                }
            }
        }
    }
}

/** 各类各占多少的分段条；名字和数字在下面的列表里，读屏不用念它。 */
@Composable
private fun StorageBar(sizes: Map<StorageKind, Long>, modifier: Modifier = Modifier) {
    val shown = sizes.filterValues { it > 0 }
    val total = shown.values.sum()
    BoxWithConstraints(
        modifier.fillMaxWidth().height(8.dp).clip(CircleShape).clearAndSetSemantics {}
            .then(if (shown.isEmpty()) Modifier.background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.08f)) else Modifier)
    ) {
        // 再小的一段也留一个点，不然看不出有这一类
        val least = 3.dp
        val room = (maxWidth - 2.dp * (shown.size - 1) - least * shown.size).coerceAtLeast(0.dp)
        Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
            shown.forEach { (kind, size) ->
                Box(Modifier.width(least + room * (size.toFloat() / total)).height(8.dp).background(kind.color))
            }
        }
    }
}

/** 存储管理自己的记录读坏了时的提示。 */
@Composable
internal fun StorageNotice(keeper: StorageKeeper, state: StorageState) {
    if (state.readable) return
    val scope = rememberCoroutineScope()
    InlineNotice(tr("自动清理的设置读不出来，已经停下，不会自动删东西。"), error = true) {
        TextButton({ scope.launch { keeper.restart() } }, colors = NekoDefaults.textButtonColors()) { Text(tr("重新开始")) }
    }
}
