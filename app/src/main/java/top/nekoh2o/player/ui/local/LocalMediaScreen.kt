package top.nekoh2o.player.ui.local

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.CreateNewFolder
import androidx.compose.material.icons.outlined.FolderCopy
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material.icons.outlined.OndemandVideo
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.SearchOff
import androidx.compose.material3.Button
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.local.LocalFile
import top.nekoh2o.player.data.local.MediaAccess
import top.nekoh2o.player.data.local.ScanProgress
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.ChipRow
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.InlineNotice
import top.nekoh2o.player.ui.components.NekoDropdownMenu
import top.nekoh2o.player.ui.components.SongActions
import top.nekoh2o.player.ui.components.SongRow
import top.nekoh2o.player.ui.components.songKey
import top.nekoh2o.player.ui.screens.PlayAllRow
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 这台手机上的音乐和视频。 */
@Composable
fun LocalMediaScreen(
    model: LocalMediaModel,
    current: Song?,
    actions: SongActions,
    onWatch: (Song) -> Unit,
    onBack: () -> Unit
) {
    val state by model.state.collectAsState()
    val context = LocalContext.current
    // 可以随时在系统设置里改，扫描完和回到这一页时重新看
    var access by remember { mutableStateOf(MediaAccess.of(context)) }
    LaunchedEffect(state.library.scanning) { access = MediaAccess.of(context) }
    LocalMediaContent(
        state = state,
        access = access,
        current = current,
        actions = actions,
        onAsk = model::ask,
        onWatch = onWatch,
        onRescan = {
            // 权限在系统设置里关掉了，要先问
            if (state.library.wholeDisk && !MediaAccess.of(context).any) model.ask(LocalAsk.Disk()) else model.rescan()
        },
        onCancel = model::cancelScan,
        onBack = onBack
    )
}

@Composable
fun LocalMediaContent(
    state: LocalMediaState,
    access: MediaAccess,
    current: Song?,
    actions: SongActions,
    onAsk: (LocalAsk) -> Unit,
    onWatch: (Song) -> Unit,
    onRescan: () -> Unit,
    onCancel: () -> Unit,
    onBack: () -> Unit
) {
    val library = state.library
    var video by rememberSaveable { mutableStateOf(false) }
    var query by rememberSaveable { mutableStateOf("") }
    val empty = library.music.isEmpty() && library.videos.isEmpty()
    val files = remember(library.music, library.videos, video, query) {
        val wanted = query.trim()
        (if (video) library.videos else library.music).filter { file ->
            wanted.isEmpty() ||
                "${file.title} ${file.artist} ${file.media.album} ${file.media.name}".contains(wanted, ignoreCase = true)
        }
    }
    Column(Modifier.fillMaxSize()) {
        DetailTopBar(tr("本地媒体"), onBack) {
            if (library.hasSources) IconButton(onClick = onRescan, enabled = !library.scanning) {
                Icon(Icons.Filled.Refresh, contentDescription = tr("重新扫描"))
            }
            AddMenu(library.hasSources, library.scanning, onAsk)
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
            val progress = library.progress
            if (progress != null) item(key = "progress") { Progress(progress, onCancel, NoticePadding) }
            else if (state.missing.isNotEmpty()) item(key = "missing") {
                InlineNotice(
                    tr("歌单里有 {count} 首本地歌曲不在这台手机上，播放时会跳过。", "count" to state.missing.size), NoticePadding,
                    action = { TextButton(onClick = { onAsk(LocalAsk.Missing(state.missing)) }) { Text(tr("找回来")) } }
                )
            }
            val partial = when {
                !library.wholeDisk || library.scanning -> null
                access.someVideos -> tr("系统只让 NekoPlayer 看到你选的那些视频。")
                access.any && !access.video -> tr("没有读取视频的权限，只扫描了音乐。")
                access.any && !access.audio -> tr("没有读取音乐的权限，只扫描了视频。")
                else -> null
            }
            if (partial != null) item(key = "partial") {
                InlineNotice(partial, NoticePadding, action = {
                    TextButton(onClick = { onAsk(LocalAsk.Disk(again = true)) }) { Text(tr("更改")) }
                })
            }
            if (empty) {
                if (library.loaded && !library.scanning) item(key = "empty") { Empty(onAsk) }
                return@LazyColumn
            }
            item(key = "tabs") {
                ChipRow(
                    items = listOf(false, true),
                    selected = video,
                    label = { if (it) tr("视频 {count}", "count" to library.videos.size) else tr("音乐 {count}", "count" to library.music.size) },
                    onSelect = { video = it },
                    modifier = Modifier.padding(top = NekoSpace.xs)
                )
            }
            item(key = "search") { Search(query) { query = it } }
            if (files.isEmpty()) {
                item(key = "nothing") {
                    if (query.isBlank()) EmptyState(
                        if (video) Icons.Outlined.OndemandVideo else Icons.Outlined.MusicNote,
                        if (video) tr("没有找到视频") else tr("没有找到音乐"), description = tr("可以再选一个文件夹扫描。")
                    ) else EmptyState(Icons.Outlined.SearchOff, tr("没有匹配的文件"), description = tr("换个关键词试试。"))
                }
                return@LazyColumn
            }
            if (!video) item(key = "all") { PlayAllRow(files.size) { actions.playAll(files.map { it.song }) } }
            items(files, key = { it.hash }) { file ->
                val song = file.song
                SongRow(
                    song = song,
                    isFav = actions.isFav(song),
                    playing = current?.let { songKey(it) == songKey(song) } == true,
                    subtitle = fileLine(file),
                    onPlay = { if (video) onWatch(song) else actions.play(song) },
                    onFav = { actions.toggleFav(song) },
                    onAdd = { actions.queue(song) },
                    onAddToPlaylist = { actions.addToPlaylist(song) },
                    modifier = Modifier.animateItem()
                )
            }
        }
    }
}

private val NoticePadding = Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.xs)

/** 歌手放前面；一行放不下时，后面的格式和大小可以截掉。 */
private fun fileLine(file: LocalFile): String = with(file.media) {
    val size = if (isVideo && height > 0) "$width×$height" else format
    listOf(file.artist, clock, size, sizeText).filter { it.isNotEmpty() }.joinToString(" · ")
}

@Composable
private fun AddMenu(hasSources: Boolean, scanning: Boolean, onAsk: (LocalAsk) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) { Icon(Icons.Filled.Add, contentDescription = tr("添加扫描位置")) }
        NekoDropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            listOfNotNull(
                Triple(tr("全盘扫描"), Icons.Outlined.PhoneAndroid, LocalAsk.Disk()),
                Triple(tr("选择文件夹"), Icons.Outlined.CreateNewFolder, LocalAsk.Folder),
                Triple(tr("扫描位置"), Icons.Outlined.FolderCopy, LocalAsk.Sources).takeIf { hasSources }
            ).forEach { (label, icon, ask) ->
                DropdownMenuItem(
                    text = { Text(label) },
                    leadingIcon = { Icon(icon, null) },
                    enabled = ask == LocalAsk.Sources || !scanning,
                    onClick = { open = false; onAsk(ask) }
                )
            }
        }
    }
}

@Composable
private fun Search(query: String, onChange: (String) -> Unit) = OutlinedTextField(
    value = query,
    onValueChange = onChange,
    modifier = Modifier.fillMaxWidth().padding(horizontal = NekoSpace.lg, vertical = NekoSpace.xs),
    singleLine = true,
    placeholder = { Text(tr("在列表中查找")) },
    leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
    trailingIcon = {
        if (query.isNotEmpty()) IconButton(onClick = { onChange("") }) {
            Icon(Icons.Filled.Close, contentDescription = tr("清空"))
        }
    },
    shape = RoundedCornerShape(50),
    colors = NekoDefaults.textFieldColors()
)

@Composable
private fun Progress(progress: ScanProgress, onCancel: () -> Unit, modifier: Modifier) {
    val total = progress.total
    Surface(
        shape = RoundedCornerShape(NekoRadius.card),
        color = MaterialTheme.colorScheme.surfaceContainerHigh,
        modifier = modifier.fillMaxWidth()
    ) {
        Row(
            Modifier.padding(start = NekoSpace.lg, end = NekoSpace.sm, top = NekoSpace.sm, bottom = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)
        ) {
            Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Text(
                    if (total == null) tr("正在找音乐和视频，已找到 {count} 个", "count" to progress.found)
                    else tr("正在读取文件信息 {done}/{total}", "done" to progress.done, "total" to total),
                    style = MaterialTheme.typography.bodyMedium
                )
                if (total == null || total == 0) LinearProgressIndicator(Modifier.fillMaxWidth())
                else LinearProgressIndicator(progress = { progress.done / total.toFloat() }, modifier = Modifier.fillMaxWidth())
            }
            TextButton(onClick = onCancel, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun Empty(onAsk: (LocalAsk) -> Unit) = EmptyState(
    Icons.Outlined.FolderOpen, tr("还没有本地媒体"),
    description = tr("扫描这台手机上的音乐和视频。文件留在原来的位置，不会自动上传。"),
    action = {
        FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm, Alignment.CenterHorizontally)) {
            Button(onClick = { onAsk(LocalAsk.Disk()) }) {
                Icon(Icons.Outlined.PhoneAndroid, null, Modifier.padding(end = NekoSpace.xs).size(18.dp))
                Text(tr("全盘扫描"))
            }
            OutlinedButton(onClick = { onAsk(LocalAsk.Folder) }, colors = NekoDefaults.outlinedButtonColors()) {
                Icon(Icons.Outlined.CreateNewFolder, null, Modifier.padding(end = NekoSpace.xs).size(18.dp))
                Text(tr("选择文件夹"))
            }
        }
    }
)
