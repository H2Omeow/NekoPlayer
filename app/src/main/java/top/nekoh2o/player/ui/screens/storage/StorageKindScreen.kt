package top.nekoh2o.player.ui.screens.storage

import android.widget.Toast
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Sort
import androidx.compose.material.icons.filled.CheckBox
import androidx.compose.material.icons.filled.CheckBoxOutlineBlank
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.outlined.DataUsage
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.PushPin
import androidx.compose.material.icons.outlined.SwapVert
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import java.io.File
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.cloud.formatBytes
import top.nekoh2o.player.data.repo.DeviceFiles
import top.nekoh2o.player.data.storage.StorageItem
import top.nekoh2o.player.data.storage.StorageKeeper
import top.nekoh2o.player.data.storage.StorageKind
import top.nekoh2o.player.data.storage.StorageOrder
import top.nekoh2o.player.data.storage.StorageRule
import top.nekoh2o.player.data.storage.StorageState
import top.nekoh2o.player.data.storage.storageSize
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.InlineNotice
import top.nekoh2o.player.ui.components.PageContentPadding
import top.nekoh2o.player.ui.components.SettingsSection
import top.nekoh2o.player.ui.components.SettingsSwitchTile
import top.nekoh2o.player.ui.components.SettingsTile
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 开着的弹窗。 */
private sealed interface Ask {
    data class Remove(val items: List<StorageItem>) : Ask
    data object Clear : Ask
    data class Picture(val item: StorageItem) : Ask
    data object Limit : Ask
    data object Order : Ask
    data object Idle : Ask

    /** 给下载的文件打开自动删除之前要说清楚。 */
    data class Automatic(val rule: StorageRule) : Ask
}

/** 一类东西：自动清理的规则，和里面的每一项。 */
@Composable
internal fun StorageKindScreen(
    keeper: StorageKeeper, state: StorageState, kind: StorageKind, actions: StorageActions, onBack: () -> Unit
) {
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    var oldestFirst by remember { mutableStateOf(false) }
    var selected by remember { mutableStateOf<Set<String>?>(null) }
    var ask by remember { mutableStateOf<Ask?>(null) }
    var busy by remember { mutableStateOf(false) }
    val listed = state.items[kind]
    val items = listed.orEmpty().let { list -> if (oldestFirst) list.sortedBy { it.used } else list }
    val free = items.filter { !it.inUse }
    val clearable = free.filter { !it.onlyCopy }
    // 选着的时候有的可能已经被清掉，或者开始播放了
    val chosen = selected?.let { ids -> free.filter { it.id in ids } }
    val say = { message: String -> Toast.makeText(context, message, Toast.LENGTH_SHORT).show() }

    fun remove(targets: List<StorageItem>) {
        if (busy || targets.isEmpty()) return
        busy = true
        scope.launch {
            try {
                val left = keeper.remove(kind, targets.mapTo(HashSet()) { it.id })
                selected = null
                if (left > 0) say(tr("有 {count} 项没删掉，可能正被占用或没有权限。", "count" to left))
            } finally {
                busy = false
            }
        }
    }

    /** 缓存删一项随时能再来，不用问；下载的文件、登录和找不回来的要问。 */
    fun removeOne(item: StorageItem) {
        if (kind == StorageKind.DOWNLOAD || kind == StorageKind.ACCOUNT || item.onlyCopy) ask = Ask.Remove(listOf(item)) else remove(listOf(item))
    }

    fun setRule(rule: StorageRule) {
        if (kind == StorageKind.DOWNLOAD && rule.active && !state.rule(kind).active) ask = Ask.Automatic(rule)
        else scope.launch { keeper.setRule(kind, rule) }
    }

    fun open(item: StorageItem) {
        val song = item.song
        when {
            kind == StorageKind.WALLPAPER -> ask = Ask.Picture(item)
            song != null -> actions.play(song)
            else -> if (!DeviceFiles.open(context, item.path.orEmpty(), item.title)) say(tr("打不开这个文件。"))
        }
    }

    LaunchedEffect(kind) { keeper.refresh(listOf(kind)) }
    BackHandler { if (selected != null) selected = null else onBack() }

    Column(Modifier.fillMaxSize()) {
        if (chosen == null) DetailTopBar(kindLabel(kind), onBack)
        else DetailTopBar(tr("已选 {count} 项", "count" to chosen.size), onBack = { selected = null }) {
            val everything = free.isNotEmpty() && chosen.size == free.size
            IconButton({ selected = if (everything) emptySet() else free.mapTo(HashSet()) { it.id } }) {
                Icon(
                    if (everything) Icons.Filled.CheckBox else Icons.Filled.CheckBoxOutlineBlank,
                    if (everything) tr("取消全选") else tr("全选")
                )
            }
            IconButton({ ask = Ask.Remove(chosen) }, enabled = chosen.isNotEmpty() && !busy) {
                Icon(Icons.Outlined.Delete, tr("删除选中"))
            }
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PageContentPadding) {
            if (!state.readable) item { Box(Modifier.padding(bottom = NekoSpace.xl)) { StorageNotice(keeper, state) } }
            if (kind == StorageKind.MUSIC) item {
                SettingsSection(Modifier.padding(bottom = NekoSpace.xl)) {
                    SettingsSwitchTile(
                        tr("缓存播放过的歌曲"), actions.cacheEnabled, actions.onCacheEnabled, subtitle = tr("没有网络时仍可播放")
                    )
                }
            }
            if (kind.cleanable) item { Rules(state, kind, onLimit = { ask = Ask.Limit }, onOrder = { ask = Ask.Order }, onIdle = { ask = Ask.Idle }) }
            if (kind.cleanable && items.isNotEmpty()) item {
                Toolbar(
                    items, oldestFirst, onSort = { oldestFirst = it }, selecting = selected != null,
                    onSelect = { selected = emptySet() }, onClear = { ask = Ask.Clear }.takeIf { clearable.isNotEmpty() && !busy }
                )
            }
            if (items.isEmpty()) item { Empty(kind, loading = listed == null, failed = kind in state.failed) }
            itemsIndexed(items, key = { _, item -> item.id }) { index, item ->
                val picked = selected?.contains(item.id)
                ItemRow(
                    item, first = index == 0, last = index == items.lastIndex, picked = picked,
                    onClick = when {
                        picked != null -> ({ selected = selected?.let { if (picked) it - item.id else it + item.id } }).takeIf { !item.inUse }
                        item.song != null || item.path != null -> ({ open(item) })
                        else -> null
                    },
                    onKeep = { keeper.keep(item, !item.kept) }.takeIf { state.readable && kind.cleanable },
                    onRemove = { removeOne(item) }.takeIf { !busy }
                )
            }
        }
    }

    val rule = state.rule(kind)
    when (val now = ask) {
        null -> Unit
        is Ask.Remove -> {
            val only = now.items.singleOrNull()
            val account = kind == StorageKind.ACCOUNT
            val precious = now.items.count { it.onlyCopy }
            ConfirmDialog(
                title = when {
                    only == null -> tr("删除选中的 {count} 项？", "count" to now.items.size)
                    account -> tr("退出「{name}」？", "name" to only.title)
                    else -> tr("删除「{name}」？", "name" to only.title)
                },
                body = when {
                    account && only != null -> accountLossLabel(only.id)
                    only?.onlyCopy == true -> tr("只有本机有这一份，删了找不回来。")
                    precious > 0 -> lossLabel(kind) + "\n" + tr("其中 {count} 项只有本机有，删了找不回来。", "count" to precious)
                    else -> lossLabel(kind)
                },
                action = if (account) tr("退出") else tr("删除"),
                onDismiss = { ask = null }
            ) { remove(now.items) }
        }
        Ask.Clear -> ClearDialog(kind, kept = clearable.count { it.kept }, onDismiss = { ask = null }) { all ->
            remove(clearable.filter { all || !it.kept })
        }
        is Ask.Picture -> WallpaperDialog(
            now.item, onDismiss = { ask = null }, onUse = { actions.useWallpaper(now.item.id) }.takeIf { !now.item.inUse }
        )
        Ask.Limit -> LimitDialog(rule.limit, onDismiss = { ask = null }) { setRule(rule.copy(limit = it)) }
        Ask.Order -> ChooseDialog(
            tr("超出时先删"), StorageOrder.entries.map { it to orderLabel(it) }, rule.order, onDismiss = { ask = null }
        ) { ask = null; setRule(rule.copy(order = it)) }
        Ask.Idle -> ChooseDialog(
            tr("定期删掉很久没用的"), setOf(0, 7, 30, 90, 180, 365, rule.idleDays).map { it to idleLabel(it) }, rule.idleDays, onDismiss = { ask = null }
        ) { ask = null; setRule(rule.copy(idleDays = it)) }
        is Ask.Automatic -> ConfirmDialog(
            title = tr("自动删除下载的文件？"),
            body = tr("到了条件会直接删掉你下载的歌和视频，不会再问你。刚下好一天内的和标了保留的不会删。"),
            action = tr("开启"),
            onDismiss = { ask = null }
        ) { scope.launch { keeper.setRule(kind, now.rule) } }
    }
}

@Composable
private fun Rules(state: StorageState, kind: StorageKind, onLimit: () -> Unit, onOrder: () -> Unit, onIdle: () -> Unit) {
    val rule = state.rule(kind)
    val last = state.tidied[kind]?.let {
        "\n" + tr(
            "上次自动清理：{time}，删了 {count} 项，腾出 {size}。",
            "time" to dayLabel(it.at, System.currentTimeMillis()), "count" to it.count, "size" to formatBytes(it.bytes)
        )
    }.orEmpty()
    SettingsSection(
        title = tr("自动清理"),
        description = tr("正在用的和标了保留的不会自动删，一天内用过的最后才删。") + last
    ) {
        SettingsTile(tr("最多占用"), icon = Icons.Outlined.DataUsage, value = limitLabel(rule.limit), enabled = state.readable, onClick = onLimit)
        SettingsTile(
            tr("超出时先删"), icon = Icons.AutoMirrored.Outlined.Sort, value = orderLabel(rule.order),
            enabled = state.readable && rule.limit > 0, onClick = onOrder
        )
        SettingsTile(tr("定期删掉很久没用的"), icon = Icons.Outlined.History, value = idleLabel(rule.idleDays), enabled = state.readable, onClick = onIdle)
    }
}

@Composable
private fun Toolbar(
    items: List<StorageItem>, oldestFirst: Boolean, onSort: (Boolean) -> Unit,
    selecting: Boolean, onSelect: () -> Unit, onClear: (() -> Unit)?
) {
    var sorting by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(top = NekoSpace.lg, bottom = NekoSpace.xs), verticalAlignment = Alignment.CenterVertically) {
        Text(
            tr("{count} 项", "count" to items.size) + " · " + formatBytes(storageSize(items)),
            style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f).padding(start = NekoSpace.xs)
        )
        Box {
            IconButton({ sorting = true }) { Icon(Icons.Outlined.SwapVert, tr("排序"), tint = MaterialTheme.colorScheme.onSurfaceVariant) }
            DropdownMenu(sorting, onDismissRequest = { sorting = false }) {
                for ((oldest, label) in listOf(false to tr("最大的在前"), true to tr("最久没用的在前"))) DropdownMenuItem(
                    text = { Text(label, color = if (oldest == oldestFirst) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface) },
                    onClick = { sorting = false; onSort(oldest) }
                )
            }
        }
        if (!selecting) {
            TextButton(onSelect, colors = NekoDefaults.textButtonColors()) { Text(tr("多选")) }
            TextButton({ onClear?.invoke() }, enabled = onClear != null, colors = NekoDefaults.textButtonColors()) { Text(tr("清空")) }
        }
    }
}

@Composable
private fun Empty(kind: StorageKind, loading: Boolean, failed: Boolean) = Box(
    Modifier.fillMaxWidth().padding(top = NekoSpace.xl), contentAlignment = Alignment.Center
) {
    when {
        failed -> InlineNotice(tr("没能读出来，请检查文件夹权限。"), error = true)
        loading -> CircularProgressIndicator()
        else -> EmptyState(
            kindIcon(kind),
            if (kind == StorageKind.ACCOUNT) tr("没有登录") else tr("这里是空的"),
            description = when (kind) {
                StorageKind.MUSIC -> tr("打开上面的开关，听过的在线歌曲会存在这里。")
                StorageKind.WALLPAPER -> tr("在外观里换过的随机壁纸会存在这里。")
                StorageKind.DOWNLOAD -> tr("下载的歌、视频和云存储文件会列在这里。")
                StorageKind.ACCOUNT -> tr("登录过的账号会列在这里。")
                else -> tr("没有可以清理的东西。")
            }
        )
    }
}

/** [picked] 不在多选时是 null。 */
@Composable
private fun ItemRow(
    item: StorageItem, first: Boolean, last: Boolean, picked: Boolean?,
    onClick: (() -> Unit)?, onKeep: (() -> Unit)?, onRemove: (() -> Unit)?
) {
    val colors = MaterialTheme.colorScheme
    val small = MaterialTheme.typography.bodySmall
    val account = item.kind == StorageKind.ACCOUNT
    val plain = account || item.kind == StorageKind.APP
    val top = if (first) NekoRadius.card else 0.dp
    val bottom = if (last) NekoRadius.card else 0.dp
    Surface(shape = RoundedCornerShape(top, top, bottom, bottom), color = colors.surfaceContainerLow, modifier = Modifier.fillMaxWidth()) {
        if (!first) HorizontalDivider(Modifier.padding(horizontal = NekoSpace.lg), color = colors.outlineVariant)
        Row(
            Modifier.fillMaxWidth().then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
                .padding(start = NekoSpace.lg, end = NekoSpace.xs, top = NekoSpace.sm, bottom = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            if (picked != null) Checkbox(picked, onCheckedChange = null, enabled = !item.inUse, modifier = Modifier.padding(end = NekoSpace.md))
            Picture(item)
            Column(Modifier.weight(1f).padding(start = NekoSpace.md)) {
                Text(item.title, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyLarge)
                if (item.detail.isNotEmpty()) Text(
                    item.detail, maxLines = 1, overflow = TextOverflow.Ellipsis, style = small, color = colors.onSurfaceVariant
                )
                Text(
                    if (plain) formatBytes(item.size) else usageLabel(item, System.currentTimeMillis()),
                    maxLines = 1, overflow = TextOverflow.Ellipsis, style = small, color = colors.onSurfaceVariant
                )
            }
            if (item.inUse) Text(
                busyLabel(item), style = small, color = colors.primary, modifier = Modifier.padding(horizontal = NekoSpace.sm)
            )
            when {
                picked != null -> if (item.kept) Icon(
                    Icons.Filled.PushPin, contentDescription = null, tint = colors.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = NekoSpace.md).size(18.dp)
                )
                account -> TextButton({ onRemove?.invoke() }, enabled = onRemove != null, colors = NekoDefaults.textButtonColors()) { Text(tr("退出")) }
                item.kind == StorageKind.APP -> Unit
                else -> {
                    if (onKeep != null) IconButton(onKeep) {
                        Icon(
                            if (item.kept) Icons.Filled.PushPin else Icons.Outlined.PushPin,
                            if (item.kept) tr("取消保留") else tr("保留，自动清理时不删"),
                            tint = if (item.kept) colors.onSurface else colors.onSurfaceVariant, modifier = Modifier.size(20.dp)
                        )
                    }
                    if (!item.inUse) IconButton({ onRemove?.invoke() }, enabled = onRemove != null) {
                        Icon(Icons.Outlined.Delete, tr("删除"), tint = colors.onSurfaceVariant, modifier = Modifier.size(20.dp))
                    }
                }
            }
        }
    }
}

@Composable
private fun Picture(item: StorageItem) {
    val shape = RoundedCornerShape(NekoRadius.cover)
    when {
        item.kind == StorageKind.WALLPAPER -> AsyncImage(
            model = File(item.path.orEmpty()), contentDescription = null, contentScale = ContentScale.Crop,
            modifier = Modifier.width(64.dp).height(44.dp).clip(shape).background(MaterialTheme.colorScheme.surfaceContainerHighest)
        )
        item.song != null || item.image != null -> Artwork(item.image, size = 44.dp, thumbnail = 100)
        else -> Box(
            Modifier.size(44.dp).background(MaterialTheme.colorScheme.surfaceContainerHighest, shape), contentAlignment = Alignment.Center
        ) { Icon(itemIcon(item), contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(22.dp)) }
    }
}
