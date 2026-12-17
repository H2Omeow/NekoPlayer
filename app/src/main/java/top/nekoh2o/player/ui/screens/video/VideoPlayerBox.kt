package top.nekoh2o.player.ui.screens.video

import top.nekoh2o.player.ui.components.bufferingText
import top.nekoh2o.player.ui.components.rememberStalledLong
import top.nekoh2o.player.ui.components.NekoDropdownMenu

import android.content.Context
import android.content.ContextWrapper
import android.content.pm.ActivityInfo
import android.media.AudioManager
import android.view.ViewGroup
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.annotation.OptIn
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import kotlinx.coroutines.delay
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.bilibili.PlaySource
import top.nekoh2o.player.data.store.DanmakuSettings
import top.nekoh2o.player.data.store.PlayerSettings
import top.nekoh2o.player.i18n.NekoI18n.tr

private const val LONG_PRESS_MS = 420L

/**
 * 播放器画面和控制条。播放器本体是 [core]，不归这里管：画面离开界面时只摘下画面，声音继续。
 */
@OptIn(UnstableApi::class)
@Composable
fun VideoPlayerBox(
    core: VideoCore,
    source: PlaySource?,
    title: String,
    danmaku: List<DanmakuItem>,
    danmakuSettings: DanmakuSettings,
    playerSettings: PlayerSettings,
    fullscreen: Boolean,
    onToggleFullscreen: () -> Unit,
    onBack: () -> Unit,
    onOpenDanmakuSettings: () -> Unit,
    onOpenPlayerSettings: () -> Unit,
    onSelectQuality: (Int) -> Unit = {},
    /** 连播放地址都没取到时的原因，点画面重试。 */
    loadError: String? = null,
    onRetryLoad: () -> Unit = {},
    onToggleDanmaku: (Boolean) -> Unit = {},
    /** 播放器正在收起（高度小于完整高度）：不显示控制条，也不响应亮度/音量滑动。 */
    collapsing: Boolean = false,
    /** 互动视频播完后由 [overlay] 给出选项，不显示「重新播放」。 */
    showEnded: Boolean = true,
    modifier: Modifier = Modifier,
    /** 叠在画面和控制条之上的内容：续播提示、互动视频的选项。 */
    overlay: @Composable BoxScope.(controlsVisible: Boolean) -> Unit = {}
) {
    val context = LocalContext.current
    val activity = remember(context) { context.findActivity() }
    val exo = core.exo
    val isPlaying = core.isPlaying
    val durationMs = core.durationMs

    // 手势识别器只创建一次，里面要用到最新的回调、设置和收起状态
    val currentLoadError by rememberUpdatedState(loadError)
    val currentOnRetryLoad by rememberUpdatedState(onRetryLoad)
    val currentSettings by rememberUpdatedState(playerSettings)
    val currentCollapsing by rememberUpdatedState(collapsing)

    // 播放中常亮，离开页面时恢复
    DisposableEffect(isPlaying) {
        activity?.window?.let { w ->
            if (isPlaying) w.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            else w.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }
        onDispose {
            activity?.window?.let { w ->
                w.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                w.attributes = w.attributes.apply { screenBrightness = -1f }
            }
        }
    }

    var controlsVisible by remember { mutableStateOf(true) }
    var seekPreviewMs by remember { mutableStateOf<Long?>(null) }
    var gestureHint by remember { mutableStateOf<String?>(null) }
    var hintValue by remember { mutableFloatStateOf(0f) }
    var draggingBrightness by remember { mutableStateOf(false) }
    var speedBeforeBoost by remember { mutableFloatStateOf(1f) }
    // 双击快进/后退的提示没有「松手」时机，显示一会儿自己消失
    var seekHint by remember { mutableStateOf<String?>(null) }
    LaunchedEffect(seekHint) {
        if (seekHint != null) {
            delay(800)
            seekHint = null
        }
    }

    // 拖进度条或开着菜单时不自动隐藏控制条
    var menuOpen by remember { mutableStateOf(false) }
    val holdControls = seekPreviewMs != null || menuOpen
    LaunchedEffect(controlsVisible, isPlaying, holdControls) {
        if (controlsVisible && isPlaying && !holdControls) {
            delay((playerSettings.autoHideControlsSec.coerceIn(1, 12) * 1000).toLong())
            controlsVisible = false
        }
    }

    val audioManager = remember { context.getSystemService(Context.AUDIO_SERVICE) as AudioManager }

    Box(
        modifier
            .background(Color.Black)
            .pointerInput(core) {
                detectVideoGestures(
                    longPressMillis = LONG_PRESS_MS,
                    boostEnabled = { currentSettings.longPressSpeed > 1f },
                    dragEnabled = { !currentCollapsing },
                    onTap = {
                        if (core.errorText != null) {
                            core.retry()
                        } else if (currentLoadError != null) {
                            currentOnRetryLoad()
                        } else if (currentCollapsing) {
                            // 收起途中没有控制条，点画面就是继续播放（随后自动展开）
                            core.resume()
                        } else {
                            controlsVisible = !controlsVisible
                        }
                    },
                    onDoubleTap = { offset ->
                        val half = size.width / 2f
                        val step = currentSettings.doubleTapSeekSec.coerceIn(3, 60) * 1000L
                        if (offset.x < half * 0.72f) {
                            core.seekTo((exo.currentPosition - step).coerceAtLeast(0))
                            seekHint = tr("◀◀ 后退 {seconds} 秒", "seconds" to step / 1000)
                        } else if (offset.x > size.width - half * 0.72f) {
                            core.seekTo((exo.currentPosition + step).coerceAtMost(core.durationMs.coerceAtLeast(0)))
                            seekHint = tr("快进 {seconds} 秒 ▶▶", "seconds" to step / 1000)
                        } else {
                            core.togglePlay()
                        }
                    },
                    onBoostStart = {
                        speedBeforeBoost = core.speed
                        core.changeSpeed(currentSettings.longPressSpeed)
                        gestureHint = tr("{speed}× 倍速播放中", "speed" to core.speed)
                    },
                    onBoostEnd = {
                        core.changeSpeed(speedBeforeBoost)
                        gestureHint = null
                    },
                    onDragStart = { offset ->
                        draggingBrightness = offset.x < size.width / 2f
                        hintValue = if (draggingBrightness) {
                            activity?.window?.attributes?.screenBrightness?.takeIf { it > 0f } ?: 0.5f
                        } else {
                            audioManager.getStreamVolume(AudioManager.STREAM_MUSIC).toFloat() /
                                audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                        }
                    },
                    onDragEnd = { gestureHint = null },
                    onDrag = { dragAmount ->
                        val delta = -dragAmount / size.height * currentSettings.gestureSensitivity
                        val window = activity?.window
                        if (!draggingBrightness) {
                            val max = audioManager.getStreamMaxVolume(AudioManager.STREAM_MUSIC).coerceAtLeast(1)
                            val nextRatio = (hintValue + delta * 1.4f).coerceIn(0f, 1f)
                            audioManager.setStreamVolume(AudioManager.STREAM_MUSIC, (nextRatio * max).toInt(), 0)
                            hintValue = nextRatio
                            gestureHint = tr("音量 {percent}%", "percent" to (nextRatio * 100).toInt())
                        } else if (window != null) {
                            val next = (hintValue + delta * 1.4f).coerceIn(0.02f, 1f)
                            window.attributes = window.attributes.apply { screenBrightness = next }
                            hintValue = next
                            gestureHint = tr("亮度 {percent}%", "percent" to (next * 100).toInt())
                        }
                    }
                )
            }
    ) {
        AndroidView(
            factory = { ctx ->
                PlayerView(ctx).apply {
                    useController = false
                    resizeMode = AspectRatioFrameLayout.RESIZE_MODE_FIT
                    setShowBuffering(PlayerView.SHOW_BUFFERING_NEVER)
                    layoutParams = ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT
                    )
                    setBackgroundColor(android.graphics.Color.BLACK)
                }
            },
            // 同一个页面里换视频时播放器会换，画面要跟着接到新的上
            update = { it.player = exo },
            modifier = Modifier.fillMaxSize(),
            onRelease = { it.player = null }
        )

        // 弹幕层（在画面之上、控制条之下）
        DanmakuOverlay(
            items = danmaku,
            settings = danmakuSettings,
            positionProvider = { core.positionMs },
            modifier = Modifier.fillMaxSize().padding(horizontal = 6.dp, vertical = 2.dp)
        )

        // 顶部/底部渐隐遮罩 + 控制条
        AnimatedVisibility(visible = controlsVisible && !collapsing, enter = fadeIn(), exit = fadeOut()) {
            Box(Modifier.fillMaxSize()) {
                Box(
                    Modifier
                        .fillMaxSize()
                        .background(
                            Brush.verticalGradient(
                                0f to Color.Black.copy(alpha = 0.55f),
                                0.28f to Color.Transparent,
                                0.62f to Color.Transparent,
                                1f to Color.Black.copy(alpha = 0.78f)
                            )
                        )
                )
                PlayerChrome(
                    title = title,
                    isPlaying = !core.paused,
                    positionMs = seekPreviewMs ?: core.positionMs,
                    durationMs = durationMs,
                    bufferedMs = core.bufferedMs,
                    speed = core.speed,
                    qualityLabel = source?.qualityLabel.orEmpty().ifBlank { tr("自动") },
                    acceptQuality = source?.acceptQuality.orEmpty(),
                    acceptLabels = source?.acceptLabels.orEmpty(),
                    onSelectQuality = onSelectQuality,
                    danmakuOn = danmakuSettings.enabled,
                    fullscreen = fullscreen,
                    onBack = onBack,
                    onTogglePlay = core::togglePlay,
                    onSeekPreview = { seekPreviewMs = it },
                    onSeek = core::seekTo,
                    onToggleDanmaku = onToggleDanmaku,
                    onOpenDanmakuSettings = onOpenDanmakuSettings,
                    onSpeed = core::changeSpeed,
                    onMenuOpen = { menuOpen = it },
                    onToggleFullscreen = onToggleFullscreen,
                    onOpenPlayerSettings = onOpenPlayerSettings
                )
            }
        }

        val problem = core.errorText ?: loadError
        // 正在挑清晰度时缓冲好了，也等挑完再收起
        var choosingQuality by remember { mutableStateOf(false) }
        if ((core.buffering || choosingQuality) && problem == null) {
            BufferingHint(
                bytesPerSecond = core.bytesPerSecond,
                source = source,
                stalledLong = rememberStalledLong(core.buffering && !core.paused) || choosingQuality,
                onSelectQuality = onSelectQuality,
                onMenuOpen = { choosingQuality = it; menuOpen = it },
                modifier = Modifier.align(Alignment.Center)
            )
        }

        if (problem != null) {
            Column(
                Modifier
                    .align(Alignment.Center)
                    .clip(RoundedCornerShape(12.dp))
                    .background(Color.Black.copy(alpha = 0.72f))
                    .padding(20.dp),
                horizontalAlignment = Alignment.CenterHorizontally
            ) {
                Icon(Icons.Filled.CloudOff, null, tint = Color.White.copy(alpha = 0.8f), modifier = Modifier.size(30.dp))
                Spacer(Modifier.height(8.dp))
                Text(problem, color = Color.White, style = MaterialTheme.typography.bodySmall)
                Spacer(Modifier.height(12.dp))
                Text(
                    tr("点击重试"),
                    color = MaterialTheme.colorScheme.primary,
                    style = MaterialTheme.typography.labelLarge,
                    modifier = Modifier
                        .clip(RoundedCornerShape(50))
                        .background(Color.White.copy(alpha = 0.12f))
                        .padding(horizontal = 16.dp, vertical = 6.dp)
                )
            }
        }

        (gestureHint ?: seekHint)?.let { hint ->
            Box(
                Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 16.dp)
                    .clip(RoundedCornerShape(50))
                    .background(Color.Black.copy(alpha = 0.6f))
                    .padding(horizontal = 14.dp, vertical = 6.dp)
            ) {
                Text(hint, color = Color.White, style = MaterialTheme.typography.labelMedium)
            }
        }

        if (core.ended && showEnded) {
            Box(
                Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f)),
                contentAlignment = Alignment.Center
            ) {
                Column(horizontalAlignment = Alignment.CenterHorizontally) {
                    Text(tr("已播放完毕"), color = Color.White, style = MaterialTheme.typography.titleMedium)
                    Spacer(Modifier.height(10.dp))
                    Text(
                        tr("重新播放"),
                        color = MaterialTheme.colorScheme.onPrimary,
                        style = MaterialTheme.typography.labelLarge,
                        modifier = Modifier
                            .clip(RoundedCornerShape(50))
                            .background(MaterialTheme.colorScheme.primary)
                            .clickableNoRipple(core::resume)
                            .padding(horizontal = 20.dp, vertical = 8.dp)
                    )
                }
            }
        }

        overlay(controlsVisible && !collapsing)
    }
}

private fun Modifier.clickableNoRipple(onClick: () -> Unit): Modifier =
    this.then(Modifier.pointerInput(Unit) { detectTapGestures { onClick() } })

private val SpeedSteps = listOf(0.5f, 0.75f, 1f, 1.25f, 1.5f, 1.75f, 2f, 3f)

private fun speedText(speed: Float): String =
    if (speed == speed.toInt().toFloat()) "${speed.toInt()}×" else "${speed}×"

/** 控制条上的时间；刚开始播放时是 0:00，而不是「--:--」。 */
private fun clockText(ms: Long): String = if (ms < 1000) "0:00" else formatPosition(ms)

/**
 * 控制条。竖屏小窗里上面一行是返回、清晰度、倍速、更多，下面一行是播放、进度、时间、全屏，中间完全留给画面；
 * 标题和弹幕开关在小窗下方就有，只有全屏时才放进来。
 */
@Composable
internal fun PlayerChrome(
    title: String,
    isPlaying: Boolean,
    positionMs: Long,
    durationMs: Long,
    bufferedMs: Long,
    speed: Float,
    qualityLabel: String,
    acceptQuality: List<Int>,
    acceptLabels: List<String>,
    onSelectQuality: (Int) -> Unit,
    danmakuOn: Boolean,
    fullscreen: Boolean,
    onBack: () -> Unit,
    onTogglePlay: () -> Unit,
    onSeekPreview: (Long?) -> Unit,
    onSeek: (Long) -> Unit,
    onToggleDanmaku: (Boolean) -> Unit,
    onOpenDanmakuSettings: () -> Unit,
    onSpeed: (Float) -> Unit,
    onMenuOpen: (Boolean) -> Unit,
    onToggleFullscreen: () -> Unit,
    onOpenPlayerSettings: () -> Unit
) {
    val qualities = remember(acceptQuality, acceptLabels) { qualityOptions(acceptQuality, acceptLabels) }
    val speeds = SpeedSteps.map { it to speedText(it) }
    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 2.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.Filled.ArrowBackIosNew, tr("返回"), tint = Color.White, modifier = Modifier.size(18.dp))
            }
            if (fullscreen) {
                Text(
                    title,
                    color = Color.White,
                    style = MaterialTheme.typography.bodyMedium,
                    maxLines = 1,
                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
            } else {
                Spacer(Modifier.weight(1f))
                ChromeMenu(qualityLabel, tr("选择清晰度"), qualities, onSelectQuality, onMenuOpen)
                ChromeMenu(speedText(speed), tr("倍速"), speeds, onSpeed, onMenuOpen)
            }
            IconButton(onClick = onOpenPlayerSettings) {
                Icon(Icons.Outlined.MoreVert, tr("更多"), tint = Color.White)
            }
        }
        Spacer(Modifier.weight(1f))
        Row(
            Modifier.fillMaxWidth().padding(horizontal = if (fullscreen) 12.dp else 4.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onTogglePlay) {
                Icon(
                    if (isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                    if (isPlaying) tr("暂停") else tr("播放"),
                    tint = Color.White
                )
            }
            VideoSeekBar(
                positionMs = positionMs,
                bufferedMs = bufferedMs,
                durationMs = durationMs,
                onPreview = onSeekPreview,
                onSeek = onSeek,
                modifier = Modifier.weight(1f)
            )
            Text(
                "${clockText(positionMs)} / ${formatPosition(durationMs)}",
                color = Color.White.copy(alpha = 0.92f),
                style = MaterialTheme.typography.labelSmall,
                maxLines = 1,
                modifier = Modifier.padding(start = 6.dp)
            )
            if (fullscreen) {
                Spacer(Modifier.width(8.dp))
                IconButton(onClick = { onToggleDanmaku(!danmakuOn) }) {
                    Icon(
                        if (danmakuOn) Icons.Filled.Subtitles else Icons.Outlined.SubtitlesOff,
                        tr("显示弹幕"),
                        tint = if (danmakuOn) MaterialTheme.colorScheme.primary else Color.White.copy(alpha = 0.7f)
                    )
                }
                IconButton(onClick = onOpenDanmakuSettings) {
                    Icon(Icons.Outlined.Tune, tr("弹幕设置"), tint = Color.White)
                }
                ChromeMenu(qualityLabel, tr("选择清晰度"), qualities, onSelectQuality, onMenuOpen)
                ChromeMenu(speedText(speed), tr("倍速"), speeds, onSpeed, onMenuOpen)
            }
            IconButton(onClick = onToggleFullscreen) {
                Icon(
                    if (fullscreen) Icons.Filled.FullscreenExit else Icons.Filled.Fullscreen,
                    if (fullscreen) tr("退出全屏") else tr("全屏"),
                    tint = Color.White
                )
            }
        }
    }
}

private fun qualityOptions(accept: List<Int>, labels: List<String>): List<Pair<Int, String>> =
    accept.mapIndexed { i, qn -> qn to (labels.getOrNull(i)?.takeIf { it.isNotBlank() } ?: "${qn}P") }

/** 等数据时画面中间的提示：转圈和下载速度；卡久了、又有更低的清晰度时，给一个直接打开清晰度菜单的按钮。 */
@Composable
internal fun BufferingHint(
    bytesPerSecond: Long,
    source: PlaySource?,
    stalledLong: Boolean,
    onSelectQuality: (Int) -> Unit,
    onMenuOpen: (Boolean) -> Unit,
    modifier: Modifier = Modifier
) {
    Column(modifier, horizontalAlignment = Alignment.CenterHorizontally) {
        CircularProgressIndicator(color = MaterialTheme.colorScheme.primary, strokeWidth = 3.dp, modifier = Modifier.size(36.dp))
        // 播放地址还没取到时谈不上速度
        if (source == null) return@Column
        Spacer(Modifier.height(8.dp))
        Text(
            bufferingText(bytesPerSecond), color = Color.White, style = MaterialTheme.typography.labelMedium,
            modifier = Modifier.clip(RoundedCornerShape(50)).background(Color.Black.copy(alpha = 0.5f))
                .padding(horizontal = 10.dp, vertical = 3.dp)
        )
        if (stalledLong && source.acceptQuality.any { it < source.quality }) {
            Spacer(Modifier.height(8.dp))
            Box(Modifier.clip(RoundedCornerShape(50)).background(Color.White.copy(alpha = 0.22f))) {
                ChromeMenu(
                    tr("网速较慢，降低画质"), tr("选择清晰度"), qualityOptions(source.acceptQuality, source.acceptLabels),
                    onSelectQuality, onMenuOpen, selected = source.quality
                )
            }
        }
    }
}

/** 控制条上的文字按钮，点开是一个单选菜单（清晰度、倍速）。 */
@Composable
private fun <T> ChromeMenu(
    label: String,
    description: String,
    options: List<Pair<T, String>>,
    onSelect: (T) -> Unit,
    onOpen: (Boolean) -> Unit,
    /** 正在用的选项；不给就按文字和 [label] 一样来认。 */
    selected: T? = null
) {
    var expanded by remember { mutableStateOf(false) }
    fun show(open: Boolean) {
        expanded = open
        onOpen(open)
    }
    Box {
        Box(
            Modifier
                .height(40.dp)
                .clip(RoundedCornerShape(50))
                .clickable(enabled = options.size > 1, role = Role.Button, onClickLabel = description) { show(true) }
                .padding(horizontal = 10.dp),
            contentAlignment = Alignment.Center
        ) {
            Text(label, color = Color.White, style = MaterialTheme.typography.labelMedium, maxLines = 1)
        }
        NekoDropdownMenu(expanded = expanded, onDismissRequest = { show(false) }) {
            options.forEach { (value, text) ->
                DropdownMenuItem(
                    text = {
                        Text(text, color = if (if (selected != null) value == selected else text == label) MaterialTheme.colorScheme.primary else Color.Unspecified)
                    },
                    onClick = { show(false); onSelect(value) }
                )
            }
        }
    }
}

private fun Context.findActivity(): ComponentActivity? {
    var ctx: Context? = this
    while (ctx is ContextWrapper) {
        if (ctx is ComponentActivity) return ctx
        ctx = ctx.baseContext
    }
    return null
}
