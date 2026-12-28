package top.nekoh2o.player.ui.festival

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.festival.MidnightPlan
import top.nekoh2o.player.data.festival.MidnightVideo
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.Playlist
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.ChipRow
import top.nekoh2o.player.ui.components.LocalSongShareHandler
import top.nekoh2o.player.ui.components.NekoBottomSheet
import top.nekoh2o.player.ui.components.SectionHeader
import top.nekoh2o.player.ui.components.SongRow
import top.nekoh2o.player.ui.components.songKey
import top.nekoh2o.player.ui.screens.SearchField
import top.nekoh2o.player.ui.theme.NekoSpace
import top.nekoh2o.player.ui.viewmodel.SearchResult
import java.util.Locale

/** 选零点放哪首歌、唱到哪一句。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MidnightSheet(vm: PlayerViewModel, year: Int, video: MidnightVideo?, onDismiss: () -> Unit) {
    val state by vm.ui.collectAsState()
    val scope = rememberCoroutineScope()
    var song by remember { mutableStateOf<Song?>(null) }
    var query by rememberSaveable { mutableStateOf("") }
    var searching by remember { mutableStateOf<Job?>(null) }
    var found by remember { mutableStateOf<SearchResult?>(null) }
    fun choose(plan: MidnightPlan) {
        vm.midnight.choose(plan)
        onDismiss()
    }
    NekoBottomSheet(onDismissRequest = onDismiss, sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)) {
        val picked = song
        // 不在这台手机上的歌到零点放不出来，不给选
        val local by vm.localMedia.state.collectAsState()
        val favorites = remember(local.library, state.favorites) { vm.localMedia.here(state.favorites) }
        val playlists = remember(local.library, state.playlists) {
            state.playlists.map { it.copy(songs = vm.localMedia.here(it.songs).toMutableList()) }
        }
        if (picked == null) SongPicker(
            video = video, playing = state.current, favorites = favorites, playlists = playlists,
            query = query, onQuery = { query = it; found = null; searching?.cancel() },
            searching = searching?.isActive == true && found == null, found = found,
            onSearch = {
                searching?.cancel()
                found = null
                if (query.isNotBlank()) searching = scope.launch { found = vm.findSongs(query) }
            },
            onVideo = { choose(MidnightPlan(year)) }, onSong = { song = it }
        ) else {
            BackHandler { song = null }
            val lines by produceState<List<LyricLine>?>(null, picked) { value = vm.lyricOf(picked) }
            val progress by vm.playbackProgress.collectAsState()
            val playing = state.current?.let(::songKey) == songKey(picked)
            LinePicker(
                song = picked, lines = lines,
                positionMs = progress.positionMs, durationMs = if (playing) progress.durationMs else 0,
                onBack = { song = null }, onPlay = { vm.playNow(picked) },
                onChoose = { at, line -> choose(MidnightPlan(year, picked, at, line)) }
            )
        }
    }
}

@Composable
internal fun SongPicker(
    video: MidnightVideo?,
    playing: Song?,
    favorites: List<Song>,
    playlists: List<Playlist>,
    query: String,
    onQuery: (String) -> Unit,
    searching: Boolean,
    /** 在网上搜到的；还没搜是 null。 */
    found: SearchResult?,
    onSearch: () -> Unit,
    onVideo: () -> Unit,
    onSong: (Song) -> Unit
) {
    var list by rememberSaveable { mutableStateOf("") }
    val lists = listOf("" to tr("我的收藏")) + playlists.map { it.id to it.name }
    val mine = playlists.firstOrNull { it.id == list }?.songs ?: favorites
    // 打了字就在自己的歌里找，按搜索键再去网上找
    val shown = remember(query, list, favorites, playlists) {
        val words = query.trim()
        if (words.isEmpty()) mine else (favorites + playlists.flatMap { it.songs }).distinctBy(::songKey)
            .filter { it.nm.contains(words, ignoreCase = true) || it.ar.contains(words, ignoreCase = true) }
    }
    CompositionLocalProvider(LocalSongShareHandler provides null) {
        LazyColumn(Modifier.fillMaxWidth(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
            item {
                Column(Modifier.padding(horizontal = NekoSpace.xl), verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
                    Text(tr("踩点跨年"), style = MaterialTheme.typography.titleLarge)
                    Text(
                        tr("选一首歌，让它正好在零点唱到你挑的那一句。到时候让软件开着就行。"),
                        style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
            if (video != null) item {
                Pick(video.name, tr("推荐的视频"), onVideo)
            }
            if (playing != null) item {
                SongRow(playing, { onSong(playing) }, subtitle = tr("正在放的这首"), action = tr("选这首"))
            }
            item {
                SearchField(
                    query, tr("搜索歌名或歌手"), onQuery, onSearch,
                    Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)
                )
            }
            if (query.isBlank()) item {
                ChipRow(lists, lists.firstOrNull { it.first == list } ?: lists.first(), { it.second }, { list = it.first })
            }
            itemsIndexed(shown, key = { index, song -> "mine:${songKey(song)}:$index" }) { _, song ->
                SongRow(song, { onSong(song) }, action = tr("选这首"))
            }
            if (query.isBlank()) {
                if (shown.isEmpty()) item { Note(tr("这里还没有歌，可以在上面搜索。")) }
                return@LazyColumn
            }
            when {
                searching -> item { Box(Modifier.fillMaxWidth().padding(NekoSpace.xl), Alignment.Center) { CircularProgressIndicator() } }
                found == null -> item {
                    TextButton(onSearch, Modifier.padding(horizontal = NekoSpace.sm)) { Text(tr("搜索「{words}」", "words" to query.trim())) }
                }
                found.songs.isEmpty() -> item { Note(found.error ?: tr("没有找到，换个词试试。")) }
                else -> {
                    item { SectionHeader(tr("在线搜索"), Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)) }
                    itemsIndexed(found.songs, key = { index, song -> "found:${songKey(song)}:$index" }) { _, song ->
                        SongRow(song, { onSong(song) }, action = tr("选这首"))
                    }
                }
            }
        }
    }
}

@Composable
private fun Pick(title: String, subtitle: String, onClick: () -> Unit) = Row(
    Modifier.fillMaxWidth().clickable(onClickLabel = tr("选这首"), role = Role.Button, onClick = onClick)
        .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
    verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
) {
    Artwork(null, size = 48.dp, placeholder = Icons.Filled.Movie)
    Column(Modifier.weight(1f)) {
        Text(title, style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
        Text(
            subtitle, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary,
            maxLines = 1, overflow = TextOverflow.Ellipsis
        )
    }
}

@Composable
private fun Note(text: String) = Text(
    text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant,
    modifier = Modifier.padding(horizontal = NekoSpace.xl, vertical = NekoSpace.lg)
)

/** 选一句歌词；没有歌词的按时间选，要先放着这首歌才知道它有多长。 */
@Composable
internal fun LinePicker(
    song: Song,
    /** 还在找是 null。 */
    lines: List<LyricLine>?,
    positionMs: Long,
    /** 正在放的不是这首时是 0。 */
    durationMs: Long,
    onBack: () -> Unit,
    onPlay: () -> Unit,
    onChoose: (at: Long, line: String) -> Unit
) = Column(Modifier.fillMaxWidth().padding(bottom = NekoSpace.lg)) {
    Row(Modifier.padding(horizontal = NekoSpace.sm), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = onBack) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = tr("返回")) }
        Column(Modifier.weight(1f)) {
            Text(song.nm, style = MaterialTheme.typography.titleMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(
                if (lines?.isEmpty() == true) song.ar else tr("点一句，零点正好唱到它。"),
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
    val sung = remember(lines) { lines?.filter { it.text.isNotBlank() } }
    when {
        sung == null -> Box(Modifier.fillMaxWidth().padding(NekoSpace.xxl), Alignment.Center) { CircularProgressIndicator() }
        sung.isNotEmpty() -> LazyColumn(
            Modifier.fillMaxWidth().heightIn(max = 480.dp),
            // 副歌多半在中间偏后
            state = rememberLazyListState(sung.size * 3 / 5),
            contentPadding = PaddingValues(vertical = NekoSpace.sm)
        ) {
            itemsIndexed(sung) { _, line ->
                val at = line.startMs
                Row(
                    Modifier.fillMaxWidth().clickable(role = Role.Button) { onChoose(at, line.text.trim()) }
                        .padding(horizontal = NekoSpace.xl, vertical = NekoSpace.md),
                    horizontalArrangement = Arrangement.spacedBy(NekoSpace.lg)
                ) {
                    Text(
                        clock(at), style = MaterialTheme.typography.bodyMedium,
                        color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.alignByBaseline()
                    )
                    Text(line.text.trim(), style = MaterialTheme.typography.bodyLarge, modifier = Modifier.weight(1f).alignByBaseline())
                }
            }
        }
        durationMs > 0 -> Column(
            Modifier.fillMaxWidth().padding(horizontal = NekoSpace.xl, vertical = NekoSpace.md),
            verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)
        ) {
            var at by remember(durationMs) { mutableStateOf(positionMs.coerceIn(0, durationMs)) }
            Text(tr("这首歌没有歌词，拖到想在零点听到的地方。"), style = MaterialTheme.typography.bodyMedium)
            Text(clock(at), Modifier.align(Alignment.CenterHorizontally), style = MaterialTheme.typography.headlineSmall)
            Slider(at.toFloat(), { at = it.toLong() }, valueRange = 0f..durationMs.toFloat())
            Button(onClick = { onChoose(at, "") }, Modifier.align(Alignment.End)) { Text(tr("就这样")) }
        }
        else -> Column(
            Modifier.fillMaxWidth().padding(horizontal = NekoSpace.xl, vertical = NekoSpace.md),
            verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)
        ) {
            Text(tr("这首歌没有歌词。先放着它，再来选零点放到哪里。"), style = MaterialTheme.typography.bodyMedium)
            Button(onClick = onPlay, Modifier.align(Alignment.End)) { Text(tr("播放")) }
        }
    }
}

/** 歌里的时间，如 01:34。 */
private fun clock(ms: Long): String = (ms / 1000).let { "%02d:%02d".format(Locale.ROOT, it / 60, it % 60) }

/** 这一句从哪里开始唱；逐字的歌词以第一个字为准。 */
private val LyricLine.startMs: Long get() = ((words?.firstOrNull()?.start ?: time) * 1000).toLong().coerceAtLeast(0)
