package top.nekoh2o.player.ui.nav

import kotlinx.coroutines.flow.StateFlow
import top.nekoh2o.player.ui.PlaybackProgress

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.compose.ui.unit.sp
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.OndemandVideo
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.OndemandVideo
import androidx.compose.material.icons.filled.ChatBubble
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.LibraryMusic
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.filled.Person
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.foundation.Image
import androidx.compose.ui.draw.clip
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.AppPage
import top.nekoh2o.player.AppPages
import top.nekoh2o.player.SocialDeepLink
import top.nekoh2o.player.SocialDeepLinks
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.a11y.clickableRow
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.R
import top.nekoh2o.player.ui.components.LocalSongExtras
import top.nekoh2o.player.ui.components.LocalSongShareHandler
import top.nekoh2o.player.ui.components.songArtist
import top.nekoh2o.player.ui.local.LocalSongMenu
import top.nekoh2o.player.ui.components.ReadableContentWidth
import top.nekoh2o.player.ui.festival.Festival
import top.nekoh2o.player.ui.screens.HomeScreen
import top.nekoh2o.player.ui.screens.LibraryTab
import top.nekoh2o.player.ui.screens.MineScreen
import top.nekoh2o.player.ui.screens.MusicScreen
import top.nekoh2o.player.ui.screens.AddToPlaylistDialog
import top.nekoh2o.player.ui.screens.video.LocalVideoMusic
import top.nekoh2o.player.ui.screens.video.VideoMusicActions
import top.nekoh2o.player.ui.screens.video.VideoNow
import top.nekoh2o.player.ui.screens.video.live.LiveMiniPlayer
import top.nekoh2o.player.ui.screens.video.VideoRequest
import top.nekoh2o.player.ui.screens.video.VideoScreen
import top.nekoh2o.player.ui.screens.video.VideoSession
import top.nekoh2o.player.ui.screens.video.biliImage
import top.nekoh2o.player.ui.screens.video.biliThumbnail
import top.nekoh2o.player.ui.social.SocialScreen
import top.nekoh2o.player.ui.components.VideoWallpaper
import androidx.compose.ui.platform.LocalConfiguration
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.withTimeoutOrNull
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.Immersive
import top.nekoh2o.player.ui.theme.NekoSpace

enum class Tab(private val rawLabel: String, val icon: ImageVector, val selectedIcon: ImageVector) {
    HOME("主页", Icons.Outlined.Home, Icons.Filled.Home),
    MUSIC("音乐", Icons.Outlined.LibraryMusic, Icons.Filled.LibraryMusic),
    VIDEO("视频", Icons.Outlined.OndemandVideo, Icons.Filled.OndemandVideo),
    SOCIAL("社区", Icons.Outlined.ChatBubbleOutline, Icons.Filled.ChatBubble),
    MINE("我的", Icons.Outlined.Person, Icons.Filled.Person);

    val label: String get() = tr(rawLabel)
}

@Composable
fun MainScaffold(
    vm: PlayerViewModel,
    /** 全屏播放器盖在主界面上时，提示条由外面在最上层再显示一份。 */
    snackbar: SnackbarHostState,
    festival: Festival,
    /** 全屏播放器盖在主界面上，下面不用再刷新。 */
    covered: Boolean,
    onOpenFullPlayer: () -> Unit,
    onStartSsoLogin: () -> Unit
) {
    val state by vm.ui.collectAsState()
    val socialState by vm.socialVm.state.collectAsState()
    val localMedia by vm.localMedia.state.collectAsState()
    val pendingDeepLink by SocialDeepLinks.pending.collectAsState()
    var tab by rememberSaveable { mutableStateOf(Tab.HOME) }
    var libraryTab by rememberSaveable { mutableStateOf(LibraryTab.HISTORY) }

    LaunchedEffect(state.toast) {
        state.toast?.let {
            snackbar.showSnackbar(it)
            vm.clearToast()
        }
    }

    LaunchedEffect(socialState.toast) {
        socialState.toast?.let {
            snackbar.showSnackbar(it)
            vm.socialVm.clearToast()
        }
    }

    LaunchedEffect(socialState.frameGift) {
        if (socialState.frameGift == null) return@LaunchedEffect
        val answer = snackbar.showSnackbar(
            tr("收到一个元旦头像框，已经戴上了"), actionLabel = tr("去看看"), duration = SnackbarDuration.Long
        )
        if (answer == SnackbarResult.ActionPerformed) vm.socialVm.openMyProfile()
        vm.socialVm.clearFrameGift()
    }

    LaunchedEffect(state.loggedIn, state.user?.id) {
        if (state.loggedIn) vm.socialVm.start(state.user?.id.orEmpty()) else vm.socialVm.stop()
    }

    var cloudShare by rememberSaveable { mutableStateOf<String?>(null) }
    var cloudQuota by rememberSaveable { mutableStateOf(false) }
    var cloudSponsor by rememberSaveable { mutableStateOf(false) }
    LaunchedEffect(pendingDeepLink, state.loggedIn, socialState.started) {
        val link = pendingDeepLink ?: return@LaunchedEffect
        when (link) {
            is SocialDeepLink.Cloud -> {
                tab = Tab.MINE
                cloudShare = link.token
                SocialDeepLinks.consume()
            }
            is SocialDeepLink.Share -> {
                tab = Tab.SOCIAL
                vm.socialVm.openShareToken(link.token)
                SocialDeepLinks.consume()
            }
            is SocialDeepLink.Chat -> {
                tab = Tab.SOCIAL
                if (state.loggedIn) {
                    vm.socialVm.openChat(link.peerId)
                    SocialDeepLinks.consume()
                }
            }
            is SocialDeepLink.User -> {
                tab = Tab.SOCIAL
                if (state.loggedIn) {
                    vm.socialVm.openProfile(link.userId)
                    SocialDeepLinks.consume()
                }
            }
            is SocialDeepLink.Notices, is SocialDeepLink.Item -> {
                tab = Tab.SOCIAL
                // 冷启动时社区还没连上，这时打开的弹窗会被清掉
                if (state.loggedIn && socialState.started) {
                    val community = vm.socialVm.community
                    if (link is SocialDeepLink.Item) community.openItem(link.id) else community.openNotices()
                    SocialDeepLinks.consume()
                }
            }
        }
    }

    fun select(target: Tab) {
        tab = target
        if (target == Tab.MUSIC && state.recSongs.isEmpty()) vm.loadRecommend()
    }

    LaunchedEffect(Unit) { vm.socialVm.chatOpened.collect { select(Tab.SOCIAL) } }

    val videoRequest = VideoNow.openRequest
    LaunchedEffect(videoRequest) { if (videoRequest != null) select(Tab.VIDEO) }
    val liveRequest = VideoNow.liveRequest
    LaunchedEffect(liveRequest) { if (liveRequest != null) select(Tab.VIDEO) }

    // 从小组件、快捷开关和通知点进来。去音乐页和「我的」的，由那一页接着打开
    val wanted = AppPages.request
    LaunchedEffect(wanted) {
        when (wanted) {
            null -> return@LaunchedEffect
            AppPage.PLAYER -> {
                vm.socialVm.closePanels()
                vm.localMedia.closeVideo()
                // 刚打开软件时，上次的歌要过一会儿才放回来
                if (withTimeoutOrNull(5000) { vm.ui.first { it.current != null } } != null) onOpenFullPlayer()
                AppPages.request = null
                return@LaunchedEffect
            }
            AppPage.FAVORITES -> { libraryTab = LibraryTab.FAVORITES; select(Tab.MINE) }
            AppPage.STATS -> select(Tab.MINE)
            AppPage.DAILY, AppPage.SEARCH, AppPage.RECOGNIZE, AppPage.LISTEN -> select(Tab.MUSIC)
        }
        vm.uncover()
    }

    val window = LocalConfiguration.current
    LaunchedEffect(window.screenWidthDp, window.screenHeightDp, state.settings.landscapeMode) {
        // 开了「横屏模式」时刚打开还是竖的，等它转过来，免得白下一张竖屏的
        if (state.settings.landscapeMode && window.screenWidthDp < window.screenHeightDp) delay(1500)
        vm.wallpapers.reshape(window.screenWidthDp, window.screenHeightDp)
    }

    BoxWithConstraints(Modifier.fillMaxSize()) {
        val useRail = maxWidth >= 600.dp
        // 开了全局背景时铺壁纸并让 Scaffold 透明；控件透明度由 NekoTheme 统一处理
        val wallpaper = state.wallpaperUrl.takeIf { state.settings.globalBgEnabled }
        // 视频不做模糊，暂停时也不模糊，免得来回变
        val video = state.wallpaperVideo.takeIf { wallpaper != null }
        if (wallpaper != null) {
            AsyncImage(
                model = wallpaper,
                contentDescription = null,
                contentScale = ContentScale.Crop,
                modifier = Modifier.fillMaxSize().blur(if (video == null) state.settings.globalBlurRadius.dp else 0.dp)
            )
            if (video != null) {
                VideoWallpaper(video, paused = covered || Immersive.active || Immersive.pip || VideoNow.core?.isPlaying == true)
            }
            Box(
                Modifier.fillMaxSize()
                    .background(Color.Black.copy(alpha = state.settings.globalMaskAlpha))
            )
        }

        var addingSong by remember { mutableStateOf<Song?>(null) }
        val videoMusic = remember(vm) {
            object : VideoMusicActions {
                override fun listen(songs: List<Song>, index: Int, positionMs: Long) = vm.playAll(songs, index, positionMs)
                override fun openAsMusic(songs: List<Song>, index: Int, positionMs: Long) {
                    if (vm.listenToVideo(songs, index, positionMs)) onOpenFullPlayer()
                }
                override fun enqueue(songs: List<Song>) = vm.addAllToQueue(songs)
                override fun addToPlaylist(song: Song) { addingSong = song }
                override fun toggleFavorite(song: Song) = vm.toggleFav(song)
                override fun isFavorite(song: Song) = vm.isFav(song)
            }
        }
        CompositionLocalProvider(
            LocalSongShareHandler provides { song -> vm.socialVm.openShareComposer(song) },
            LocalSongExtras provides remember(vm, localMedia) { LocalSongMenu(vm.localMedia, localMedia) { vm.watchLocal(it) } },
            LocalVideoMusic provides videoMusic
        ) {
        MainLayout(
            tab = tab,
            useRail = useRail,
            immersive = Immersive.active,
            hideBottomBars = Immersive.videoPage,
            transparent = wallpaper != null,
            snackbar = snackbar,
            socialUnread = socialState.badge,
            onSelect = ::select,
            miniPlayer = {
                // 谁最后开始播就显示谁：有视频在后台时盖过歌曲，关掉视频再变回来
                val video = VideoNow.mini
                val live = VideoNow.miniLive
                if (live != null) LiveMiniPlayer(live, onOpen = { VideoNow.liveRequest = live.roomId }, onClose = VideoNow::close)
                else if (video != null) VideoMiniPlayer(
                    session = video,
                    // 和点歌曲一样打开播放器；互动视频要看画面选剧情，没法当音乐放，仍回视频页
                    onOpen = {
                        if (video.detail?.interactive == true) VideoNow.openRequest = VideoRequest(video.bvid)
                        else if (vm.continueAsMusic(video)) onOpenFullPlayer()
                    },
                    onClose = VideoNow::close
                ) else state.current?.let { song ->
                    MiniPlayer(
                        song = song,
                        isPlaying = state.isPlaying,
                        progressFlow = vm.playbackProgress,
                        onOpen = onOpenFullPlayer,
                        onToggle = vm::togglePlay,
                        onNext = vm::next
                    )
                }
            }
        ) {
            when (tab) {
                Tab.HOME -> HomeScreen(
                    vm = vm,
                    festival = festival,
                    visible = !covered,
                    onOpenFullPlayer = onOpenFullPlayer,
                    onBrowse = { select(Tab.MUSIC) },
                    onOpenLibrary = { libraryTab = it; select(Tab.MINE) },
                    onLogin = onStartSsoLogin,
                    onSeeCards = { cloudQuota = true; select(Tab.MINE) }
                )
                Tab.MUSIC -> MusicScreen(
                    vm,
                    visible = !covered,
                    onLogin = onStartSsoLogin,
                    onSponsor = { cloudSponsor = true; select(Tab.MINE) },
                    onOpenBiliVideo = { VideoNow.openRequest = VideoRequest(it) }
                )
                Tab.VIDEO -> VideoScreen(onLogin = onStartSsoLogin)
                Tab.SOCIAL -> SocialScreen(vm, onStartSsoLogin)
                Tab.MINE -> MineScreen(
                    vm = vm,
                    libraryTab = libraryTab,
                    onLibraryTab = { libraryTab = it },
                    onStartSsoLogin = onStartSsoLogin,
                    cloudShare = cloudShare,
                    onCloudShareOpened = { cloudShare = null },
                    cloudQuota = cloudQuota,
                    onCloudQuotaOpened = { cloudQuota = false },
                    cloudSponsor = cloudSponsor,
                    onCloudSponsorOpened = { cloudSponsor = false }
                )
            }
        }
        addingSong?.let { song -> AddToPlaylistDialog(vm, song) { addingSong = null } }
        }
    }
}

/** 主界面框架：窄屏底部导航，宽屏左侧导航栏；迷你播放器贴在导航上方。 */
@Composable
fun MainLayout(
    tab: Tab,
    useRail: Boolean,
    immersive: Boolean,
    /** 收起底部导航和迷你播放器，把高度让给页面内容；侧边导航不受影响。 */
    hideBottomBars: Boolean = false,
    transparent: Boolean,
    snackbar: SnackbarHostState,
    socialUnread: Int,
    onSelect: (Tab) -> Unit,
    miniPlayer: @Composable () -> Unit,
    content: @Composable () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val itemColors = NavigationBarItemDefaults.colors(
        selectedIconColor = colors.primary,
        selectedTextColor = colors.onSurface,
        indicatorColor = colors.primary.copy(alpha = 0.16f),
        unselectedIconColor = colors.onSurfaceVariant,
        unselectedTextColor = colors.onSurfaceVariant
    )
    val railColors = NavigationRailItemDefaults.colors(
        selectedIconColor = colors.primary,
        selectedTextColor = colors.onSurface,
        indicatorColor = colors.primary.copy(alpha = 0.16f),
        unselectedIconColor = colors.onSurfaceVariant,
        unselectedTextColor = colors.onSurfaceVariant
    )
    Scaffold(
        containerColor = when {
            immersive -> Color.Black
            transparent -> Color.Transparent
            else -> colors.background
        },
        snackbarHost = { if (!immersive) SnackbarHost(snackbar) },
        bottomBar = {
            // 宽屏用侧边导航，迷你播放器放到内容区底部（见下面），底栏整个不出现，
            // 底部内边距交给 Scaffold 按系统栏计算
            if (!immersive && !useRail && !hideBottomBars) {
                Column {
                    miniPlayer()
                    NavigationBar(
                        containerColor = colors.surfaceContainerLow,
                        tonalElevation = 0.dp
                    ) {
                        Tab.entries.forEach { t ->
                            NavigationBarItem(
                                selected = tab == t,
                                onClick = { onSelect(t) },
                                icon = {
                                    TabIcon(
                                        tab = t,
                                        selected = tab == t,
                                        unread = if (t == Tab.SOCIAL) socialUnread else 0
                                    )
                                },
                                label = { TabLabel(t.label) },
                                colors = itemColors
                            )
                        }
                    }
                }
            }
        }
    ) { pad ->
        // content() 只能有这一个调用点。视频全屏会切到 immersive：以前这里分成
        // 「沉浸 / 普通」两个分支各调一次 content()，切换时 Compose 会销毁旧分支里的整棵
        // 页面树再新建一棵——视频页的路由栈、播放器和 fullscreen 状态全部丢失，
        // 表现为「进全屏 → 横屏 → 立刻转回竖屏并退回视频首页」。
        Row(
            if (immersive) Modifier.fillMaxSize()
            else Modifier.padding(pad).consumeWindowInsets(pad)
        ) {
            if (useRail && !immersive) {
                NavigationRail(
                    Modifier.fillMaxHeight(),
                    containerColor = colors.surfaceContainerLow,
                    header = {
                        Image(
                            painterResource(R.mipmap.ic_launcher),
                            contentDescription = null,
                            modifier = Modifier
                                .padding(vertical = NekoSpace.lg)
                                .size(40.dp)
                                .clip(RoundedCornerShape(NekoRadius.card))
                        )
                    }
                ) {
                    Tab.entries.forEach { t ->
                        NavigationRailItem(
                            selected = tab == t,
                            onClick = { onSelect(t) },
                            icon = {
                                TabIcon(
                                    tab = t,
                                    selected = tab == t,
                                    unread = if (t == Tab.SOCIAL) socialUnread else 0
                                )
                            },
                            label = { TabLabel(t.label) },
                            colors = railColors,
                            modifier = Modifier.padding(vertical = NekoSpace.sm)
                        )
                    }
                }
            }
            // 宽屏（平板、手机横屏）：除视频外的页面限制在易读宽度内居中，列表不会横跨整块屏幕；
            // 视频首页的网格会按宽度自己加列，保持全宽。迷你播放器放在内容区底部，和内容对齐，
            // 不再横跨到导航栏下面。content() 仍然只有这一个调用点（见上面的注释）。
            Column(Modifier.weight(1f)) {
                val contentWidth = if (tab == Tab.VIDEO) Dp.Infinity else ReadableContentWidth
                Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.TopCenter) {
                    Box(Modifier.widthIn(max = contentWidth).fillMaxSize()) { content() }
                }
                if (useRail && !immersive && !hideBottomBars) {
                    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
                        Box(Modifier.widthIn(max = ReadableContentWidth)) { miniPlayer() }
                    }
                }
            }
        }
    }
}

/** 名字长的（日文「コミュニティ」）也只占一行，两边稍微多出一点没关系。 */
@Composable
private fun TabLabel(text: String) =
    Text(text, Modifier.wrapContentWidth(unbounded = true), letterSpacing = 0.sp, maxLines = 1, softWrap = false)

/** 底部/侧边导航图标；社区未读用 Badge 叠在图标右上角。 */
@Composable
private fun TabIcon(tab: Tab, selected: Boolean, unread: Int) {
    val icon = if (selected) tab.selectedIcon else tab.icon
    if (unread > 0) {
        BadgedBox(badge = {
            Badge { Text(if (unread > 99) "99+" else unread.toString()) }
        }) {
            Icon(icon, contentDescription = null)
        }
    } else {
        Icon(icon, contentDescription = null)
    }
}

/** 底部迷你播放器：点封面或标题打开全屏播放器。 */
@Composable
fun MiniPlayer(
    song: Song,
    isPlaying: Boolean,
    progressFlow: StateFlow<PlaybackProgress>,
    onOpen: () -> Unit,
    onToggle: () -> Unit,
    onNext: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        modifier = Modifier.padding(horizontal = NekoSpace.sm, vertical = NekoSpace.xs),
        shape = RoundedCornerShape(NekoRadius.card),
        color = colors.surfaceContainerHigh
    ) {
        Column {
            Row(
                Modifier.fillMaxWidth().padding(start = NekoSpace.sm, end = NekoSpace.xs, top = NekoSpace.sm, bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(
                    Modifier.weight(1f).clickableRow(rowLabel = "${song.nm}，${songArtist(song)}", actionLabel = tr("打开播放器"), onClick = onOpen),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Artwork(song.pc, size = 44.dp, thumbnail = 100)
                    Spacer(Modifier.width(NekoSpace.md))
                    Column(Modifier.weight(1f)) {
                        Text(song.nm, maxLines = 1, overflow = TextOverflow.Ellipsis,
                            style = MaterialTheme.typography.titleSmall)
                        Text(songArtist(song), maxLines = 1, overflow = TextOverflow.Ellipsis,
                            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                    }
                }
                IconButton(onClick = onToggle) {
                    AnimatedContent(
                        targetState = isPlaying,
                        transitionSpec = {
                            (fadeIn(tween(150)) + scaleIn(tween(150), initialScale = 0.8f))
                                .togetherWith(fadeOut(tween(150)) + scaleOut(tween(150), targetScale = 0.8f))
                        },
                        label = "play_pause_mini"
                    ) { playing ->
                        Icon(
                            if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                            contentDescription = if (playing) tr("暂停") else tr("播放"),
                            modifier = Modifier.size(30.dp)
                        )
                    }
                }
                IconButton(onClick = onNext) {
                    Icon(Icons.Filled.SkipNext, contentDescription = tr("下一首"))
                }
            }
            MiniProgressBar(progressFlow)
        }
    }
}

/** 离开视频页后接着放的视频：点开转成音乐进播放器，右边的叉停止播放。 */
@Composable
private fun VideoMiniPlayer(session: VideoSession, onOpen: () -> Unit, onClose: () -> Unit) {
    val item = session.detail?.item ?: return
    VideoMiniPlayer(
        title = item.title, upName = item.upName, cover = item.cover,
        isPlaying = !session.core.paused,
        progress = {
            val total = session.core.durationMs
            if (total > 0) session.core.positionMs.toFloat() / total else 0f
        },
        openLabel = if (session.detail?.interactive == true) tr("回到视频") else tr("打开播放器"),
        onOpen = onOpen, onToggle = session.core::togglePlay, onClose = onClose
    )
}

@Composable
fun VideoMiniPlayer(
    title: String,
    upName: String,
    cover: String,
    isPlaying: Boolean,
    progress: () -> Float,
    onOpen: () -> Unit,
    onToggle: () -> Unit,
    onClose: () -> Unit,
    openLabel: String = tr("打开播放器")
) {
    val colors = MaterialTheme.colorScheme
    Surface(
        modifier = Modifier.padding(horizontal = NekoSpace.sm, vertical = NekoSpace.xs),
        shape = RoundedCornerShape(NekoRadius.card),
        color = colors.surfaceContainerHigh
    ) {
        Column {
            Row(
                Modifier.fillMaxWidth().padding(start = NekoSpace.sm, end = NekoSpace.xs, top = NekoSpace.sm, bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(
                    Modifier.weight(1f).clickableRow(rowLabel = "$title，$upName", actionLabel = openLabel, onClick = onOpen),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    biliImage(
                        biliThumbnail(cover, 320),
                        Modifier.height(44.dp).aspectRatio(16f / 9f).clip(RoundedCornerShape(NekoRadius.cover))
                    )
                    Spacer(Modifier.width(NekoSpace.md))
                    Column(Modifier.weight(1f)) {
                        Text(title, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.titleSmall)
                        Text(upName, maxLines = 1, overflow = TextOverflow.Ellipsis,
                            style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
                    }
                }
                IconButton(onClick = onToggle) {
                    Icon(
                        if (isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                        contentDescription = if (isPlaying) tr("暂停") else tr("播放"),
                        modifier = Modifier.size(30.dp)
                    )
                }
                IconButton(onClick = onClose) {
                    Icon(Icons.Filled.Close, contentDescription = tr("关闭视频"))
                }
            }
            MiniProgressLine(progress = progress)
        }
    }
}

@Composable
private fun MiniProgressBar(progressFlow: StateFlow<PlaybackProgress>) {
    val p by progressFlow.collectAsState()
    MiniProgressLine({ if (p.durationMs > 0) p.bufferedMs.toFloat() / p.durationMs else 0f }) {
        if (p.durationMs > 0) p.positionMs.toFloat() / p.durationMs else 0f
    }
}

@Composable
private fun MiniProgressLine(buffered: () -> Float = { 0f }, progress: () -> Float) {
    val fraction = progress().coerceIn(0f, 1f)
    val colors = MaterialTheme.colorScheme
    Box(
        Modifier.padding(horizontal = NekoSpace.md).padding(bottom = 6.dp)
            .fillMaxWidth().height(2.dp).clip(RoundedCornerShape(1.dp))
            .background(colors.onSurface.copy(alpha = 0.12f))
    ) {
        Box(Modifier.fillMaxWidth(buffered().coerceIn(fraction, 1f)).fillMaxHeight().background(colors.onSurface.copy(alpha = 0.2f)))
        Box(Modifier.fillMaxWidth(fraction).fillMaxHeight().background(colors.primary))
    }
}
