package top.nekoh2o.player.ui.screens.wallpaper

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.Wallpaper
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedButton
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.cloud.SharedCloudFile
import top.nekoh2o.player.data.cloud.cloudShareToken
import top.nekoh2o.player.data.wallpaper.Wallpaper
import top.nekoh2o.player.data.wallpaper.WallpaperChange
import top.nekoh2o.player.data.wallpaper.WallpaperLibrary
import top.nekoh2o.player.data.wallpaper.WallpaperLibrary.Companion.importFrom
import top.nekoh2o.player.data.wallpaper.WallpaperSide
import top.nekoh2o.player.data.wallpaper.WallpaperState
import top.nekoh2o.player.data.wallpaper.wallpaperError
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.InlineNotice
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.components.PageContentPadding
import top.nekoh2o.player.ui.components.SettingsControlTile
import top.nekoh2o.player.ui.components.SettingsSection
import top.nekoh2o.player.ui.components.SettingsSwitchTile
import top.nekoh2o.player.ui.components.readablePage
import top.nekoh2o.player.ui.theme.NekoSpace

private sealed interface WallpaperAsk {
    data class Add(val files: List<Uri>) : WallpaperAsk
    data class Details(val wallpaper: Wallpaper) : WallpaperAsk
    data class Shared(val file: SharedCloudFile) : WallpaperAsk
    data object OpenShare : WallpaperAsk
}

/** 壁纸库：正在用的、随机怎么换、本站的和自己的。 */
@Composable
fun WallpaperScreen(
    library: WallpaperLibrary,
    onMessage: (String) -> Unit,
    onBack: () -> Unit,
    /** 去公开文件库下载；空的就不显示入口。 */
    onPublicLibrary: (() -> Unit)? = null,
    startMine: Boolean = false
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val state by library.state.collectAsState()
    val cached by library.cache.items.collectAsState()
    val tasks by library.uploads.collectAsState()
    var side by rememberSaveable { mutableStateOf(library.state.value.side) }
    var mine by rememberSaveable { mutableStateOf(startMine) }
    // 本站分类，0 是全部
    var category by rememberSaveable { mutableIntStateOf(0) }
    var adding by remember { mutableStateOf(false) }
    var ask by remember { mutableStateOf<WallpaperAsk?>(null) }

    LaunchedEffect(library) {
        library.start()
        val now = library.state.value
        if (now.range == WallpaperLibrary.MINE && now.mine.isNotEmpty()) mine = true
        library.loadCatalog()
        if (!library.signedIn) return@LaunchedEffect
        try {
            library.syncCloud()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            // 没绑定、没网都不影响用本机的；只在看「我的」时说一声
            if (mine) onMessage(wallpaperError(e))
        }
    }

    suspend fun upload(wallpaper: Wallpaper): Boolean = try {
        library.upload(wallpaper)
        // 中途被取消的不算
        library.state.value.mine.any { it.id == wallpaper.id && it.inCloud }.also {
            if (it) onMessage(tr("「{name}」已存到云端", "name" to wallpaper.title))
        }
    } catch (e: CancellationException) {
        throw e
    } catch (e: Exception) {
        onMessage(tr("没存到云端：{reason}", "reason" to wallpaperError(e)))
        false
    }

    fun add(files: List<Uri>, cloud: Boolean) {
        ask = null
        scope.launch {
            adding = true
            for (file in files) {
                try {
                    val added = library.importFrom(context, file)
                    mine = true
                    side = added.side
                    if (cloud && !added.inCloud) scope.launch { upload(added) }
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Exception) {
                    onMessage(wallpaperError(e))
                }
            }
            adding = false
        }
    }

    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { files ->
        if (files.isEmpty()) Unit
        else if (library.signedIn) ask = WallpaperAsk.Add(files)
        else add(files, cloud = false)
    }
    val pick = { picker.launch(arrayOf("image/*", "video/*")) }

    fun act(block: suspend () -> Unit) {
        scope.launch {
            try {
                block()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Exception) {
                onMessage(wallpaperError(e))
            }
        }
    }

    Column(Modifier.readablePage()) {
        DetailTopBar(tr("壁纸库"), onBack) {
            if (library.signedIn) {
                IconButton(onClick = { ask = WallpaperAsk.OpenShare }) { Icon(Icons.Outlined.Link, contentDescription = tr("打开分享")) }
            }
            IconButton(onClick = pick, enabled = !adding) { Icon(Icons.Filled.Add, contentDescription = tr("从本机添加")) }
        }
        val shown = (if (mine) state.mine else state.catalog.items.filter { category == 0 || it.category == category }).filter { it.side == side }
        val whole: androidx.compose.foundation.lazy.grid.LazyGridItemSpanScope.() -> GridItemSpan = { GridItemSpan(maxLineSpan) }
        LazyVerticalGrid(
            columns = GridCells.Adaptive(if (side == WallpaperSide.WIDE) 160.dp else 104.dp),
            contentPadding = PageContentPadding,
            horizontalArrangement = Arrangement.spacedBy(NekoSpace.md),
            verticalArrangement = Arrangement.spacedBy(NekoSpace.md),
            modifier = Modifier.fillMaxSize()
        ) {
            item(span = whole) {
                Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.xl)) {
                    // cached 变了要重画：文件可能刚下好或刚被清掉
                    Current(library, state, busy = state.busy || adding, unknown = adding, filled = cached.isNotEmpty(), onOpen = { ask = WallpaperAsk.Details(it) }) {
                        scope.launch { if (it) library.next() else library.stop() }
                    }
                    Rules(library, state)
                    if (state.mine.any { it.video }) {
                        SettingsSection(title = tr("视频壁纸"), description = tr("切到别的应用、系统开着省电模式、正在看视频时会自动停下。播放视频壁纸会更费电。")) {
                            SettingsSwitchTile(
                                title = tr("播放视频壁纸"), subtitle = tr("关掉后只显示一帧静止的画面"), icon = Icons.Outlined.Movie,
                                checked = state.playVideo, onCheckedChange = library::setPlayVideo
                            )
                        }
                    }
                    Filters(state, mine, { mine = it }, side, { side = it }, category) { category = it }
                }
            }
            if (shown.isEmpty()) {
                item(span = whole) { Empty(state, mine, side, onSite = { mine = false }, onAdd = pick, onPublicLibrary) { library.loadCatalog(force = true) } }
            } else {
                items(shown, key = { it.id }) {
                    WallpaperTile(library, it, side, using = it.id in state.current.values, tasks) { ask = WallpaperAsk.Details(it) }
                }
            }
        }
    }

    val dismiss = { ask = null }
    when (val now = ask) {
        null -> Unit
        is WallpaperAsk.Add -> AddWallpaperDialog(now.files.size, dismiss) { add(now.files, it) }
        is WallpaperAsk.Details -> WallpaperDialog(
            library, now.wallpaper, onUpload = ::upload,
            onLink = { link ->
                clipboard(context).setPrimaryClip(ClipData.newPlainText("NekoPlayer", link))
                onMessage(tr("分享链接已复制，取消分享前一直有效"))
            },
            onUnshared = { onMessage(tr("已取消分享，链接失效了")) },
            onDismiss = dismiss
        )
        WallpaperAsk.OpenShare -> {
            // 剪贴板里正好是分享链接时直接填上
            val copied = remember {
                runCatching { clipboard(context).primaryClip?.getItemAt(0)?.coerceToText(context)?.toString() }.getOrNull()
                    ?.takeIf { cloudShareToken(it) != null }.orEmpty()
            }
            OpenWallpaperShareDialog(copied, dismiss) { token ->
                ask = null
                act {
                    val file = library.peek(token)
                    if (file.wallpaper == null) onMessage(tr("这个分享不是壁纸")) else ask = WallpaperAsk.Shared(file)
                }
            }
        }
        is WallpaperAsk.Shared -> SharedWallpaperDialog(library, now.file, dismiss) {
            ask = null
            act {
                val saved = library.save(now.file.token)
                mine = true
                side = saved.side
                onMessage(tr("已存进我的壁纸库"))
            }
        }
    }
}

private fun clipboard(context: Context) = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Current(
    library: WallpaperLibrary, state: WallpaperState, busy: Boolean, unknown: Boolean, filled: Boolean,
    onOpen: (Wallpaper) -> Unit, onChange: (random: Boolean) -> Unit
) {
    SettingsSection(title = tr("正在使用"), description = tr("横屏和竖屏各一张，按屏幕方向自动选；只有一张时两边都用它。")) {
        Column(Modifier.fillMaxWidth().padding(NekoSpace.lg), verticalArrangement = Arrangement.spacedBy(NekoSpace.lg)) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.lg), verticalArrangement = Arrangement.spacedBy(NekoSpace.md)) {
                for (side in WallpaperSide.entries) {
                    val wallpaper = if (filled) library.current(side) else null
                    CurrentWallpaper(library, side, wallpaper, active = side == state.side) { wallpaper?.let(onOpen) }
                }
            }
            FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                FilledTonalButton(onClick = { onChange(true) }, enabled = !busy) { Text(tr("随机换一张")) }
                if (state.current.isNotEmpty()) TextButton(onClick = { onChange(false) }) { Text(tr("恢复纯色背景")) }
            }
            state.error?.let { InlineNotice(it, error = true) }
        }
        val progress = state.progress
        if (busy && !unknown && progress != null) LinearProgressIndicator(progress = { progress }, modifier = Modifier.fillMaxWidth())
        else if (busy) LinearProgressIndicator(Modifier.fillMaxWidth())
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun <T> Chips(options: List<Pair<T, String>>, selected: T, onSelect: (T) -> Unit) =
    FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        options.forEach { (value, label) -> NekoChip(label, value == selected, { onSelect(value) }) }
    }

@Composable
private fun Rules(library: WallpaperLibrary, state: WallpaperState) {
    val ranges = listOf(WallpaperLibrary.ALL to tr("纯随机")) + state.catalog.categories.map { "c${it.id}" to it.name } +
        (WallpaperLibrary.MINE to tr("我的壁纸库"))
    SettingsSection(title = tr("随机换壁纸")) {
        SettingsControlTile(title = tr("从哪里选"), subtitle = tr("先用本机存着的，每天最多再下一张新的。")) {
            Chips(ranges, state.range.takeIf { range -> ranges.any { it.first == range } } ?: WallpaperLibrary.ALL, library::setRange)
        }
        SettingsControlTile(
            title = tr("自动更换"), subtitle = if (state.change == WallpaperChange.OFF) null else tr("自己选定一张后会变回「不换」。")
        ) {
            Chips(
                listOf(WallpaperChange.OFF to tr("不换"), WallpaperChange.OPEN to tr("每次打开"), WallpaperChange.DAILY to tr("每天")),
                state.change, library::setChange
            )
        }
    }
}

@Composable
private fun Filters(
    state: WallpaperState, mine: Boolean, onMine: (Boolean) -> Unit, side: WallpaperSide, onSide: (WallpaperSide) -> Unit,
    category: Int, onCategory: (Int) -> Unit
) {
    Column {
        Chips(listOf(false to tr("本站提供"), true to tr("我的壁纸库")), mine, onMine)
        Chips(WallpaperSide.entries.map { it to it.label }, side, onSide)
        if (!mine && state.catalog.categories.isNotEmpty()) {
            Chips(listOf(0 to tr("全部")) + state.catalog.categories.map { it.id to it.name }, category, onCategory)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Empty(
    state: WallpaperState, mine: Boolean, side: WallpaperSide,
    onSite: () -> Unit, onAdd: () -> Unit, onPublicLibrary: (() -> Unit)?, onRetry: () -> Unit
) {
    val error = state.catalogError
    when {
        mine -> EmptyState(
            Icons.Outlined.Wallpaper,
            if (state.mine.isEmpty()) tr("还没有壁纸") else tr("没有{side}壁纸", "side" to side.label),
            description = listOfNotNull(
                tr("可以从本站提供的里选，也可以用自己的图片和视频。"),
                if (onPublicLibrary != null) tr("公开文件库里也有大家分享的图，下载会消耗流量和你的下载额度。") else null
            ).joinToString("\n")
        ) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm, Alignment.CenterHorizontally)) {
                FilledTonalButton(onClick = onSite) { Text(tr("从本站选")) }
                OutlinedButton(onClick = onAdd) { Text(tr("从本机添加")) }
                if (onPublicLibrary != null) OutlinedButton(onClick = onPublicLibrary) { Text(tr("去公开文件库下载")) }
            }
        }
        state.catalogLoading -> Box(Modifier.fillMaxWidth().padding(NekoSpace.xxl), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        error != null -> EmptyState(Icons.Outlined.CloudOff, tr("没有加载出来"), description = error) {
            FilledTonalButton(onClick = onRetry) { Text(tr("重试")) }
        }
        else -> EmptyState(
            Icons.Outlined.Wallpaper, tr("没有{side}壁纸", "side" to side.label), description = tr("换个分类，或者看看另一个方向的。")
        )
    }
}
