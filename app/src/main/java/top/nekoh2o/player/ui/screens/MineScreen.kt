package top.nekoh2o.player.ui.screens

import top.nekoh2o.player.data.net.clearAll
import top.nekoh2o.player.ui.components.RegisterAccountButton
import androidx.activity.compose.BackHandler

import top.nekoh2o.player.ui.components.NekoAlertDialog

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.RemoveCircleOutline
import androidx.compose.material.icons.outlined.Audiotrack
import androidx.compose.material.icons.outlined.BarChart
import androidx.compose.material.icons.outlined.Cloud
import androidx.compose.material.icons.outlined.CloudUpload
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material.icons.outlined.Public
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.AppPage
import top.nekoh2o.player.AppPages
import top.nekoh2o.player.data.model.Playlist
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.UiState
import top.nekoh2o.player.ui.a11y.clickableRow
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.AvatarFrame
import top.nekoh2o.player.ui.components.ChipRow
import top.nekoh2o.player.ui.screens.cloud.CloudFilesScreen
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.ScreenHeader
import top.nekoh2o.player.ui.components.SettingsSection
import top.nekoh2o.player.ui.components.SettingsTile
import top.nekoh2o.player.ui.components.SongActions
import top.nekoh2o.player.ui.components.SongRow
import top.nekoh2o.player.ui.components.songKey
import top.nekoh2o.player.ui.local.LocalAsk
import top.nekoh2o.player.ui.local.LocalMediaScreen
import top.nekoh2o.player.ui.local.LocalMediaState
import top.nekoh2o.player.ui.local.MissingSongsNotice
import top.nekoh2o.player.ui.local.within
import top.nekoh2o.player.ui.screens.stats.StatsScreen
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

enum class LibraryTab(private val rawLabel: String) {
    HISTORY("播放记录"),
    FAVORITES("我的收藏"),
    PLAYLISTS("歌单");

    val label: String get() = tr(rawLabel)
}

/** 「我的」页的回调。 */
class MineCallbacks(
    val onLogin: () -> Unit,
    val onLogout: () -> Unit,
    val onSettings: () -> Unit,
    val onNetease: () -> Unit,
    val onKugou: () -> Unit,
    val onCloudSync: () -> Unit,
    val onCloudFiles: () -> Unit,
    val onLocalMedia: () -> Unit,
    val onStats: () -> Unit,
    /** 把本地歌曲传到云存储。 */
    val onSendLocal: (List<Song>) -> Unit,
    /** 找回不在这台手机上的歌。 */
    val onFindLocal: (List<Song>) -> Unit,
    val onOpenPlaylist: (Playlist) -> Unit,
    val onCreatePlaylist: () -> Unit,
    val onDeletePlaylist: (Playlist) -> Unit
)

private enum class MinePage { HOME, SETTINGS, NETEASE, KUGOU, KUGOU_LOGIN, CLOUD_SYNC, CLOUD_FILES, LOCAL, STATS }

@Composable
fun MineScreen(
    vm: PlayerViewModel,
    libraryTab: LibraryTab,
    onLibraryTab: (LibraryTab) -> Unit,
    onStartSsoLogin: () -> Unit,
    /** 从链接打开的文件分享口令，转到云存储里处理。 */
    cloudShare: String? = null,
    onCloudShareOpened: () -> Unit = {},
    /** 直接去看云存储的「额度」。 */
    cloudQuota: Boolean = false,
    onCloudQuotaOpened: () -> Unit = {},
    /** 直接去看云存储的「赞赏」。 */
    cloudSponsor: Boolean = false,
    onCloudSponsorOpened: () -> Unit = {}
) {
    val state by vm.ui.collectAsState()
    val sync by vm.cloudSync.state.collectAsState()
    val social by vm.socialVm.state.collectAsState()
    val local by vm.localMedia.state.collectAsState()
    val published = social.published?.keys.orEmpty()
    var page by rememberSaveable { mutableStateOf(MinePage.HOME) }
    LaunchedEffect(cloudShare, cloudQuota, cloudSponsor) { if (cloudShare != null || cloudQuota || cloudSponsor) page = MinePage.CLOUD_FILES }
    // 记编号不记位置：云端同步过来时歌单的顺序可能变
    var openedPlaylist by rememberSaveable { mutableStateOf<String?>(null) }
    val wanted = AppPages.request
    LaunchedEffect(wanted) {
        page = when (wanted) {
            AppPage.STATS -> MinePage.STATS
            AppPage.FAVORITES -> MinePage.HOME
            else -> return@LaunchedEffect
        }
        openedPlaylist = null
        AppPages.request = null
    }
    var addTarget by remember { mutableStateOf<Song?>(null) }
    var creating by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf<Playlist?>(null) }
    val actions = remember(vm) { vm.songActions { addTarget = it } }

    val opened = state.playlists.firstOrNull { it.id == openedPlaylist }
    BackHandler(enabled = page != MinePage.HOME || opened != null) {
        if (page != MinePage.HOME) page = MinePage.HOME else openedPlaylist = null
    }

    when {
        page == MinePage.SETTINGS -> SettingsScreen(vm, onStartSsoLogin) { page = MinePage.HOME }
        page == MinePage.NETEASE -> NeteaseScreen(vm) { page = MinePage.HOME }
        page == MinePage.KUGOU_LOGIN -> KugouLoginScreen(vm) { page = MinePage.HOME }
        page == MinePage.KUGOU -> KugouAccountScreen(
            vm = vm,
            onBack = { page = MinePage.HOME },
            onLogin = { page = MinePage.KUGOU_LOGIN }
        )
        page == MinePage.CLOUD_SYNC -> CloudSyncScreen(vm) { page = MinePage.HOME }
        page == MinePage.CLOUD_FILES -> CloudFilesScreen(
            onLogin = onStartSsoLogin,
            sharedToken = cloudShare,
            onSharedOpened = onCloudShareOpened,
            showQuota = cloudQuota,
            onQuotaShown = onCloudQuotaOpened,
            showSponsor = cloudSponsor,
            onSponsorShown = onCloudSponsorOpened
        ) { page = MinePage.HOME }
        page == MinePage.LOCAL -> LocalMediaScreen(
            vm.localMedia, state.current, actions, onWatch = { vm.watchLocal(it) }
        ) { page = MinePage.HOME }
        page == MinePage.STATS -> StatsScreen(vm::openStat) { page = MinePage.HOME }
        opened != null -> PlaylistDetail(
            playlist = opened,
            actions = actions,
            published = opened.id in published,
            local = local,
            onSend = vm.localMedia::send,
            onFind = { vm.localMedia.ask(LocalAsk.Missing(it)) },
            onPublish = { vm.socialVm.openPublish(opened.id) },
            onRemove = { index, song -> vm.removeFromPlaylist(opened.id, index, song) },
            onBack = { openedPlaylist = null }
        )
        else -> MineContent(
            state = state,
            syncSummary = when {
                !state.loggedIn -> tr("登录后可用")
                sync.conflictCount > 0 -> tr("{count} 项需要处理", "count" to sync.conflictCount)
                else -> null
            },
            libraryTab = libraryTab,
            onLibraryTab = onLibraryTab,
            actions = actions,
            published = published,
            frame = social.preferences?.frame,
            local = local,
            callbacks = remember(vm) {
                MineCallbacks(
                    onLogin = onStartSsoLogin,
                    onLogout = {
                        android.webkit.CookieManager.getInstance().clearAll()
                        vm.logout()
                    },
                    onSettings = { page = MinePage.SETTINGS },
                    onNetease = { page = MinePage.NETEASE },
                    onKugou = { page = MinePage.KUGOU },
                    onCloudSync = { page = MinePage.CLOUD_SYNC },
                    onCloudFiles = { page = MinePage.CLOUD_FILES },
                    onLocalMedia = { page = MinePage.LOCAL },
                    onStats = { page = MinePage.STATS },
                    onSendLocal = vm.localMedia::send,
                    onFindLocal = { vm.localMedia.ask(LocalAsk.Missing(it)) },
                    onOpenPlaylist = { openedPlaylist = it.id },
                    onCreatePlaylist = { creating = true },
                    onDeletePlaylist = { deleting = it }
                )
            }
        )
    }

    addTarget?.let { song -> AddToPlaylistDialog(vm, song) { addTarget = null } }
    deleting?.let { playlist ->
        NekoAlertDialog(
            onDismissRequest = { deleting = null },
            title = { Text(tr("删除歌单「{name}」？", "name" to playlist.name)) },
            text = {
                val count = "count" to playlist.songs.size
                Text(
                    if (playlist.id in published) tr("里面有 {count} 首歌，删除后不能恢复，也不再公开。", count)
                    else tr("里面有 {count} 首歌，删除后不能恢复。", count)
                )
            },
            confirmButton = {
                TextButton(onClick = { deleting = null; vm.deletePlaylist(playlist.id) }) {
                    Text(tr("删除"), color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = { TextButton(onClick = { deleting = null }) { Text(tr("取消")) } }
        )
    }
    if (creating) CreatePlaylistDialog(
        onCreate = { vm.createPlaylist(it) },
        onDismiss = { creating = false }
    )
}

@Composable
fun MineContent(
    state: UiState,
    syncSummary: String?,
    libraryTab: LibraryTab,
    onLibraryTab: (LibraryTab) -> Unit,
    actions: SongActions,
    callbacks: MineCallbacks,
    /** 公开着的歌单编号。 */
    published: Set<String> = emptySet(),
    /** 自己戴着的头像框。 */
    frame: String? = null,
    local: LocalMediaState = LocalMediaState()
) {
    val localCount = local.library.run { music.size + videos.size }
    val files = remember(state.favorites, local) { local.within(state.favorites) }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
        item {
            ScreenHeader(tr("我的")) {
                IconButton(onClick = callbacks.onSettings) {
                    Icon(Icons.Outlined.Settings, contentDescription = tr("设置"))
                }
            }
        }
        item {
            ProfileCard(
                state = state,
                frame = frame,
                onLogin = callbacks.onLogin,
                onLogout = callbacks.onLogout,
                modifier = Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)
            )
        }
        item {
            SettingsSection(
                modifier = Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)
            ) {
                SettingsTile(
                    title = tr("网易云音乐"),
                    icon = Icons.Outlined.MusicNote,
                    value = state.ncAccount.takeIf { it.isValid }?.nickname?.ifBlank { tr("已登录") } ?: tr("未登录"),
                    onClick = callbacks.onNetease
                )
                SettingsTile(
                    title = tr("酷狗音乐"),
                    icon = Icons.Outlined.Audiotrack,
                    value = state.kgAccount.takeIf { it.isValid }?.let { account ->
                        account.nickname.ifBlank { tr("已登录") } + if (account.platform == 1) " · " + tr("概念版") else ""
                    } ?: tr("未登录"),
                    onClick = callbacks.onKugou
                )
                SettingsTile(
                    title = tr("云端同步"),
                    icon = Icons.Outlined.Cloud,
                    value = syncSummary,
                    onClick = callbacks.onCloudSync
                )
                SettingsTile(
                    title = tr("云存储"),
                    icon = Icons.Outlined.CloudUpload,
                    value = tr("文件、分享与额度"),
                    onClick = callbacks.onCloudFiles
                )
                SettingsTile(
                    title = tr("本地媒体"),
                    icon = Icons.Outlined.FolderOpen,
                    value = if (localCount > 0) tr("{count} 个文件", "count" to localCount) else tr("扫描音乐和视频"),
                    onClick = callbacks.onLocalMedia
                )
                SettingsTile(
                    title = tr("统计"),
                    icon = Icons.Outlined.BarChart,
                    value = tr("听歌和看视频"),
                    onClick = callbacks.onStats
                )
            }
        }
        item {
            ChipRow(
                items = LibraryTab.entries,
                selected = libraryTab,
                label = { it.label },
                onSelect = onLibraryTab,
                modifier = Modifier.padding(top = NekoSpace.lg, bottom = NekoSpace.sm)
            )
        }
        when (libraryTab) {
            LibraryTab.HISTORY -> songList(
                state.history, state, actions,
                empty = { EmptyState(Icons.Filled.History, tr("还没有播放记录"), description = tr("播放过的歌曲会出现在这里。")) }
            )
            LibraryTab.FAVORITES -> {
                if (files.missing.isNotEmpty()) item { MissingSongsNotice(files.missing, callbacks.onFindLocal) }
                if (files.unsent.isNotEmpty()) item {
                    TextButton(onClick = { callbacks.onSendLocal(files.unsent) }, modifier = Modifier.padding(horizontal = NekoSpace.sm)) {
                        Icon(Icons.Outlined.CloudUpload, null, Modifier.padding(end = NekoSpace.xs).size(18.dp))
                        Text(tr("把 {count} 首本地歌曲传到云存储", "count" to files.unsent.size))
                    }
                }
                songList(
                    state.favorites, state, actions,
                    empty = { EmptyState(Icons.Filled.FavoriteBorder, tr("还没有收藏"), description = tr("点歌曲旁的心形即可收藏。")) }
                )
            }
            LibraryTab.PLAYLISTS -> playlistList(state.playlists, published, callbacks)
        }
    }
}

@Composable
private fun ProfileCard(
    state: UiState,
    frame: String?,
    onLogin: () -> Unit,
    onLogout: () -> Unit,
    modifier: Modifier = Modifier
) {
    val user = state.user
    Surface(
        modifier = modifier.fillMaxWidth(),
        shape = RoundedCornerShape(NekoRadius.artwork),
        color = MaterialTheme.colorScheme.surfaceContainer
    ) {
        Row(
            Modifier.padding(NekoSpace.lg),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
        ) {
            Box(contentAlignment = Alignment.Center) {
                Artwork(user?.avatar, size = 56.dp, shape = CircleShape, thumbnail = null, placeholder = Icons.Filled.Person)
                AvatarFrame(frame.takeIf { state.loggedIn }, 56.dp)
            }
            Column(Modifier.weight(1f)) {
                Text(
                    user?.nickname ?: user?.username ?: tr("未登录"),
                    style = MaterialTheme.typography.titleMedium,
                    maxLines = 1, overflow = TextOverflow.Ellipsis
                )
                Text(
                    if (state.loggedIn) tr("NekoPlayer 账号") else tr("登录后可在设备间同步收藏、歌单和播放记录"),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2, overflow = TextOverflow.Ellipsis
                )
            }
            if (state.loggedIn) {
                OutlinedButton(onClick = onLogout, colors = NekoDefaults.outlinedButtonColors()) { Text(tr("退出")) }
            } else {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Button(onClick = onLogin) { Text(tr("登录")) }
                    RegisterAccountButton()
                }
            }
        }
    }
}

private fun LazyListScope.songList(
    songs: List<Song>,
    state: UiState,
    actions: SongActions,
    empty: @Composable () -> Unit
) {
    if (songs.isEmpty()) {
        item { empty() }
        return
    }
    item { PlayAllRow(songs.size) { actions.playAll(songs) } }
    items(songs, key = { songKey(it) }) { song ->
        SongRow(
            song = song,
            isFav = actions.isFav(song),
            playing = state.current?.let { songKey(it) == songKey(song) } == true,
            onPlay = { actions.play(song) },
            onFav = { actions.toggleFav(song) },
            onAdd = { actions.queue(song) },
            onAddToPlaylist = { actions.addToPlaylist(song) },
            modifier = Modifier.animateItem()
        )
    }
}

@Composable
internal fun PlayAllRow(count: Int, onPlayAll: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().padding(horizontal = NekoSpace.lg, vertical = NekoSpace.xs),
        verticalAlignment = Alignment.CenterVertically
    ) {
        FilledTonalButton(onClick = onPlayAll, contentPadding = PaddingValues(horizontal = NekoSpace.lg)) {
            Icon(Icons.Filled.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(Modifier.width(NekoSpace.xs))
            Text(tr("播放全部"))
        }
        Spacer(Modifier.width(NekoSpace.md))
        Text(tr("{count} 首", "count" to count), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
    }
}

private fun LazyListScope.playlistList(playlists: List<Playlist>, published: Set<String>, callbacks: MineCallbacks) {
    item {
        Row(
            Modifier
                .fillMaxWidth()
                .clickableRow(rowLabel = tr("新建歌单"), actionLabel = tr("新建"), onClick = callbacks.onCreatePlaylist)
                .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
        ) {
            Surface(Modifier.size(52.dp), shape = RoundedCornerShape(NekoRadius.cover), color = MaterialTheme.colorScheme.surfaceContainerHigh) {
                Box(contentAlignment = Alignment.Center) { Icon(Icons.Filled.Add, contentDescription = null) }
            }
            Text(tr("新建歌单"), style = MaterialTheme.typography.bodyLarge)
        }
    }
    if (playlists.isEmpty()) item {
        EmptyState(Icons.AutoMirrored.Filled.QueueMusic, tr("还没有自己的歌单"), description = tr("新建歌单后，可以在歌曲菜单中把歌加进来。"))
    }
    items(playlists) { playlist ->
        Row(
            Modifier.fillMaxWidth().padding(start = NekoSpace.lg, end = NekoSpace.xs),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Row(
                Modifier
                    .weight(1f)
                    .clickableRow(rowLabel = tr("{name}，{count} 首", "name" to playlist.name, "count" to playlist.songs.size), actionLabel = tr("打开歌单")) {
                        callbacks.onOpenPlaylist(playlist)
                    }
                    .padding(vertical = NekoSpace.sm),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
            ) {
                Artwork(playlist.songs.firstOrNull()?.pc, size = 52.dp, placeholder = Icons.AutoMirrored.Filled.QueueMusic)
                Column(Modifier.weight(1f)) {
                    Text(playlist.name, style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(
                        listOfNotNull(
                            tr("{count} 首", "count" to playlist.songs.size),
                            tr("已公开").takeIf { playlist.id in published }
                        ).joinToString(" · "),
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
            IconButton(onClick = { callbacks.onDeletePlaylist(playlist) }) {
                Icon(Icons.Filled.Delete, contentDescription = tr("删除歌单"), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        }
    }
}

@Composable
private fun PlaylistDetail(
    playlist: Playlist,
    actions: SongActions,
    published: Boolean,
    local: LocalMediaState,
    /** 把里面的本地歌曲传到云存储。 */
    onSend: (List<Song>) -> Unit,
    /** 找回不在这台手机上的歌。 */
    onFind: (List<Song>) -> Unit,
    onPublish: () -> Unit,
    onRemove: (Int, Song) -> Unit,
    onBack: () -> Unit
) {
    val files = remember(playlist, local) { local.within(playlist.songs) }
    Column(Modifier.fillMaxSize()) {
        DetailTopBar(playlist.name, onBack) {
            if (files.unsent.isNotEmpty()) IconButton(onClick = { onSend(files.unsent) }) {
                Icon(Icons.Outlined.CloudUpload, tr("把 {count} 首本地歌曲传到云存储", "count" to files.unsent.size))
            }
            IconButton(onClick = onPublish) {
                Icon(
                    Icons.Outlined.Public,
                    contentDescription = if (published) tr("已公开的歌单") else tr("公开歌单"),
                    tint = if (published) MaterialTheme.colorScheme.primary else LocalContentColor.current
                )
            }
        }
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
            if (files.missing.isNotEmpty()) item { MissingSongsNotice(files.missing, onFind) }
            if (playlist.songs.isEmpty()) {
                item { EmptyState(Icons.AutoMirrored.Filled.QueueMusic, tr("歌单是空的"), description = tr("在歌曲菜单中选择「加入歌单」。")) }
            } else {
                item { PlayAllRow(playlist.songs.size) { actions.playAll(playlist.songs) } }
                itemsIndexed(playlist.songs) { index, song ->
                    SongRow(
                        song = song,
                        isFav = actions.isFav(song),
                        onPlay = { actions.play(song) },
                        onFav = { actions.toggleFav(song) },
                        trailing = {
                            IconButton(onClick = { onRemove(index, song) }) {
                                Icon(
                                    Icons.Filled.RemoveCircleOutline, contentDescription = tr("从歌单移除"),
                                    tint = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                    )
                }
            }
        }
    }
}

@Composable
fun CreatePlaylistDialog(onCreate: (String) -> Unit, onDismiss: () -> Unit) {
    var name by remember { mutableStateOf("") }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("新建歌单")) },
        text = {
            OutlinedTextField(
                value = name, onValueChange = { name = it },
                singleLine = true, label = { Text(tr("歌单名称")) },
                colors = NekoDefaults.textFieldColors()
            )
        },
        confirmButton = {
            TextButton(
                onClick = { if (name.isNotBlank()) onCreate(name.trim()); onDismiss() },
                enabled = name.isNotBlank()
            ) { Text(tr("创建")) }
        },
        dismissButton = {
            TextButton(onClick = onDismiss, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) }
        }
    )
}
