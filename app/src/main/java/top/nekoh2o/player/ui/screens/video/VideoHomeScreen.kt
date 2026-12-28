package top.nekoh2o.player.ui.screens.video

import top.nekoh2o.player.ui.Immersive
import top.nekoh2o.player.ui.components.ScreenHeader


import androidx.compose.foundation.lazy.grid.itemsIndexed
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.material3.Surface
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.lazy.grid.GridCells
import androidx.compose.foundation.lazy.grid.GridItemSpan
import androidx.compose.foundation.lazy.grid.LazyVerticalGrid
import androidx.compose.foundation.lazy.grid.items
import androidx.compose.foundation.lazy.grid.LazyGridState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import top.nekoh2o.player.ui.theme.NekoRadius
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.BiliAccount
import top.nekoh2o.player.data.bilibili.BiliSession
import top.nekoh2o.player.data.bilibili.MessageSession
import top.nekoh2o.player.data.bilibili.VideoItem
import top.nekoh2o.player.data.repo.VideoCategory
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.store.VideoHistoryStore
import top.nekoh2o.player.data.store.VideoSettings
import top.nekoh2o.player.data.store.VideoSettingsStore
import top.nekoh2o.player.ui.screens.cloud.CloudFilesScreen
import top.nekoh2o.player.ui.screens.video.live.LiveHome
import top.nekoh2o.player.ui.screens.video.live.LiveHomeState
import top.nekoh2o.player.ui.screens.video.live.LivePages
import top.nekoh2o.player.ui.screens.video.live.LiveRoomScreen
import top.nekoh2o.player.ui.theme.NekoSpace
import top.nekoh2o.player.i18n.NekoI18n.tr

sealed interface VideoRoute {
    data object Home : VideoRoute
    data class Search(val query: String) : VideoRoute
    data class Detail(val bvid: String, val start: VideoStart = VideoStart()) : VideoRoute
    data object Profile : VideoRoute
    data class Up(val mid: Long) : VideoRoute
    data class Library(val kind: LibraryKind) : VideoRoute
    data class Live(val roomId: Long) : VideoRoute
    data class Read(val id: Long) : VideoRoute
    data object Messages : VideoRoute
    /** 只记是谁，消息内容不存。 */
    data class Chat(val mid: Long) : VideoRoute
}

@Composable
fun VideoScreen(onLogin: (() -> Unit)? = null) {
    val context = LocalContext.current
    val repo = VideoPages.repo
    val settingsStore = remember { VideoSettingsStore(context) }
    val history = remember { VideoHistoryStore(context) }
    val settings by settingsStore.state.collectAsState()
    val account by BiliSession.account.collectAsState()

    // 用可保存的字符串镜像路由栈，转屏/Activity 重建后还能回到原来的页面
    var savedStack by rememberSaveable { mutableStateOf("home") }
    val routeStack = remember {
        mutableStateListOf<VideoRoute>().apply {
            addAll(savedStack.split('|').map(::decodeVideoRoute).ifEmpty { listOf(VideoRoute.Home) })
        }
    }
    val route: VideoRoute = routeStack.last()
    fun syncStack() {
        savedStack = routeStack.joinToString("|", transform = ::encodeVideoRoute)
    }
    val scope = rememberCoroutineScope()
    // 各页的列表和滚动位置跟着路由走，看完视频返回时还在原处
    val pageStates = remember { HashMap<VideoRoute, Any>() }
    fun push(next: VideoRoute) {
        // 以后再回到这个视频时接着看到的地方放，不再跳回当初点进来的位置
        (routeStack.last() as? VideoRoute.Detail)?.let { routeStack[routeStack.lastIndex] = VideoRoute.Detail(it.bvid) }
        if (next != routeStack.last()) routeStack.add(next)
        syncStack()
    }
    fun pop() {
        if (routeStack.size > 1) {
            val left = routeStack.removeAt(routeStack.lastIndex)
            if (left !in routeStack) pageStates.remove(left)
            // 返回就是不看了：停掉并记住进度，不留在底部小播放器里接着放
            if ((left is VideoRoute.Detail || left is VideoRoute.Live) && !settings.player.keepPlaying) VideoNow.close()
        }
        syncStack()
    }
    val openVideo = { bvid: String -> push(VideoRoute.Detail(bvid)) }
    val openUp = { mid: Long -> if (mid != 0L) push(VideoRoute.Up(mid)) }
    val openRoom = { room: Long -> if (room != 0L) push(VideoRoute.Live(room)) }
    val openArticle = { id: Long -> push(VideoRoute.Read(id)) }
    var showLogin by remember { mutableStateOf(false) }
    var showCloud by remember { mutableStateOf(false) }
    var showDanmakuSheet by remember { mutableStateOf(false) }
    var showPlayerSheet by remember { mutableStateOf(false) }
    var historyVersion by remember { mutableIntStateOf(0) }

    BackHandler(enabled = routeStack.size > 1) { pop(); historyVersion++ }

    // 本机保存的登录态可能早已过期，进视频页时向服务端确认一次
    LaunchedEffect(Unit) { repo.refreshAccount() }

    // 别处要求打开的视频：已经打开着就跳到指定位置，不在它的页面上就过去
    LaunchedEffect(VideoNow.openRequest) {
        val wanted = VideoNow.openRequest ?: return@LaunchedEffect
        VideoNow.openRequest = null
        if (wanted.fresh) VideoNow.reopen(context, wanted.bvid, wanted.start, repo)
        else VideoNow.session?.takeIf { it.bvid == wanted.bvid }?.continueFrom(wanted.start)
        if ((routeStack.last() as? VideoRoute.Detail)?.bvid != wanted.bvid) push(VideoRoute.Detail(wanted.bvid, wanted.start))
    }
    LaunchedEffect(VideoNow.liveRequest) {
        openRoom(VideoNow.liveRequest ?: return@LaunchedEffect)
        VideoNow.liveRequest = null
    }
    // 合集自动放到下一集：页面跟着换，返回时不用一集一集退
    val playing = VideoNow.session?.bvid
    LaunchedEffect(playing) {
        val top = routeStack.last() as? VideoRoute.Detail ?: return@LaunchedEffect
        if (playing != null && VideoNow.pageVisible && top.bvid != playing) {
            routeStack[routeStack.lastIndex] = VideoRoute.Detail(playing)
            syncStack()
        }
    }
    val home = VideoPages.home

    val feedback = remember { VideoFeedback(context, scope, repo) }
    val openChat = { mid: Long, session: MessageSession? ->
        if (!account.isLogin) showLogin = true
        else {
            pageStates.getOrPut(VideoRoute.Chat(mid)) { ChatState(session ?: MessageSession(mid), repo, scope, { readPicture(context, it) }) }
            push(VideoRoute.Chat(mid))
        }
    }

    CompositionLocalProvider(LocalVideoFeedback provides feedback.takeIf { route is VideoRoute.Home || route is VideoRoute.Detail }) {
    Box(Modifier.fillMaxSize()) {
        when (val r = route) {
            VideoRoute.Home -> VideoHomeContent(
                state = home,
                account = account,
                history = history,
                historyVersion = historyVersion,
                onOpenVideo = { bvid, start, cid -> push(VideoRoute.Detail(bvid, VideoStart(start, cid))) },
                onOpenUp = openUp,
                live = LivePages.home(repo),
                onOpenRoom = openRoom,
                onOpenSearch = { q -> push(VideoRoute.Search(q)) },
                onOpenProfile = { push(VideoRoute.Profile) },
                onLogin = {
                    if (account.isLogin) {
                        push(VideoRoute.Profile)
                    } else {
                        showLogin = true
                    }
                }
            )
            VideoRoute.Profile -> VideoProfileScreen(
                account = account,
                repo = repo,
                history = history,
                historyVersion = historyVersion,
                onBack = { pop(); historyVersion++ },
                onLogin = { showLogin = true },
                onOpenVideo = openVideo,
                onOpenLibrary = { push(VideoRoute.Library(it)) },
                onOpenUploads = { openUp(account.mid) },
                onOpenCloudFiles = { showCloud = true },
                onOpenMessages = { push(VideoRoute.Messages) },
                onOpenPlayerSettings = { showPlayerSheet = true },
                onOpenDanmakuSettings = { showDanmakuSheet = true },
                onChanged = { historyVersion++ }
            )
            is VideoRoute.Search -> VideoSearchScreen(
                state = pageStates.getOrPut(r) { SearchPageState(r.query, repo, scope) } as SearchPageState,
                onBack = { pop() },
                onOpenVideo = openVideo,
                onOpenUp = openUp,
                onOpenRoom = openRoom,
                onOpenArticle = openArticle
            )
            is VideoRoute.Live -> LiveRoomScreen(
                roomId = r.roomId,
                settings = settings,
                repo = repo,
                loggedIn = account.isLogin,
                onBack = { pop() },
                onOpenVideo = openVideo,
                onOpenUp = openUp,
                onLogin = { showLogin = true },
                onOpenDanmakuSettings = { showDanmakuSheet = true },
                onToggleDanmaku = { on -> settingsStore.update { it.copy(danmaku = it.danmaku.copy(enabled = on)) } }
            )
            is VideoRoute.Read -> ArticleScreen(
                state = pageStates.getOrPut(r) { ArticlePageState(r.id, repo, scope) } as ArticlePageState,
                onBack = { pop() },
                onOpenVideo = openVideo,
                onOpenUp = openUp,
                onOpenArticle = openArticle,
                onOpenRoom = openRoom
            )
            is VideoRoute.Up -> VideoUpScreen(
                state = pageStates.getOrPut(r) { UpPageState(r.mid, repo, scope) } as UpPageState,
                loggedIn = account.isLogin,
                onBack = { pop() },
                onLogin = { showLogin = true },
                onOpenVideo = openVideo,
                onOpenUp = openUp,
                onOpenRoom = openRoom,
                onMessage = { openChat(r.mid, null) }
            )
            VideoRoute.Messages -> VideoMessagesScreen(
                state = pageStates.getOrPut(r) { MessageListState(repo, scope) } as MessageListState,
                loggedIn = account.isLogin,
                onBack = { pop() },
                onLogin = { showLogin = true },
                onOpen = { openChat(it.peer, it) }
            )
            is VideoRoute.Chat -> VideoChatScreen(
                state = pageStates.getOrPut(r) { ChatState(MessageSession(r.mid), repo, scope, { readPicture(context, it) }) } as ChatState,
                onBack = { pop() },
                onOpenUp = openUp,
                onOpenVideo = openVideo
            )
            is VideoRoute.Library -> VideoLibraryScreen(
                state = pageStates.getOrPut(r) { LibraryState(r.kind, account.mid, repo, scope) } as LibraryState,
                onBack = { pop() },
                onOpenVideo = { bvid, start -> push(VideoRoute.Detail(bvid, start)) },
                onOpenUp = openUp
            )
            is VideoRoute.Detail -> VideoDetailScreen(
                bvid = r.bvid,
                start = r.start,
                settings = settings,
                repo = repo,
                account = account,
                onBack = { pop(); historyVersion++ },
                onOpenVideo = openVideo,
                onOpenUp = openUp,
                onLogin = { showLogin = true },
                onOpenDanmakuSettings = { showDanmakuSheet = true },
                onOpenPlayerSettings = { showPlayerSheet = true },
                onToggleDanmaku = { on -> settingsStore.update { it.copy(danmaku = it.danmaku.copy(enabled = on)) } },
                onToggleAutoPlay = { on -> settingsStore.update { it.copy(player = it.player.copy(autoPlayNext = on)) } },
                onSubtitle = { track ->
                    settingsStore.update {
                        it.copy(player = it.player.copy(subtitles = track != null, subtitleLanguage = track?.takeIf { t -> t.cues == null }?.family ?: it.player.subtitleLanguage))
                    }
                }
            )
        }
    }
    }

    // 缩在系统小窗里时只留画面，回来再接着显示
    if (Immersive.pip) return
    if (showCloud) {
        Dialog(
            onDismissRequest = { showCloud = false },
            properties = DialogProperties(usePlatformDefaultWidth = false, decorFitsSystemWindows = false)
        ) {
            Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                CloudFilesScreen(
                    onBack = { showCloud = false },
                    // 登录会跳到浏览器，先关掉云存储，回来时停在视频页
                    onLogin = onLogin?.let { login -> { showCloud = false; login() } }
                )
            }
        }
    }

    if (showDanmakuSheet) {
        DanmakuSettingsSheet(
            settings = settings,
            onChange = { settingsStore.save(it) },
            onReset = { settingsStore.resetDanmaku() },
            onDismiss = { showDanmakuSheet = false }
        )
    }
    if (showPlayerSheet) {
        PlayerSettingsSheet(
            settings = settings,
            onChange = { settingsStore.save(it) },
            onReset = { settingsStore.resetPlayer() },
            onDismiss = { showPlayerSheet = false }
        )
    }
    if (showLogin) {
        VideoLoginScreen(
            repo = repo,
            onClose = { showLogin = false },
            onLoggedIn = {
                showLogin = false
                historyVersion++
            }
        )
    }
}

/** 首页推荐流；由 [VideoPages] 保管，看完视频、切了标签回来都还在原来的分区和位置。 */
@Stable
class HomeFeedState(private val repo: VideoRepository, private val scope: CoroutineScope) {
    var category by mutableStateOf(VideoCategory.RECOMMEND)
        private set
    var items by mutableStateOf<List<VideoItem>>(emptyList())
        private set
    var hasMore by mutableStateOf(true)
        private set
    var loading by mutableStateOf(false)
        private set
    var refreshing by mutableStateOf(false)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    val grid = LazyGridState()
    private var page = 1
    private var job: Job? = null
    private var loadedFor: Pair<VideoCategory, Boolean>? = null
    /** 内容该换新的了：变一次，页面就从头加载一次。 */
    var generation by mutableIntStateOf(0)
        private set

    /** 重新打开软件：页面显示出来时换一批新的。 */
    fun expire() {
        if (loadedFor == null) return
        loadedFor = null
        generation++
    }

    /** 第一次显示、换分区或登录状态变了才重新加载。 */
    fun show(next: VideoCategory, loggedIn: Boolean) {
        category = next
        // 直播分区的内容不归这里管
        if (next == VideoCategory.STREAM) return
        if (loadedFor == next to loggedIn) return
        loadedFor = next to loggedIn
        items = emptyList()
        grid.requestScrollToItem(0)
        load(true)
    }

    fun refresh() {
        refreshing = true
        load(true)
    }

    fun load(reset: Boolean) {
        if (!reset && (loading || !hasMore)) return
        job?.cancel()
        error = null
        if (category == VideoCategory.FOLLOW && !BiliSession.isLogin()) {
            items = emptyList()
            hasMore = false
            loading = false
            refreshing = false
            return
        }
        if (reset) hasMore = true
        loading = true
        val target = if (reset) 1 else page + 1
        job = scope.launch {
            attempt { repo.feed(category, target) }
                .onSuccess { data ->
                    val merged = (if (reset) data.items else items + data.items).distinctBy { it.bvid }
                    // 翻页没带回任何新视频就视为到底，避免自动加载空转
                    hasMore = data.hasMore && (reset || merged.size > items.size)
                    items = merged
                    page = target
                }
                .onFailure { error = it.message ?: tr("加载失败") }
            loading = false
            refreshing = false
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun VideoHomeContent(
    state: HomeFeedState,
    account: BiliAccount,
    history: VideoHistoryStore,
    historyVersion: Int,
    onOpenVideo: (bvid: String, startMs: Long, cid: Long) -> Unit,
    onOpenUp: (Long) -> Unit,
    onOpenSearch: (String) -> Unit,
    onOpenProfile: () -> Unit,
    onLogin: () -> Unit,
    live: LiveHomeState? = null,
    onOpenRoom: (Long) -> Unit = {}
) {
    val chips = rememberLazyListState()
    if (state.category == VideoCategory.STREAM && live != null) {
        val bleed = Modifier.bleed(NekoSpace.lg)
        LiveHome(live, account.isLogin, onOpenRoom, onOpenUp, onLogin, bleed) {
            Column(bleed) {
                HomeHeader(account, onSearch = { onOpenSearch("") }, onLogin = onLogin)
                CategoryRow(state, account.isLogin, chips, Modifier.padding(top = NekoSpace.lg))
            }
        }
        return
    }
    val category = state.category
    val items = state.items
    val shown = items.withoutHidden()
    val loading = state.loading
    val error = state.error
    val hasMore = state.hasMore
    val gridState = state.grid
    var resume by remember { mutableStateOf(history.resumeCandidates(8)) }
    // 「关注」分区未登录时不发请求，直接给登录入口，而不是显示成一次加载失败
    val needsLogin = category == VideoCategory.FOLLOW && !account.isLogin

    LaunchedEffect(account.isLogin, state.generation) { state.show(state.category, account.isLogin) }
    LaunchedEffect(historyVersion) { resume = history.resumeCandidates(8) }

    // 滑到接近底部时自动加载下一页
    val nearEnd by remember(gridState) {
        derivedStateOf {
            val info = gridState.layoutInfo
            val last = info.visibleItemsInfo.lastOrNull()?.index ?: -1
            info.totalItemsCount > 0 && last >= info.totalItemsCount - 5
        }
    }
    LaunchedEffect(nearEnd, loading, hasMore, error) {
        if (nearEnd && !loading && hasMore && error == null && items.isNotEmpty()) state.load(false)
    }

    BoxWithConstraints(Modifier.fillMaxSize()) {
        // 手机两列；平板、折叠屏和横屏按宽度多排几列，卡片不至于被拉得过大
        val columns = (maxWidth / 180.dp).toInt().coerceIn(2, 6)
        val fullSpan: androidx.compose.foundation.lazy.grid.LazyGridItemSpanScope.() -> GridItemSpan =
            { GridItemSpan(maxLineSpan) }
        PullToRefreshBox(
            isRefreshing = state.refreshing,
            onRefresh = {
                resume = history.resumeCandidates(8)
                state.refresh()
            },
            modifier = Modifier.fillMaxSize()
        ) {
            LazyVerticalGrid(
                state = gridState,
                columns = GridCells.Fixed(columns),
                contentPadding = PaddingValues(start = NekoSpace.lg, end = NekoSpace.lg, bottom = NekoSpace.xl),
                horizontalArrangement = Arrangement.spacedBy(NekoSpace.md),
                verticalArrangement = Arrangement.spacedBy(NekoSpace.lg),
                modifier = Modifier.fillMaxSize()
            ) {
                item(span = fullSpan) {
                    Box(Modifier.bleed(NekoSpace.lg)) {
                        HomeHeader(account, onSearch = { onOpenSearch("") }, onLogin = onLogin)
                    }
                }
                item(span = fullSpan) {
                    CategoryRow(state, account.isLogin, chips, Modifier.bleed(NekoSpace.lg))
                }
                if (resume.isNotEmpty()) {
                    item(span = fullSpan) {
                        Column(Modifier.bleed(NekoSpace.lg)) {
                            Row(
                                Modifier.fillMaxWidth().padding(start = NekoSpace.lg, end = NekoSpace.sm),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Text(
                                    tr("继续观看"),
                                    style = MaterialTheme.typography.titleMedium,
                                    fontWeight = FontWeight.SemiBold,
                                    modifier = Modifier.weight(1f)
                                )
                                TextButton(onClick = onOpenProfile) {
                                    Text(tr("全部"), color = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                            }
                            LazyRow(
                                horizontalArrangement = Arrangement.spacedBy(NekoSpace.md),
                                contentPadding = PaddingValues(horizontal = NekoSpace.lg)
                            ) {
                                items(resume, key = { it.bvid }) { entry ->
                                    Column(
                                        Modifier
                                            .width(200.dp)
                                            .clip(RoundedCornerShape(NekoRadius.card))
                                            .clickable { onOpenVideo(entry.bvid, entry.positionMs, entry.cid) }
                                    ) {
                                        val item = VideoItem(
                                            bvid = entry.bvid,
                                            aid = entry.aid,
                                            title = entry.title,
                                            cover = entry.cover,
                                            upName = entry.upName,
                                            durationSec = entry.durationSec
                                        )
                                        VideoCover(item, Modifier.fillMaxWidth(), entry.progress)
                                        Spacer(Modifier.height(NekoSpace.sm))
                                        Text(
                                            entry.title,
                                            style = MaterialTheme.typography.bodyMedium,
                                            color = MaterialTheme.colorScheme.onSurface,
                                            maxLines = 1,
                                            overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
                item(span = fullSpan) {
                    SectionHeader(
                        title = when (category) {
                            VideoCategory.RECOMMEND -> tr("为你推荐")
                            VideoCategory.FOLLOW -> tr("关注动态")
                            VideoCategory.HOT -> tr("热门")
                            else -> tr(category.label)
                        }
                    )
                }

                when {
                    needsLogin -> item(span = fullSpan) {
                        VideoEmptyState(
                            icon = Icons.Outlined.Movie,
                            title = tr("登录后查看关注动态"),
                            message = tr("关注喜欢的 UP 主，新投稿会出现在这里"),
                            action = tr("去登录"),
                            onAction = onLogin
                        )
                    }
                    error != null && items.isEmpty() -> item(span = fullSpan) {
                        VideoEmptyState(
                            icon = Icons.Outlined.ErrorOutline,
                            title = tr("加载失败"),
                            message = error,
                            action = tr("重试"),
                            onAction = { state.load(true) }
                        )
                    }
                    // 首屏和切换分区时先铺占位卡片，内容到达后原位替换，页面不会跳
                    items.isEmpty() && loading -> items(columns * 3) { VideoGridCardSkeleton() }
                    items.isEmpty() -> item(span = fullSpan) {
                        VideoEmptyState(
                            icon = Icons.Outlined.Movie,
                            title = if (category == VideoCategory.FOLLOW) tr("关注的 UP 主还没有新投稿") else tr("这里还没有内容"),
                            message = if (category == VideoCategory.FOLLOW) tr("关注喜欢的 UP 主，新投稿会出现在这里") else null
                        )
                    }
                }

                items(shown, key = { it.bvid }) { video ->
                    VideoGridCard(item = video, onClick = { onOpenVideo(video.bvid, 0L, 0L) }, onOpenUp = onOpenUp)
                }

                if (items.isNotEmpty()) {
                    item(span = fullSpan) {
                        Box(
                            Modifier.fillMaxWidth().heightIn(min = 48.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            when {
                                loading -> CircularProgressIndicator(
                                    color = MaterialTheme.colorScheme.primary,
                                    strokeWidth = 2.dp,
                                    modifier = Modifier.size(22.dp)
                                )
                                error != null -> TextButton(onClick = { state.load(false) }) {
                                    Text(tr("加载失败，点击重试"))
                                }
                                !hasMore -> Text(
                                    tr("— 已经到底啦 —"),
                                    style = MaterialTheme.typography.bodySmall,
                                    color = MaterialTheme.colorScheme.onSurfaceVariant
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CategoryRow(state: HomeFeedState, loggedIn: Boolean, scroll: LazyListState, modifier: Modifier) = LazyRow(
    state = scroll,
    horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm),
    contentPadding = PaddingValues(horizontal = NekoSpace.lg),
    modifier = modifier
) {
    items(VideoCategory.entries) { c -> VideoChip(tr(c.label), c == state.category) { state.show(c, loggedIn) } }
}

/** 让整行内容越过网格的左右内边距、贴到屏幕两侧（标题栏和横向滚动条用）。 */
internal fun Modifier.bleed(horizontal: Dp): Modifier = layout { measurable, constraints ->
    val extra = horizontal.roundToPx()
    val width = constraints.maxWidth + extra * 2
    val placeable = measurable.measure(constraints.copy(minWidth = width, maxWidth = width))
    layout(constraints.maxWidth, placeable.height) { placeable.place(-extra, 0) }
}

@Composable
private fun HomeHeader(account: BiliAccount, onSearch: () -> Unit, onLogin: () -> Unit) {
    ScreenHeader(tr("视频")) {
        IconButton(onClick = onSearch) {
            Icon(Icons.Filled.Search, tr("搜索"), tint = MaterialTheme.colorScheme.onSurface)
        }
        val accountLabel = if (account.isLogin) tr("B 站账号") else tr("登录")
        IconButton(
            onClick = onLogin,
            modifier = Modifier.semantics { contentDescription = accountLabel }
        ) {
            Avatar(account.face, 32.dp)
        }
    }
}


private fun encodeVideoRoute(route: VideoRoute): String = when (route) {
    VideoRoute.Home -> "home"
    VideoRoute.Profile -> "profile"
    is VideoRoute.Search -> "search:" + java.net.URLEncoder.encode(route.query, "UTF-8")
    is VideoRoute.Detail -> "detail:${route.bvid}:${route.start.positionMs}:${route.start.cid}:${route.start.page}"
    is VideoRoute.Up -> "up:${route.mid}"
    is VideoRoute.Library -> "library:${route.kind.name}"
    is VideoRoute.Live -> "live:${route.roomId}"
    is VideoRoute.Read -> "read:${route.id}"
    VideoRoute.Messages -> "messages"
    is VideoRoute.Chat -> "chat:${route.mid}"
}

private fun decodeVideoRoute(code: String): VideoRoute {
    val parts = code.split(':')
    return when (parts.firstOrNull()) {
        "profile" -> VideoRoute.Profile
        "search" -> VideoRoute.Search(
            parts.getOrNull(1)?.let { java.net.URLDecoder.decode(it, "UTF-8") }.orEmpty()
        )
        "detail" -> VideoRoute.Detail(
            bvid = parts.getOrNull(1).orEmpty(),
            start = VideoStart(
                positionMs = parts.getOrNull(2)?.toLongOrNull() ?: 0L,
                cid = parts.getOrNull(3)?.toLongOrNull() ?: 0L,
                page = parts.getOrNull(4)?.toIntOrNull() ?: 0
            )
        )
        "live" -> VideoRoute.Live(parts.getOrNull(1)?.toLongOrNull() ?: 0L)
        "read" -> VideoRoute.Read(parts.getOrNull(1)?.toLongOrNull() ?: 0L)
        "messages" -> VideoRoute.Messages
        "chat" -> VideoRoute.Chat(parts.getOrNull(1)?.toLongOrNull() ?: 0L)
        "up" -> VideoRoute.Up(parts.getOrNull(1)?.toLongOrNull() ?: 0L)
        "library" -> VideoRoute.Library(
            LibraryKind.entries.firstOrNull { it.name == parts.getOrNull(1) } ?: LibraryKind.HISTORY
        )
        else -> VideoRoute.Home
    }
}
