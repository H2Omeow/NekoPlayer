package top.nekoh2o.player.ui.screens.video.live

import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Rect
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.zIndex
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import kotlinx.coroutines.delay
import top.nekoh2o.player.data.bilibili.LiveRankUser
import top.nekoh2o.player.data.bilibili.LiveRoom
import top.nekoh2o.player.data.bilibili.LiveStatus
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.store.VideoSettings
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.Immersive
import top.nekoh2o.player.ui.nav.VideoMiniPlayer
import top.nekoh2o.player.ui.screens.video.Avatar
import top.nekoh2o.player.ui.screens.video.LoadMoreNearEnd
import top.nekoh2o.player.ui.screens.video.Paged
import top.nekoh2o.player.ui.screens.video.PagedEnd
import top.nekoh2o.player.ui.screens.video.PictureInPictureEffect
import top.nekoh2o.player.ui.screens.video.SectionHeader
import top.nekoh2o.player.ui.screens.video.VideoListRow
import top.nekoh2o.player.ui.screens.video.VideoNow
import top.nekoh2o.player.ui.screens.video.activity
import top.nekoh2o.player.ui.screens.video.expandedPlayerSize
import top.nekoh2o.player.ui.screens.video.formatCount
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

private val TabsHeight = 48.dp

/** 全屏跟着页面走，转屏时不丢。 */
private val LiveFullscreen = mutableStateOf(false)

@Composable
fun LiveRoomScreen(
    roomId: Long,
    settings: VideoSettings,
    repo: VideoRepository,
    loggedIn: Boolean,
    onBack: () -> Unit,
    onOpenVideo: (String) -> Unit,
    onOpenUp: (Long) -> Unit,
    onLogin: () -> Unit,
    onOpenDanmakuSettings: () -> Unit,
    onToggleDanmaku: (Boolean) -> Unit
) {
    val context = LocalContext.current
    SideEffect { LivePrefs.init(context) }
    val opened = remember(roomId) { VideoNow.openLive(context, roomId, repo) }
    val session = VideoNow.live ?: opened
    val bounds = remember { mutableStateOf<Rect?>(null) }
    FullscreenEffects(session, settings.player.autoFullscreen)
    PictureInPictureEffect(session.core, settings.player.pictureInPicture && session.status != LiveStatus.OFFLINE, bounds)
    var known by remember { mutableStateOf(loggedIn) }
    LaunchedEffect(loggedIn) { if (loggedIn != known) { known = loggedIn; session.refreshAccount(reconnect = true); session.refresh() } }
    LiveRoomContent(
        session, settings, loggedIn, onBack, onOpenVideo, onOpenUp, onLogin, onOpenDanmakuSettings, onToggleDanmaku,
        Modifier.onGloballyPositioned {
            val r = it.boundsInWindow()
            bounds.value = Rect(r.left.toInt(), r.top.toInt(), r.right.toInt(), r.bottom.toInt())
        }
    )
    val showing by rememberUpdatedState(session)
    DisposableEffect(Unit) {
        VideoNow.enterPage()
        Immersive.videoPage = true
        onDispose {
            VideoNow.leavePage(showing)
            Immersive.videoPage = false
            Immersive.active = false
            Immersive.orientation = null
            LiveFullscreen.value = false
        }
    }
}

/** 和点播页一样：全屏时独占屏幕、按画面选方向，手机横过来自动全屏。 */
@Composable
private fun FullscreenEffects(session: LiveSession, autoFullscreen: Boolean) {
    val context = LocalContext.current
    val activity = remember(context) { context.activity() }
    val configuration = LocalConfiguration.current
    var fullscreen by LiveFullscreen
    val phone = configuration.smallestScreenWidthDp < 600
    val landscape = configuration.orientation == Configuration.ORIENTATION_LANDSCAPE && configuration.screenWidthDp >= 480
    var wasLandscape by remember { mutableStateOf(landscape) }
    var byRotation by remember { mutableStateOf(false) }
    LaunchedEffect(landscape) {
        if (landscape == wasLandscape || Immersive.pip) return@LaunchedEffect
        wasLandscape = landscape
        if (!landscape) {
            if (byRotation) fullscreen = false
        } else if (autoFullscreen && phone && !fullscreen && session.status != LiveStatus.OFFLINE && !session.portrait) {
            byRotation = true
            fullscreen = true
        }
    }
    LaunchedEffect(fullscreen, byRotation, session.portrait) {
        if (!fullscreen) byRotation = false
        Immersive.orientation = when {
            !fullscreen || byRotation -> null
            !session.portrait -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            phone -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            else -> null
        }
    }
    val alone = fullscreen || Immersive.pip
    SideEffect { Immersive.active = alone }
    DisposableEffect(fullscreen) {
        val controller = activity?.window?.let { WindowCompat.getInsetsController(it, it.decorView) }
        if (fullscreen) {
            controller?.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller?.hide(WindowInsetsCompat.Type.systemBars())
        }
        onDispose { if (fullscreen) controller?.show(WindowInsetsCompat.Type.systemBars()) }
    }
}

private enum class LiveTab { CHAT, HOST, RANK }

@Composable
internal fun LiveRoomContent(
    session: LiveSession,
    settings: VideoSettings,
    loggedIn: Boolean,
    onBack: () -> Unit,
    onOpenVideo: (String) -> Unit,
    onOpenUp: (Long) -> Unit,
    onLogin: () -> Unit,
    onOpenDanmakuSettings: () -> Unit,
    onToggleDanmaku: (Boolean) -> Unit,
    playerModifier: Modifier = Modifier
) {
    val context = LocalContext.current
    var fullscreen by LiveFullscreen
    val pip = Immersive.pip
    val filled = fullscreen || pip
    var tab by rememberSaveable { mutableStateOf(LiveTab.CHAT) }
    var reporting by remember { mutableStateOf(false) }
    // 没开播就没人聊天，直接看主播的其他内容
    val offline = session.status == LiveStatus.OFFLINE
    LaunchedEffect(offline) { if (offline && tab == LiveTab.CHAT) tab = LiveTab.HOST }
    BackHandler(enabled = fullscreen) { fullscreen = false }

    BoxWithConstraints(Modifier.fillMaxSize().then(if (filled) Modifier.background(Color.Black) else Modifier)) {
        val expanded = expandedPlayerSize(maxWidth, maxHeight)
        val twoPane = expanded.width < maxWidth
        val height = if (session.portrait && !twoPane) maxHeight * 0.55f else expanded.height
        val page = maxHeight
        // 画面始终是同一个，全屏和两栏只改大小，切换时不会断
        LivePlayerBox(
            session = session,
            danmakuSettings = settings.danmaku,
            playerSettings = settings.player,
            fullscreen = fullscreen,
            pip = pip,
            onToggleFullscreen = { fullscreen = !fullscreen },
            onBack = { if (fullscreen) fullscreen = false else onBack() },
            onToggleDanmaku = onToggleDanmaku,
            onOpenDanmakuSettings = onOpenDanmakuSettings,
            onReport = { if (loggedIn) reporting = true else onLogin() },
            loggedIn = loggedIn,
            modifier = playerModifier
                .zIndex(1f)
                .width(if (filled) maxWidth else expanded.width)
                .height(if (filled) page else height)
        )
        if (!filled) {
            val info = @Composable { RoomHeader(session, loggedIn, onLogin, onOpenUp) }
            val chat = @Composable { modifier: Modifier -> LiveChatPane(session, loggedIn, onLogin, modifier) }
            if (twoPane) {
                Column(Modifier.width(expanded.width).fillMaxHeight().padding(top = height)) {
                    info()
                    HostPane(session, onOpenVideo, Modifier.weight(1f))
                }
                Column(Modifier.align(Alignment.TopEnd).width(maxWidth - expanded.width).fillMaxHeight()) {
                    val side = if (tab == LiveTab.RANK) LiveTab.RANK else LiveTab.CHAT
                    LiveTabs(listOf(LiveTab.CHAT, LiveTab.RANK), side) { tab = it }
                    if (side == LiveTab.CHAT) chat(Modifier.weight(1f)) else RankPane(session, onOpenUp, Modifier.weight(1f))
                }
            } else Column(Modifier.fillMaxSize().padding(top = height)) {
                info()
                LiveTabs(LiveTab.entries, tab) { tab = it }
                when (tab) {
                    LiveTab.CHAT -> chat(Modifier.weight(1f))
                    LiveTab.HOST -> HostPane(session, onOpenVideo, Modifier.weight(1f))
                    LiveTab.RANK -> RankPane(session, onOpenUp, Modifier.weight(1f))
                }
            }
        }
    }
    if (reporting && !pip) LiveReportSheet(session, onDismiss = { reporting = false }) { toast(context, it) }
}

@Composable
private fun LiveTabs(tabs: List<LiveTab>, current: LiveTab, onSelect: (LiveTab) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column {
        Row(Modifier.fillMaxWidth().height(TabsHeight).padding(horizontal = NekoSpace.sm)) {
            for (tab in tabs) {
                val chosen = tab == current
                Box(
                    Modifier
                        .fillMaxHeight()
                        .clip(RoundedCornerShape(NekoRadius.control))
                        .clickable(role = Role.Tab) { onSelect(tab) }
                        .semantics { selected = chosen }
                        .padding(horizontal = NekoSpace.md),
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        when (tab) { LiveTab.CHAT -> tr("聊天"); LiveTab.HOST -> tr("主播"); LiveTab.RANK -> tr("榜单") },
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = if (chosen) FontWeight.SemiBold else FontWeight.Normal,
                        color = if (chosen) colors.primary else colors.onSurfaceVariant
                    )
                }
            }
        }
        HorizontalDivider(color = colors.outlineVariant.copy(alpha = 0.5f))
    }
}

/** 开播多久了，每半分钟更新一次。 */
@Composable
private fun liveTime(startedAt: Long): String {
    var now by remember { mutableLongStateOf(System.currentTimeMillis() / 1000) }
    LaunchedEffect(startedAt) { while (true) { now = System.currentTimeMillis() / 1000; delay(30_000) } }
    val minutes = (now - startedAt) / 60
    return when {
        startedAt <= 0 || minutes < 0 -> ""
        minutes < 1 -> tr("刚刚开播")
        minutes < 60 -> tr("已播 {minutes} 分钟", "minutes" to minutes)
        else -> tr("已播 {hours} 小时 {minutes} 分", "hours" to minutes / 60, "minutes" to minutes % 60)
    }
}

@Composable
private fun RoomHeader(session: LiveSession, loggedIn: Boolean, onLogin: () -> Unit, onOpenUp: (Long) -> Unit) {
    val context = LocalContext.current
    val colors = MaterialTheme.colorScheme
    val room = session.room
    Column(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.lg).padding(top = NekoSpace.md, bottom = NekoSpace.xs)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Row(
                Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(NekoRadius.control))
                    .clickable(enabled = room != null, onClickLabel = tr("打开主页")) { room?.let { onOpenUp(it.uid) } },
                verticalAlignment = Alignment.CenterVertically
            ) {
                Avatar(room?.face, 40.dp)
                Spacer(Modifier.width(NekoSpace.md))
                Column {
                    Text(
                        room?.uname ?: if (session.error == null) tr("加载中…") else tr("加载失败"),
                        style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        room?.let { tr("{count} 粉丝", "count" to formatCount(it.followers)) } ?: session.error.orEmpty(),
                        style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis
                    )
                }
            }
            if (room != null) {
                val following = session.following == true
                Button(
                    onClick = {
                        if (!loggedIn) onLogin()
                        else session.toggleFollow { now, failure ->
                            toast(context, if (failure != null) liveActionError(tr("关注"), failure) else if (now) tr("已关注") else tr("已取消关注"))
                        }
                    },
                    contentPadding = PaddingValues(horizontal = NekoSpace.lg),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (following) colors.surfaceContainerHigh else colors.primary,
                        contentColor = if (following) colors.onSurfaceVariant else colors.onPrimary
                    )
                ) { Text(if (following) tr("已关注") else tr("关注")) }
            } else if (session.error != null) TextButton(onClick = session::refresh) { Text(tr("重试")) }
        }
        if (room == null) return@Column
        Spacer(Modifier.height(NekoSpace.sm))
        Text(room.title, style = MaterialTheme.typography.titleMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
        val state = when (session.status) {
            LiveStatus.LIVE -> liveTime(room.startedAt)
            LiveStatus.ROUND -> tr("轮播中")
            LiveStatus.OFFLINE -> tr("未开播")
        }
        val facts = listOf(
            state, room.areaText,
            if (session.status == LiveStatus.OFFLINE) "" else audienceText(session.watched, session.online)
        ).filter { it.isNotEmpty() }
        Text(
            facts.joinToString(" · "), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
            maxLines = 1, overflow = TextOverflow.Ellipsis
        )
        if (session.notice.isNotEmpty()) Text(session.notice, style = MaterialTheme.typography.bodySmall, color = colors.error)
    }
}

// ==================== 主播 ====================

@Composable
private fun HostPane(session: LiveSession, onOpenVideo: (String) -> Unit, modifier: Modifier) {
    val room = session.room
    LaunchedEffect(room?.uid) { if (room != null) session.videos.start() }
    LoadMoreNearEnd(session.videos.scroll) { if (session.videos.loaded && session.videos.error == null) session.videos.loadMore() }
    LazyColumn(modifier.fillMaxWidth(), session.videos.scroll, contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
        if (room != null) aboutItems(room)
        item { Box(Modifier.padding(horizontal = NekoSpace.lg)) { SectionHeader(tr("主播的视频")) } }
        items(session.videos.items, key = { it.bvid }) {
            VideoListRow(it, { onOpenVideo(it.bvid) }, Modifier.padding(horizontal = NekoSpace.lg), showUp = false)
        }
        if (room != null) item { PagedEnd(session.videos, tr("还没有投稿视频")) }
    }
}

private fun LazyListScope.aboutItems(room: LiveRoom) {
    val lines = listOf(tr("公告") to room.notice, tr("简介") to room.description, tr("标签") to room.tags.joinToString(" · "))
    items(lines.filter { it.second.isNotBlank() }, key = { it.first }) { (name, text) ->
        Column(Modifier.padding(horizontal = NekoSpace.lg).padding(top = NekoSpace.md)) {
            Text(name, style = MaterialTheme.typography.labelLarge)
            Text(text, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

// ==================== 榜单 ====================

@Composable
private fun RankPane(session: LiveSession, onOpenUp: (Long) -> Unit, modifier: Modifier) {
    var kind by rememberSaveable { mutableIntStateOf(0) }
    val list: Paged<LiveRankUser> = if (kind == 0) session.rank else session.guards
    val ready = session.room != null
    // 高能榜一直在变，每次打开都看最新的
    LaunchedEffect(kind, ready) { if (ready) { if (kind == 0) list.reload() else list.start() } }
    LoadMoreNearEnd(list.scroll) { if (list.loaded && list.error == null) list.loadMore() }
    Column(modifier) {
        Row(Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.md), horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            top.nekoh2o.player.ui.components.NekoChip(tr("高能榜"), kind == 0, { kind = 0 })
            val count = session.room?.guards ?: 0
            top.nekoh2o.player.ui.components.NekoChip(if (count > 0) tr("大航海") + " $count" else tr("大航海"), kind == 1, { kind = 1 })
        }
        LazyColumn(Modifier.fillMaxSize(), list.scroll, contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
            items(list.items, key = { "${it.rank}-${it.uid}-${it.name}" }) { user ->
                Row(
                    Modifier
                        .fillMaxWidth()
                        .heightIn(min = 52.dp)
                        .clickable(enabled = user.uid != 0L, onClickLabel = tr("打开主页")) { onOpenUp(user.uid) }
                        .padding(horizontal = NekoSpace.lg),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        "${user.rank}", style = MaterialTheme.typography.titleSmall, modifier = Modifier.width(32.dp),
                        color = if (user.rank <= 3) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    Avatar(user.face, 32.dp)
                    Spacer(Modifier.width(NekoSpace.md))
                    Text(user.name, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                    val note = if (kind == 0) formatCount(user.score) else guardName(user.guardLevel)
                    Text(note, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
                }
            }
            if (ready) item { PagedEnd(list, tr("榜上还没有人")) }
        }
    }
}

internal fun guardName(level: Int): String = when (level) {
    1 -> tr("总督")
    2 -> tr("提督")
    3 -> tr("舰长")
    else -> ""
}

/** 离开直播间后接着放时底部的小播放器。 */
@Composable
internal fun LiveMiniPlayer(session: LiveSession, onOpen: () -> Unit, onClose: () -> Unit) {
    val room = session.room ?: return
    VideoMiniPlayer(
        title = room.title, upName = room.uname, cover = room.cover, isPlaying = !session.core.paused, progress = { 0f },
        onOpen = onOpen, onToggle = session::togglePlay, onClose = onClose, openLabel = tr("回到直播间")
    )
}
