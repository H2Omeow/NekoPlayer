package top.nekoh2o.player.ui.screens.video.live

import android.content.Context
import android.media.AudioManager
import android.view.ViewGroup
import android.view.WindowManager
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.displayCutoutPadding
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowBackIosNew
import androidx.compose.material.icons.filled.Fullscreen
import androidx.compose.material.icons.filled.FullscreenExit
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Subtitles
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.OpenInBrowser
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.SubtitlesOff
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import kotlinx.coroutines.delay
import top.nekoh2o.player.data.bilibili.LiveStatus
import top.nekoh2o.player.data.store.DanmakuSettings
import top.nekoh2o.player.data.store.PlayerSettings
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoDropdownMenu
import top.nekoh2o.player.ui.components.bufferingText
import top.nekoh2o.player.ui.screens.video.activity
import top.nekoh2o.player.ui.screens.video.biliImage

/** 直播画面和控制条。没有进度条；暂停后再播会回到最新的画面。 */
@OptIn(UnstableApi::class)
@Composable
internal fun LivePlayerBox(
    session: LiveSession,
    danmakuSettings: DanmakuSettings,
    playerSettings: PlayerSettings,
    fullscreen: Boolean,
    pip: Boolean,
    loggedIn: Boolean,
    onToggleFullscreen: () -> Unit,
    onBack: () -> Unit,
    onToggleDanmaku: (Boolean) -> Unit,
    onOpenDanmakuSettings: () -> Unit,
    onReport: () -> Unit,
    modifier: Modifier = Modifier
) {
    val context = LocalContext.current
    val activity = remember(context) { context.activity() }
    val core = session.core
    val offline = session.status == LiveStatus.OFFLINE
    val problem = session.playError
    val sensitivity by rememberUpdatedState(playerSettings.gestureSensitivity)

    DisposableEffect(core.isPlaying) {
        activity?.window?.let { w ->
            if (core.isPlaying) w.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            else w.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        onDispose { activity?.window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
    }
    DisposableEffect(Unit) {
        onDispose { activity?.window?.let { w -> w.attributes = w.attributes.apply { screenBrightness = -1f } } }
    }

    var controls by remember { mutableStateOf(true) }
    var menuOpen by remember { mutableStateOf(false) }
    var hint by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(controls, core.isPlaying, menuOpen) {
        if (controls && core.isPlaying && !menuOpen) {
            delay(playerSettings.autoHideControlsSec.coerceIn(1, 12) * 1000L)
            controls = false
        }
    }
    val audio = remember { context.getSystemService(Context.AUDIO_SERVICE) as AudioManager }

    Box(
        modifier
            .background(Color.Black)
            .pointerInput(session) {
                detectTapGestures(
                    onTap = { if (session.playError != null) session.refresh() else controls = !controls },
                    onDoubleTap = { if (session.status != LiveStatus.OFFLINE) session.togglePlay() }
                )
            }
            .pointerInput(session) {
                var brightness = false
                var value = 0f
                detectVerticalDragGestures(
                    onDragStart = { at ->
                        brightness = at.x < size.width / 2f
                        value = if (brightness) activity?.window?.attributes?.screenBrightness?.takeIf { it > 0f } ?: 0.5f
                        else audio.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat() / audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                    },
                    onDragEnd = { hint = null },
                    onDragCancel = { hint = null }
                ) { change, amount ->
                    change.consume()
                    value = (value - amount / size.height * sensitivity * 1.4f).coerceIn(if (brightness) 0.02f else 0f, 1f)
                    if (brightness) {
                        activity?.window?.let { w -> w.attributes = w.attributes.apply { screenBrightness = value } }
                        hint = tr("亮度 {percent}%", "percent" to (value * 100).toInt())
                    } else {
                        audio.setStreamVolume(AudioManager.STREAM_MUSIC, (value * audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)).toInt(), 0)
                        hint = tr("音量 {percent}%", "percent" to (value * 100).toInt())
                    }
                }
            }
    ) {
        AndroidView(
            factory = { ctx ->
                PlayerView(ctx).apply {
                    useController = false
                    resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                    setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
                    // 重连和暂停时画面停在最后一帧，不黑一下
                    setKeepContentOnPlayerReset(true)
                    layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
                    setBackgroundColor(android.graphics.Color.BLACK)
                }
            },
            update = { it.player = core.exo },
            modifier = Modifier.fillMaxSize(),
            onRelease = { it.player = null }
        )
        if (offline) session.room?.cover?.takeIf { it.isNotEmpty() }?.let {
            biliImage(it, Modifier.fillMaxSize())
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.6f)))
        }
        if (!pip && !offline) LiveDanmakuOverlay(session.danmaku, danmakuSettings, Modifier.padding(horizontal = 6.dp, vertical = 2.dp))

        val chrome = (controls || offline || problem != null) && !pip
        AnimatedVisibility(chrome, enter = fadeIn(), exit = fadeOut()) {
            Box(
                Modifier.fillMaxSize().background(
                    Brush.verticalGradient(
                        0f to Color.Black.copy(alpha = 0.55f), 0.28f to Color.Transparent,
                        0.62f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.78f)
                    )
                )
            ) {
                LiveChrome(
                    session, danmakuSettings.enabled, fullscreen, loggedIn, onBack, onToggleFullscreen, onToggleDanmaku,
                    onOpenDanmakuSettings, onReport, onMenu = { menuOpen = it }
                )
            }
        }

        if (pip) {
            if (core.buffering && !offline) CircularProgressIndicator(Modifier.align(Alignment.Center).size(24.dp), strokeWidth = 2.dp)
            return@Box
        }
        when {
            problem != null -> CenterNote(problem, tr("点击重试"))
            offline -> CenterNote(tr("主播还没开播"))
            session.reconnecting -> Waiting(tr("正在重新连接…"))
            core.buffering && !core.paused -> Waiting(if (session.play == null && session.roundSource == null) null else bufferingText(core.bytesPerSecond))
        }
        hint?.let { NoteChip(it, Modifier.align(Alignment.TopCenter).padding(top = 16.dp)) }
    }
}

@Composable
private fun NoteChip(text: String, modifier: Modifier = Modifier) {
    Text(
        text, color = Color.White, style = MaterialTheme.typography.labelMedium,
        modifier = modifier.clip(RoundedCornerShape(50)).background(Color.Black.copy(alpha = 0.6f)).padding(horizontal = 14.dp, vertical = 6.dp)
    )
}

@Composable
private fun BoxScope.Waiting(text: String?) {
    Column(Modifier.align(Alignment.Center), horizontalAlignment = Alignment.CenterHorizontally) {
        CircularProgressIndicator(strokeWidth = 3.dp, modifier = Modifier.size(36.dp))
        if (text != null) {
            Spacer(Modifier.height(8.dp))
            NoteChip(text)
        }
    }
}

@Composable
private fun BoxScope.CenterNote(text: String, action: String? = null) {
    Column(Modifier.align(Alignment.Center).padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally) {
        Text(text, color = Color.White, style = MaterialTheme.typography.titleSmall, textAlign = TextAlign.Center)
        if (action != null) {
            Spacer(Modifier.height(8.dp))
            NoteChip(action)
        }
    }
}

@Composable
private fun LiveChrome(
    session: LiveSession,
    danmakuOn: Boolean,
    fullscreen: Boolean,
    loggedIn: Boolean,
    onBack: () -> Unit,
    onToggleFullscreen: () -> Unit,
    onToggleDanmaku: (Boolean) -> Unit,
    onOpenDanmakuSettings: () -> Unit,
    onReport: () -> Unit,
    onMenu: (Boolean) -> Unit
) {
    val context = LocalContext.current
    val room = session.room
    val offline = session.status == LiveStatus.OFFLINE
    Column(Modifier.fillMaxSize().then(if (fullscreen) Modifier.displayCutoutPadding() else Modifier)) {
        Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = onBack) {
                Icon(Icons.Filled.ArrowBackIosNew, tr("返回"), tint = Color.White, modifier = Modifier.size(18.dp))
            }
            Text(
                if (fullscreen) room?.title.orEmpty() else "", color = Color.White, style = MaterialTheme.typography.bodyMedium,
                maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f)
            )
            IconButton(onClick = { shareLink(context, room?.title.orEmpty(), liveLink(room?.roomId ?: session.roomId)) }) {
                Icon(Icons.Outlined.Share, tr("分享"), tint = Color.White)
            }
            Box {
                var more by remember { mutableStateOf(false) }
                IconButton(onClick = { more = true; onMenu(true) }) { Icon(Icons.Outlined.MoreVert, tr("更多"), tint = Color.White) }
                NekoDropdownMenu(more, { more = false; onMenu(false) }) {
                    @Composable
                    fun Item(icon: ImageVector, text: String, onClick: () -> Unit) = DropdownMenuItem(
                        text = { Text(text) }, leadingIcon = { Icon(icon, null) }, onClick = { more = false; onMenu(false); onClick() }
                    )
                    Item(Icons.Outlined.Tune, tr("弹幕设置"), onOpenDanmakuSettings)
                    Item(Icons.Outlined.OpenInBrowser, tr("在浏览器打开")) { openInBrowser(context, liveLink(room?.roomId ?: session.roomId)) }
                    Item(Icons.Outlined.Flag, tr("举报直播间"), onReport)
                }
            }
        }
        Spacer(Modifier.weight(1f))
        if (!offline) Row(
            Modifier.fillMaxWidth().padding(horizontal = if (fullscreen) 12.dp else 4.dp), verticalAlignment = Alignment.CenterVertically
        ) {
            val paused = session.core.paused
            IconButton(onClick = session::togglePlay) {
                Icon(if (paused) Icons.Filled.PlayArrow else Icons.Filled.Pause, if (paused) tr("播放") else tr("暂停"), tint = Color.White)
            }
            IconButton(onClick = session::refresh) { Icon(Icons.Filled.Refresh, tr("刷新"), tint = Color.White) }
            Spacer(Modifier.weight(1f))
            IconButton(onClick = { onToggleDanmaku(!danmakuOn) }) {
                Icon(
                    if (danmakuOn) Icons.Filled.Subtitles else Icons.Outlined.SubtitlesOff, tr("显示弹幕"),
                    tint = if (danmakuOn) MaterialTheme.colorScheme.primary else Color.White.copy(alpha = 0.7f)
                )
            }
            StreamMenus(session, loggedIn, onMenu)
            IconButton(onClick = onToggleFullscreen) {
                Icon(
                    if (fullscreen) Icons.Filled.FullscreenExit else Icons.Filled.Fullscreen,
                    if (fullscreen) tr("退出全屏") else tr("全屏"), tint = Color.White
                )
            }
        }
    }
}

/** 线路和清晰度。轮播放的是普通视频，没有线路可换。 */
@Composable
private fun RowScope.StreamMenus(session: LiveSession, loggedIn: Boolean, onMenu: (Boolean) -> Unit) {
    val context = LocalContext.current
    val play = session.play
    val round = session.roundSource
    if (play != null && play.lines.size > 1) TextMenu(
        tr("线路 {number}", "number" to session.line + 1),
        play.lines.indices.map { it to tr("线路 {number}", "number" to it + 1) }, session.line, onMenu, session::selectLine
    )
    val options = play?.qualities ?: round?.run { acceptQuality.mapIndexed { i, q -> q to (acceptLabels.getOrNull(i) ?: "$q") } } ?: return
    TextMenu(play?.label ?: round?.qualityLabel.orEmpty(), options, play?.quality ?: round?.quality ?: 0, onMenu) { wanted ->
        session.selectQuality(
            wanted,
            onLimited = { toast(context, if (loggedIn) tr("这个清晰度你的账号看不了") else tr("登录后才能看更清晰的画面")) },
            onFailure = { toast(context, tr("切换清晰度失败")) }
        )
    }
}

@Composable
private fun TextMenu(label: String, options: List<Pair<Int, String>>, current: Int, onMenu: (Boolean) -> Unit, onSelect: (Int) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box {
        Box(
            Modifier.height(40.dp).clip(RoundedCornerShape(50))
                .clickable(role = Role.Button) { open = true; onMenu(true) }.padding(horizontal = 10.dp),
            contentAlignment = Alignment.Center
        ) { Text(label, color = Color.White, style = MaterialTheme.typography.labelMedium, maxLines = 1) }
        NekoDropdownMenu(open, { open = false; onMenu(false) }) {
            for ((value, text) in options) DropdownMenuItem(
                text = { Text(text, color = if (value == current) MaterialTheme.colorScheme.primary else Color.Unspecified) },
                onClick = { open = false; onMenu(false); onSelect(value) }
            )
        }
    }
}
