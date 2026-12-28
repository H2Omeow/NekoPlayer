package top.nekoh2o.player.ui.screens

import androidx.activity.compose.BackHandler

import top.nekoh2o.player.ui.components.NekoAlertDialog

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Album
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.CloudOff
import androidx.compose.material.icons.filled.Extension
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.OndemandVideo
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.SearchOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import top.nekoh2o.player.AppPage
import top.nekoh2o.player.AppPages
import top.nekoh2o.player.data.model.AlbumItem
import top.nekoh2o.player.data.model.ArtistItem
import top.nekoh2o.player.data.model.PersonalizedItem
import top.nekoh2o.player.data.model.SearchType
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.plugins.PluginState
import top.nekoh2o.player.data.plugins.PluginStore
import top.nekoh2o.player.data.repo.CitSource
import top.nekoh2o.player.data.repo.CitState
import top.nekoh2o.player.data.repo.MvRepository
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.UiState
import top.nekoh2o.player.ui.a11y.clickableRow
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.ChipRow
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.NekoBottomSheet
import top.nekoh2o.player.ui.components.ScreenHeader
import top.nekoh2o.player.ui.components.SectionHeader
import top.nekoh2o.player.ui.components.SongActions
import top.nekoh2o.player.ui.components.SongRow
import top.nekoh2o.player.ui.components.songKey
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 音乐源选项：id 与显示名。 */
data class MusicSource(val id: String, val name: String)

/** 音乐页除歌曲操作外的回调。 */
class MusicCallbacks(
    val onSource: (String) -> Unit,
    val onQuery: (String) -> Unit,
    val onSearch: (String?) -> Unit,
    val onType: (SearchType) -> Unit,
    val onLoadMore: () -> Unit,
    val onOpenPlaylist: (Long) -> Unit,
    val onOpenArtist: (ArtistItem) -> Unit,
    val onOpenAlbum: (AlbumItem) -> Unit,
    val onOpenMv: () -> Unit,
    val onOpenPlugins: () -> Unit,
    val onRecognize: () -> Unit = {},
    val onLogin: () -> Unit = {},
    val onSponsor: () -> Unit = {},
    /** 重新问一下 Cit 现在能不能用。 */
    val onRefreshCit: () -> Unit = {}
)

@Composable
fun MusicScreen(
    vm: PlayerViewModel,
    /** 没有被全屏播放器盖住。 */
    visible: Boolean = true,
    onLogin: () -> Unit = {},
    onSponsor: () -> Unit = {},
    onOpenBiliVideo: (String) -> Unit = {}
) {
    val state by vm.ui.collectAsState()
    val plugins by PluginStore.state.collectAsState()
    var managingPlugins by remember { mutableStateOf(false) }
    var detailArtist by remember { mutableStateOf<ArtistItem?>(null) }
    var detailAlbum by remember { mutableStateOf<AlbumItem?>(null) }
    var addTarget by remember { mutableStateOf<Song?>(null) }
    var showMv by remember { mutableStateOf(false) }
    var recognizing by remember { mutableStateOf(false) }
    var listenNow by remember { mutableStateOf(false) }
    var typing by remember { mutableStateOf(false) }
    val wanted = AppPages.request
    LaunchedEffect(wanted) {
        when (wanted) {
            AppPage.RECOGNIZE, AppPage.LISTEN -> {
                recognizing = true
                listenNow = wanted == AppPage.LISTEN
            }
            AppPage.DAILY, AppPage.SEARCH -> {
                recognizing = false
                managingPlugins = false
                detailArtist = null
                detailAlbum = null
                typing = wanted == AppPage.SEARCH
                if (!typing) vm.showRecommendations()
            }
            else -> return@LaunchedEffect
        }
        AppPages.request = null
    }
    val actions = remember(vm) { vm.songActions { addTarget = it } }
    val cit by CitSource.shared.state.collectAsState()
    val scope = rememberCoroutineScope()
    val login by rememberUpdatedState(onLogin)
    val sponsor by rememberUpdatedState(onSponsor)
    val citSelected = isCit(state.musicSource)
    val lifecycle = LocalLifecycleOwner.current.lifecycle

    // 选着 Cit、这一页又看得见时才问服务器，10 秒一次；登录或退出后马上再问
    LaunchedEffect(citSelected, visible, state.loggedIn) {
        if (citSelected && visible) lifecycle.repeatOnLifecycle(Lifecycle.State.STARTED) {
            while (true) {
                CitSource.shared.refresh()
                delay(10_000)
            }
        }
    }

    LaunchedEffect(Unit) {
        if (state.recSongs.isEmpty() && state.recPlaylists.isEmpty()) vm.loadRecommend()
    }

    BackHandler(enabled = detailArtist != null || detailAlbum != null) {
        if (detailArtist != null) detailArtist = null else detailAlbum = null
    }

    when {
        recognizing -> RecognizeScreen(
            onPlay = vm::playRecognized,
            onSearch = { recognizing = false; detailArtist = null; detailAlbum = null; vm.searchRecognized(it) },
            onMessage = vm::toast,
            onBack = { recognizing = false },
            listenNow = listenNow,
            onListening = { listenNow = false }
        )
        managingPlugins -> PluginManagerScreen(onBack = { managingPlugins = false })
        detailArtist != null -> detailArtist?.let { artist ->
            SongsDetailScreen(
                title = artist.name,
                artwork = artist.picUrl ?: artist.img1v1Url,
                artworkShape = CircleShape,
                subtitle = { count -> tr("{count} 首热门歌曲", "count" to count) },
                load = { vm.artistSongs(artist.id) },
                key = artist.id,
                actions = actions,
                onBack = { detailArtist = null }
            )
        }
        detailAlbum != null -> detailAlbum?.let { album ->
            SongsDetailScreen(
                title = album.name,
                artwork = album.picUrl,
                artworkShape = RoundedCornerShape(NekoRadius.artwork),
                subtitle = { count -> listOfNotNull(album.artist?.name, tr("{count} 首", "count" to count)).joinToString(" · ") },
                load = { vm.albumSongs(album.id) },
                key = album.id,
                actions = actions,
                onBack = { detailAlbum = null }
            )
        }
        else -> MusicContent(
            state = state,
            sources = musicSources(plugins),
            actions = actions,
            callbacks = remember(vm) {
                MusicCallbacks(
                    onSource = vm::switchMusicSource,
                    onQuery = vm::onQueryChange,
                    onSearch = { keyword -> if (keyword == null) vm.doSearch() else vm.doSearch(keyword) },
                    onType = vm::setSearchType,
                    onLoadMore = vm::loadMoreSearch,
                    onOpenPlaylist = vm::openPlaylist,
                    onOpenArtist = { detailArtist = it },
                    onOpenAlbum = { detailAlbum = it },
                    onOpenMv = { showMv = true },
                    onOpenPlugins = { managingPlugins = true },
                    onRecognize = { recognizing = true },
                    onLogin = { login() },
                    onSponsor = { sponsor() },
                    onRefreshCit = { scope.launch { CitSource.shared.refresh() } }
                )
            },
            cit = cit,
            typing = typing,
            onTyping = { typing = false }
        )
    }

    if (showMv) MvSheet(
        CitSource.searchSource(state.musicSource), state.query,
        onPauseMusic = { if (vm.ui.value.isPlaying) vm.togglePlay() },
        onOpenBiliVideo = onOpenBiliVideo,
        onDismiss = { showMv = false }
    )
    addTarget?.let { song -> AddToPlaylistDialog(vm, song) { addTarget = null } }
}

/** 能搜歌的来源：三个一直都有，后面是装了的音源。 */
internal fun musicSources(plugins: PluginState): List<MusicSource> = listOf(
    MusicSource("netease", tr("网易云音乐")), MusicSource("kugou", tr("酷狗音乐")), MusicSource(BiliMusic.SOURCE, tr("B站"))
) + PluginStore.sources(plugins).map { MusicSource(it.id, it.name) }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MusicContent(
    state: UiState,
    sources: List<MusicSource>,
    actions: SongActions,
    callbacks: MusicCallbacks,
    cit: CitState = CitState(),
    /** 直接把光标放进搜索框；放好了叫 [onTyping]。 */
    typing: Boolean = false,
    onTyping: () -> Unit = {}
) {
    var picking by remember { mutableStateOf(false) }
    val list = rememberLazyListState()
    val field = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    LaunchedEffect(typing) {
        if (!typing) return@LaunchedEffect
        list.scrollToItem(0)
        // 等搜索框画出来
        withFrameNanos { }
        runCatching { field.requestFocus() }
        keyboard?.show()
        onTyping()
    }
    val citSelected = isCit(state.musicSource)
    val hasMv = CitSource.searchSource(state.musicSource) in MvRepository.sources
    // 当前分类没有结果但有歌曲结果时仍显示歌曲结果，与切换分类前一致
    val resultType = when {
        state.searchType == SearchType.ARTIST && state.artistResults.isNotEmpty() -> SearchType.ARTIST
        state.searchType == SearchType.ALBUM && state.albumResults.isNotEmpty() -> SearchType.ALBUM
        state.results.isNotEmpty() -> SearchType.SONG
        else -> null
    }
    LazyColumn(Modifier.fillMaxSize(), list, contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
        item {
            ScreenHeader(tr("音乐")) {
                if (hasMv) IconButton(onClick = callbacks.onOpenMv) {
                    Icon(Icons.Filled.OndemandVideo, contentDescription = "MV")
                }
                IconButton(onClick = callbacks.onOpenPlugins) {
                    Icon(Icons.Filled.Extension, contentDescription = tr("音源与订阅"))
                }
            }
        }
        item {
            SourceButton(
                sources, state.musicSource, onClick = { callbacks.onRefreshCit(); picking = true },
                modifier = Modifier.padding(start = NekoSpace.lg, end = NekoSpace.lg, bottom = NekoSpace.sm)
            )
        }
        item {
            SearchField(
                query = state.query,
                placeholder = tr("搜索{type}", "type" to tr(state.searchType.label)),
                onQuery = callbacks.onQuery,
                onSearch = { callbacks.onSearch(null) },
                modifier = Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.xs).focusRequester(field),
                onRecognize = callbacks.onRecognize
            )
        }
        if (citSelected && citBlocked(cit.access)) {
            item { CitNotice(cit.access, callbacks.onLogin, callbacks.onSponsor, callbacks.onRefreshCit) }
            return@LazyColumn
        }
        if (citSelected) item {
            CitUsage(cit, rememberNow(cit), Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm))
        }
        if (state.suggestions.isNotEmpty()) item {
            Suggestions(state.suggestions) { callbacks.onSearch(it) }
        }
        if (state.musicSource == "netease") item {
            ChipRow(
                items = SearchType.entries,
                selected = state.searchType,
                label = { tr(it.label) },
                onSelect = callbacks.onType,
                modifier = Modifier.padding(vertical = NekoSpace.sm)
            )
        }
        if (state.searching || state.recLoading) item {
            LinearProgressIndicator(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.lg))
        }
        when {
            resultType != null -> searchResults(resultType, state, actions, callbacks)
            state.searching -> Unit
            state.searchNotice != null -> item { SearchNotice(state.searchNotice) { callbacks.onSearch(null) } }
            else -> recommendations(state, actions, callbacks)
        }
    }
    if (picking) NekoBottomSheet(onDismissRequest = { picking = false }) {
        SourcePanel(
            sources, state.musicSource, cit,
            onPick = { picking = false; if (it != state.musicSource) callbacks.onSource(it) },
            onManage = { picking = false; callbacks.onOpenPlugins() }
        )
    }
}

/** 等次数的时候每秒走一下，好倒计时。 */
@Composable
private fun rememberNow(cit: CitState): Long {
    var now by remember(cit) { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(cit) {
        while (cit.blockedUntil > now) {
            delay(1000)
            now = System.currentTimeMillis()
        }
    }
    return now
}

/** 没有搜到，或者没有搜成。 */
@Composable
private fun SearchNotice(reason: String, onRetry: () -> Unit) {
    if (reason.isEmpty()) EmptyState(
        Icons.Filled.SearchOff, tr("没有搜到相关内容"), description = tr("换个关键词，或者换一个音源再试试。")
    ) else EmptyState(Icons.Filled.CloudOff, tr("搜索没有成功"), description = reason) {
        Button(onClick = onRetry) { Text(tr("重试")) }
    }
}

@Composable
internal fun SearchField(
    query: String,
    placeholder: String,
    onQuery: (String) -> Unit,
    onSearch: () -> Unit,
    modifier: Modifier = Modifier,
    /** 没写字时右边放听歌识曲。 */
    onRecognize: (() -> Unit)? = null
) {
    OutlinedTextField(
        value = query,
        onValueChange = onQuery,
        modifier = modifier.fillMaxWidth(),
        placeholder = { Text(placeholder) },
        leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
        trailingIcon = {
            if (query.isNotEmpty()) IconButton(onClick = { onQuery("") }) {
                Icon(Icons.Filled.Close, contentDescription = tr("清空"))
            } else if (onRecognize != null) IconButton(onClick = onRecognize) {
                Icon(Icons.Filled.GraphicEq, contentDescription = tr("听歌识曲"))
            }
        },
        singleLine = true,
        shape = RoundedCornerShape(50),
        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
        keyboardActions = KeyboardActions(onSearch = { onSearch() }),
        colors = NekoDefaults.textFieldColors()
    )
}

@Composable
private fun Suggestions(suggestions: List<String>, onPick: (String) -> Unit) {
    Surface(
        modifier = Modifier.fillMaxWidth().padding(horizontal = NekoSpace.lg, vertical = NekoSpace.xs),
        shape = RoundedCornerShape(NekoRadius.card),
        color = MaterialTheme.colorScheme.surfaceContainer
    ) {
        Column(Modifier.padding(vertical = NekoSpace.xs)) {
            suggestions.forEach { suggestion ->
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clickableRow(rowLabel = suggestion, actionLabel = tr("搜索")) { onPick(suggestion) }
                        .heightIn(min = 48.dp)
                        .padding(horizontal = NekoSpace.lg),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
                ) {
                    Icon(
                        Icons.Filled.Search, contentDescription = null,
                        tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(18.dp)
                    )
                    Text(suggestion, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
            }
        }
    }
}

private fun LazyListScope.searchResults(
    type: SearchType,
    state: UiState,
    actions: SongActions,
    callbacks: MusicCallbacks
) {
    when (type) {
        SearchType.ARTIST -> items(state.artistResults, key = { "artist:${it.id}" }) { artist ->
            MediaRow(
                artwork = artist.picUrl ?: artist.img1v1Url,
                shape = CircleShape,
                placeholder = Icons.Filled.Person,
                title = artist.name,
                subtitle = null,
                actionLabel = tr("查看歌手")
            ) { callbacks.onOpenArtist(artist) }
        }
        SearchType.ALBUM -> items(state.albumResults, key = { "album:${it.id}" }) { album ->
            MediaRow(
                artwork = album.picUrl,
                shape = RoundedCornerShape(NekoRadius.cover),
                placeholder = Icons.Filled.Album,
                title = album.name,
                subtitle = album.artist?.name,
                actionLabel = tr("查看专辑")
            ) { callbacks.onOpenAlbum(album) }
        }
        SearchType.SONG -> items(state.results, key = { "song:" + songKey(it) }) { song ->
            SongRow(
                song = song,
                isFav = actions.isFav(song),
                onPlay = { actions.play(song) },
                onFav = { actions.toggleFav(song) },
                onAdd = { actions.queue(song) },
                onAddToPlaylist = { actions.addToPlaylist(song) },
                modifier = Modifier.animateItem()
            )
        }
    }
    val count = when (type) {
        SearchType.ARTIST -> state.artistResults.size
        SearchType.ALBUM -> state.albumResults.size
        SearchType.SONG -> state.results.size
    }
    if (state.hasMore && count > 0) item(key = "load_more") {
        Box(Modifier.fillMaxWidth().padding(NekoSpace.lg), Alignment.Center) {
            if (state.moreFailed) TextButton(onClick = callbacks.onLoadMore) { Text(tr("加载失败，点击重试")) }
            else {
                LaunchedEffect(count) { callbacks.onLoadMore() }
                CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 3.dp)
            }
        }
    }
}

private fun LazyListScope.recommendations(state: UiState, actions: SongActions, callbacks: MusicCallbacks) {
    if (state.recPlaylists.isNotEmpty()) {
        item {
            SectionHeader(tr("推荐歌单"), Modifier.padding(start = NekoSpace.lg, end = NekoSpace.lg, top = NekoSpace.md, bottom = NekoSpace.sm))
        }
        item {
            LazyRow(
                contentPadding = PaddingValues(horizontal = NekoSpace.lg),
                horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
            ) {
                items(state.recPlaylists, key = { it.id }) { playlist ->
                    PlaylistCard(playlist) { callbacks.onOpenPlaylist(playlist.id) }
                }
            }
        }
    }
    item {
        SectionHeader(tr("推荐歌曲"), Modifier.padding(start = NekoSpace.lg, end = NekoSpace.lg, top = NekoSpace.xl, bottom = NekoSpace.xs))
    }
    if (state.recSongs.isEmpty() && !state.recLoading) item {
        EmptyState(
            icon = Icons.Filled.SearchOff,
            title = tr("暂时没有推荐"),
            description = tr("试试搜索歌曲、歌手或专辑。")
        )
    }
    items(state.recSongs, key = { "rec:" + songKey(it) }) { song ->
        SongRow(
            song = song,
            isFav = actions.isFav(song),
            onPlay = { actions.play(song) },
            onFav = { actions.toggleFav(song) },
            onAdd = { actions.queue(song) },
            onAddToPlaylist = { actions.addToPlaylist(song) }
        )
    }
}

@Composable
private fun PlaylistCard(playlist: PersonalizedItem, onClick: () -> Unit) {
    Column(
        Modifier
            .width(128.dp)
            .clickableRow(rowLabel = playlist.name, actionLabel = tr("打开歌单"), onClick = onClick)
    ) {
        Artwork(playlist.picUrl, size = 128.dp, shape = RoundedCornerShape(NekoRadius.card), thumbnail = 300)
        Text(
            playlist.name,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            style = MaterialTheme.typography.bodySmall,
            modifier = Modifier.padding(top = NekoSpace.sm)
        )
    }
}

/** 歌手 / 专辑等非歌曲条目的列表行。 */
@Composable
private fun MediaRow(
    artwork: String?,
    shape: Shape,
    placeholder: androidx.compose.ui.graphics.vector.ImageVector,
    title: String,
    subtitle: String?,
    actionLabel: String,
    onClick: () -> Unit
) {
    Row(
        Modifier
            .fillMaxWidth()
            .clickableRow(rowLabel = listOfNotNull(title, subtitle).joinToString("，"), actionLabel = actionLabel, onClick = onClick)
            .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
    ) {
        Artwork(artwork, size = 52.dp, shape = shape, placeholder = placeholder)
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (subtitle != null) {
                Text(
                    subtitle, style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1
                )
            }
        }
    }
}

/** 歌手 / 专辑详情：大封面、标题、播放全部，下面是歌曲列表。 */
@Composable
private fun SongsDetailScreen(
    title: String,
    artwork: String?,
    artworkShape: Shape,
    subtitle: (Int) -> String,
    load: suspend () -> Result<List<Song>>,
    key: Long,
    actions: SongActions,
    onBack: () -> Unit
) {
    var songs by remember(key) { mutableStateOf<List<Song>?>(null) }
    var error by remember(key) { mutableStateOf<String?>(null) }
    var attempt by remember(key) { mutableIntStateOf(0) }
    LaunchedEffect(key, attempt) {
        error = null
        load().onSuccess { songs = it.distinctBy(::songKey) }
            .onFailure { error = it.message?.ifBlank { null } ?: tr("加载失败，请检查网络后重试") }
    }
    SongsDetailContent(title, artwork, artworkShape, songs, subtitle, actions, onBack, error = error, onRetry = { attempt++ })
}

@Composable
fun SongsDetailContent(
    title: String,
    artwork: String?,
    artworkShape: Shape,
    songs: List<Song>?,
    subtitle: (Int) -> String,
    actions: SongActions,
    onBack: () -> Unit,
    artworkSize: Dp = 168.dp,
    error: String? = null,
    onRetry: () -> Unit = {}
) {
    Column(Modifier.fillMaxSize()) {
        DetailTopBar(title, onBack)
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
            item {
                Column(
                    Modifier.fillMaxWidth().padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)
                ) {
                    Artwork(artwork, size = artworkSize, shape = artworkShape, thumbnail = 400)
                    Spacer(Modifier.height(NekoSpace.sm))
                    Text(title, style = MaterialTheme.typography.titleLarge, maxLines = 2, overflow = TextOverflow.Ellipsis)
                    if (songs != null) {
                        Text(
                            subtitle(songs.size), style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    if (!songs.isNullOrEmpty()) {
                        Button(onClick = { actions.playAll(songs) }, modifier = Modifier.padding(top = NekoSpace.sm)) {
                            Icon(Icons.Filled.PlayArrow, contentDescription = null)
                            Spacer(Modifier.width(NekoSpace.xs))
                            Text(tr("播放全部"))
                        }
                    }
                }
            }
            when {
                error != null -> item {
                    EmptyState(Icons.Filled.CloudOff, tr("加载失败"), description = error) {
                        Button(onClick = onRetry) { Text(tr("重试")) }
                    }
                }
                songs == null -> item {
                    Box(Modifier.fillMaxWidth().padding(NekoSpace.xxl), Alignment.Center) { CircularProgressIndicator() }
                }
                songs.isEmpty() -> item { EmptyState(icon = Icons.Filled.SearchOff, title = tr("暂无歌曲")) }
                else -> items(songs, key = { songKey(it) }) { song ->
                    SongRow(
                        song = song,
                        isFav = actions.isFav(song),
                        onPlay = { actions.play(song) },
                        onFav = { actions.toggleFav(song) },
                        onAdd = { actions.queue(song) },
                        onAddToPlaylist = { actions.addToPlaylist(song) }
                    )
                }
            }
        }
    }
}

@Composable
fun AddToPlaylistDialog(vm: PlayerViewModel, song: Song, onDismiss: () -> Unit) {
    val state by vm.ui.collectAsState()
    var creating by remember { mutableStateOf(false) }
    var newName by remember { mutableStateOf("") }

    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("添加到歌单")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                ListItem(
                    headlineContent = { Text(tr("播放队列")) },
                    leadingContent = { Icon(Icons.Filled.Add, null) },
                    colors = ListItemDefaults.colors(containerColor = androidx.compose.ui.graphics.Color.Transparent),
                    modifier = Modifier.clickable { vm.addToQueue(song); onDismiss() }
                )
                ListItem(
                    headlineContent = { Text(tr("新建歌单…")) },
                    leadingContent = { Icon(Icons.AutoMirrored.Filled.PlaylistAdd, null) },
                    colors = ListItemDefaults.colors(containerColor = androidx.compose.ui.graphics.Color.Transparent),
                    modifier = Modifier.clickable { creating = true }
                )
                if (state.playlists.isNotEmpty()) HorizontalDivider(Modifier.padding(vertical = NekoSpace.xs))
                state.playlists.forEach { pl ->
                    ListItem(
                        headlineContent = { Text(pl.name) },
                        supportingContent = { Text(tr("{count} 首", "count" to pl.songs.size)) },
                        leadingContent = { Artwork(pl.songs.firstOrNull()?.pc, size = 40.dp) },
                        colors = ListItemDefaults.colors(containerColor = androidx.compose.ui.graphics.Color.Transparent),
                        modifier = Modifier.clickable { vm.addToPlaylist(pl.id, song); onDismiss() }
                    )
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDismiss, colors = NekoDefaults.textButtonColors()) { Text(tr("关闭")) }
        }
    )

    if (creating) {
        NekoAlertDialog(
            onDismissRequest = { creating = false },
            title = { Text(tr("新建歌单")) },
            text = {
                OutlinedTextField(
                    value = newName, onValueChange = { newName = it },
                    singleLine = true, label = { Text(tr("歌单名称")) },
                    colors = NekoDefaults.textFieldColors()
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        if (newName.isNotBlank()) {
                            vm.createPlaylist(newName.trim(), listOf(song))
                            vm.toast(tr("已添加到歌单"))
                        }
                        newName = ""; creating = false; onDismiss()
                    }
                ) { Text(tr("创建并添加")) }
            },
            dismissButton = {
                TextButton(
                    onClick = { creating = false },
                    colors = NekoDefaults.textButtonColors()
                ) { Text(tr("取消")) }
            }
        )
    }
}
