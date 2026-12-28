package top.nekoh2o.player.ui.screens.video.live

import android.os.SystemClock
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyGridItemSpanScope
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.LiveTv
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.LiveArea
import top.nekoh2o.player.data.bilibili.LiveCard
import top.nekoh2o.player.data.bilibili.liveAreas
import top.nekoh2o.player.data.bilibili.liveFollowing
import top.nekoh2o.player.data.bilibili.liveRecommend
import top.nekoh2o.player.data.bilibili.liveRooms
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.screens.video.Paged
import top.nekoh2o.player.ui.screens.video.PagedEnd
import top.nekoh2o.player.ui.screens.video.SectionHeader
import top.nekoh2o.player.ui.screens.video.VideoChip
import top.nekoh2o.player.ui.screens.video.VideoEmptyState
import top.nekoh2o.player.ui.screens.video.VideoGridCardSkeleton
import top.nekoh2o.player.ui.theme.NekoSpace

/** 直播变得快，离开这么久再回来就换新的。 */
private const val STALE_MS = 5 * 60_000L

/** 视频首页「直播」分区的内容。 */
@Stable
class LiveHomeState(private val repo: VideoRepository, private val scope: CoroutineScope) {
    private val api = repo.api
    var areas by mutableStateOf<List<LiveArea>>(emptyList())
        private set
    /** 选中的大分区，null 是推荐；[child] 是下面的小分区，null 是全部。 */
    var parent by mutableStateOf<LiveArea?>(null)
        private set
    var child by mutableStateOf<LiveArea?>(null)
        private set
    /** 关注的人里正在直播的；还没问到时是 null。 */
    var following by mutableStateOf<List<LiveCard>?>(null)
        private set
    var refreshing by mutableStateOf(false)
        private set
    val grid = LazyGridState()
    val rooms = Paged<LiveCard>(scope, { it.roomId }) { page ->
        val chosen = parent
        if (chosen != null) api.liveRooms(chosen.id, child?.id ?: 0, page)
        else if (page > 1) api.liveRooms(page = page)
        else coroutineScope {
            // 推荐的放前面，一次只给十几个，后面接着放人气高的
            val picks = async { attempt { api.liveRecommend() } }
            val popular = attempt { api.liveRooms() }
            val first = picks.await()
            if (first.isFailure && popular.isFailure) throw popular.exceptionOrNull()!!
            (first.getOrDefault(emptyList()) + popular.getOrNull()?.first.orEmpty()) to (popular.getOrNull()?.second ?: true)
        }
    }
    private var loadedAt = 0L
    private var loadedFor: Boolean? = null

    /** 显示出来时调用：第一次、隔久了、登录状态变了才重新加载。 */
    fun show(loggedIn: Boolean, now: Long = SystemClock.elapsedRealtime()) {
        if (areas.isEmpty()) scope.launch { attempt { api.liveAreas() }.onSuccess { areas = it } }
        val stale = loadedAt == 0L || now - loadedAt > STALE_MS
        if (stale) { loadedAt = now; rooms.reload() }
        if (stale || loadedFor != loggedIn) { loadedFor = loggedIn; loadFollowing(loggedIn) }
    }

    private fun loadFollowing(loggedIn: Boolean) {
        if (!loggedIn) { following = null; return }
        scope.launch { attempt { api.liveFollowing() }.onSuccess { following = it } }
    }

    fun refresh(loggedIn: Boolean) {
        refreshing = true
        loadedAt = 0
        show(loggedIn)
    }

    internal fun settled() { if (!rooms.loading) refreshing = false }

    fun choose(area: LiveArea?) {
        if (area?.id == parent?.id) return
        parent = area
        child = null
        grid.requestScrollToItem(0)
        rooms.reload()
    }

    fun chooseChild(area: LiveArea?) {
        if (area?.id == child?.id) return
        child = area
        rooms.reload()
    }
}

/** 直播分区的内容不跟着页面走，在软件里切到别处再回来还在原来的位置。 */
internal object LivePages {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var home: LiveHomeState? = null

    fun home(repo: VideoRepository): LiveHomeState = home ?: LiveHomeState(repo, scope).also { home = it }
}

/** [header] 是首页共用的标题栏和分类，滚动时跟着内容走。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun LiveHome(
    state: LiveHomeState,
    loggedIn: Boolean,
    onOpenRoom: (Long) -> Unit,
    onOpenUp: (Long) -> Unit,
    onLogin: () -> Unit,
    bleed: Modifier,
    header: @Composable () -> Unit
) {
    val context = LocalContext.current
    SideEffect { LivePrefs.init(context) }
    LaunchedEffect(loggedIn) { state.show(loggedIn) }
    LaunchedEffect(state.rooms.loading) { state.settled() }
    val rooms = LivePrefs.visible(state.rooms.items)
    val nearEnd by remember(state) {
        derivedStateOf {
            val info = state.grid.layoutInfo
            (info.visibleItemsInfo.lastOrNull()?.index ?: -1) >= info.totalItemsCount - 5
        }
    }
    LaunchedEffect(nearEnd, state.rooms.loading) {
        if (nearEnd && state.rooms.loaded && state.rooms.error == null) state.rooms.loadMore()
    }
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val columns = (maxWidth / 180.dp).toInt().coerceIn(2, 6)
        val full: LazyGridItemSpanScope.() -> GridItemSpan = { GridItemSpan(maxLineSpan) }
        PullToRefreshBox(state.refreshing, { state.refresh(loggedIn) }, Modifier.fillMaxSize()) {
            LazyVerticalGrid(
                state = state.grid,
                columns = GridCells.Fixed(columns),
                contentPadding = PaddingValues(start = NekoSpace.lg, end = NekoSpace.lg, bottom = NekoSpace.xl),
                horizontalArrangement = Arrangement.spacedBy(NekoSpace.md),
                verticalArrangement = Arrangement.spacedBy(NekoSpace.lg),
                modifier = Modifier.fillMaxSize()
            ) {
                item(key = "header", span = full) { header() }
                item(key = "following", span = full) { FollowingRow(state.following, loggedIn, onOpenRoom, onOpenUp, onLogin, bleed) }
                item(key = "areas", span = full) { AreaRows(state, bleed) }
                items(rooms, key = { it.roomId }) { room ->
                    LiveGridCard(
                        room, { onOpenRoom(room.roomId) }, onOpenUp,
                        onHide = {
                            LivePrefs.hide(room.uid)
                            toast(context, tr("以后不再推荐这位主播"))
                        }
                    )
                }
                val list = state.rooms
                when {
                    list.items.isEmpty() && list.loading -> items(columns * 3) { VideoGridCardSkeleton() }
                    list.items.isEmpty() && list.error != null -> item(span = full) {
                        VideoEmptyState(Icons.Outlined.ErrorOutline, tr("加载失败"), list.error, tr("重试"), list::reload)
                    }
                    list.items.isEmpty() && list.loaded -> item(span = full) {
                        VideoEmptyState(Icons.Outlined.LiveTv, tr("这里现在没人直播"))
                    }
                    list.items.isNotEmpty() -> item(key = "end", span = full) { PagedEnd(list, "") }
                }
            }
        }
    }
}

@Composable
private fun FollowingRow(
    rooms: List<LiveCard>?, loggedIn: Boolean,
    onOpenRoom: (Long) -> Unit, onOpenUp: (Long) -> Unit, onLogin: () -> Unit, bleed: Modifier
) {
    val note = MaterialTheme.typography.bodySmall
    val tone = MaterialTheme.colorScheme.onSurfaceVariant
    Column {
        SectionHeader(tr("我关注的正在直播"))
        when {
            !loggedIn -> TextButton(onClick = onLogin) { Text(tr("登录后看看关注的人谁在直播")) }
            rooms == null -> Text(tr("加载中…"), style = note, color = tone)
            rooms.isEmpty() -> Text(tr("关注的主播现在都没开播"), style = note, color = tone)
            else -> LazyRow(
                bleed, horizontalArrangement = Arrangement.spacedBy(NekoSpace.md), contentPadding = PaddingValues(horizontal = NekoSpace.lg)
            ) {
                items(rooms, key = { it.roomId }) { LiveGridCard(it, { onOpenRoom(it.roomId) }, onOpenUp, Modifier.width(180.dp)) }
            }
        }
    }
}

@Composable
private fun AreaRows(state: LiveHomeState, bleed: Modifier) {
    val row = Arrangement.spacedBy(NekoSpace.sm)
    val edges = PaddingValues(horizontal = NekoSpace.lg)
    Column(Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        LazyRow(bleed, horizontalArrangement = row, contentPadding = edges) {
            item { VideoChip(tr("推荐"), state.parent == null) { state.choose(null) } }
            items(state.areas, key = { it.id }) { area ->
                VideoChip(area.name, state.parent?.id == area.id) { state.choose(area) }
            }
        }
        val children = state.parent?.children.orEmpty()
        if (children.isNotEmpty()) LazyRow(bleed, horizontalArrangement = row, contentPadding = edges) {
            item { VideoChip(tr("全部"), state.child == null) { state.chooseChild(null) } }
            items(children, key = { it.id }) { area ->
                VideoChip(area.name, state.child?.id == area.id) { state.chooseChild(area) }
            }
        }
    }
}
