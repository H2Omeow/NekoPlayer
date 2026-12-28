package top.nekoh2o.player.ui.screens.video

import top.nekoh2o.player.ui.components.bufferingText
import top.nekoh2o.player.ui.components.rememberStalledLong
import top.nekoh2o.player.ui.components.NekoDropdownMenu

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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.media3.common.util.UnstableApi
import androidx.media3.ui.AspectRatioFrameLayout
import androidx.media3.ui.PlayerView
import kotlinx.coroutines.delay
import top.nekoh2o.player.data.bilibili.BiliChapter
import top.nekoh2o.player.data.bilibili.BiliSubtitle
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.bilibili.PlaySource
import top.nekoh2o.player.data.store.DanmakuSettings
import top.nekoh2o.player.data.store.PlayerSettings
import top.nekoh2o.player.i18n.NekoI18n.tr

private const val LONG_PRESS_MS = 420L

/** 播放器里的字幕菜单；[failed] 是没取到，这时只能重试。 */
@Stable
class SubtitleMenu(
    val tracks: List<BiliSubtitle>,
    val current: BiliSubtitle?,
    val failed: Boolean,
    /** 换成这一份，null 是关闭。 */
    val onSelect: (BiliSubtitle?) -> Unit,
    val onRetry: () -> Unit,
    /** 菜单最后一项「生成字幕」；不提供时是 null。 */
    val generate: SubtitleGenerate? = null,
    /** 把字幕存成文件；不提供时是 null。 */
    val onSave: (() -> Unit)? = null
)

class SubtitleGenerate(val label: String, val onClick: () -> Unit)

/** 菜单里代表「生成字幕」的那一项，不是真的字幕。 */
private val GENERATE = BiliSubtitle("", "", "")

/** 「保存字幕」那一项。 */
private val SAVE = BiliSubtitle("save", "", "")

/** 全屏时比这还窄（手机竖着），进度条单独占一行。 */
private val StackedWidth = 560.dp

/** 控制条占掉的高度，字幕和续播提示要让到它上面；分了章节、进度条单独一行时各多一行。 */
internal fun chromeHeight(chapters: Boolean, stacked: Boolean): Dp =
    56.dp + (if (chapters) 36.dp else 0.dp) + (if (stacked) 36.dp else 0.dp)

/**
 * 播放器画面和控制条。播放器本体是 [core]，不归这里管：画面离开界面时只摘下画面，声音继续。
 */
@OptIn(UnstableApi::class)
@Composable
fun VideoPlayerBox(
    core: VideoCore,
    source: PlaySource?,
    title: String,
    /** 第一帧出来之前垫着的封面。 */
    cover: String = "",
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
    /** 全屏时控制条上的「发弹幕」。 */
    onComposeDanmaku: (() -> Unit)? = null,
    /** 没有字幕时为 null。 */
    subtitles: SubtitleMenu? = null,
    subtitleText: () -> String = { "" },
    chapters: List<BiliChapter> = emptyList(),
    /** 在系统小窗里：只留画面和字幕。 */
    pip: Boolean = false,
    /** 播放器正在收起（高度小于完整高度）：不显示控制条，也不响应亮度/音量滑动。 */
    collapsing: Boolean = false,
    /** 互动视频播完后由 [overlay] 给出选项，不显示「重新播放」。 */
    showEnded: Boolean = true,
    modifier: Modifier = Modifier,
    /** 叠在画面和控制条之上的内容：续播提示、互动视频的选项。给的是下面的控制条现在占多高，没显示是 0。 */
    overlay: @Composable BoxScope.(chromeHeight: Dp) -> Unit = {}
) {
    val context = LocalContext.current
    val activity = remember(context) { context.activity() }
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
        onDispose { activity?.window?.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) }
    }
    // 滑动调过的亮度一直用到离开页面，暂停时不变回去
    DisposableEffect(Unit) {
        onDispose { activity?.window?.let { w -> w.attributes = w.attributes.apply { screenBrightness = -1f } } }
    }

    var controlsVisible by remember { mutableStateOf(true) }
    var seekPreviewMs by remember { mutableStateOf<Long?>(null) }
    var gestureHint by remember { mutableStateOf<String?>(null) }
    var hintValue by remember { mutableFloatStateOf(0f) }
    var draggingBrightness by remember { mutableStateOf(false) }
    var speedBeforeBoost by remember { mutableFloatStateOf(1f) }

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

    var width by remember { mutableIntStateOf(0) }
    val stacked = fullscreen && with(LocalDensity.current) { width.toDp() } < StackedWidth

    Box(
        modifier
            .background(Color.Black)
            .onSizeChanged { width = it.width }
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
                    // 和 B 站一样，双击哪里都是暂停、播放
                    onDoubleTap = { core.togglePlay() },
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

        if (core.aspect == null && cover.isNotEmpty()) {
            biliImage(cover, Modifier.fillMaxSize(), ContentScale.Fit)
            Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f)))
        }

        // 弹幕层（在画面之上、控制条之下）；系统小窗里字太大，只留画面
        if (!pip) DanmakuOverlay(
            items = danmaku,
            settings = danmakuSettings,
            playing = isPlaying,
            // 控制条的进度每秒只更新几次，弹幕跟着它走会一顿一顿的
            positionProvider = { if (core.isPlaying) core.currentPosition() else core.positionMs },
            modifier = Modifier.fillMaxSize().padding(horizontal = 6.dp, vertical = 2.dp)
        )
        val chrome = controlsVisible && !collapsing && !pip
        val chromeHeight = if (chrome) chromeHeight(chapters.isNotEmpty(), stacked) else 0.dp
        if (!collapsing) SubtitleText(subtitleText, pip, chromeHeight)

        // 顶部/底部渐隐遮罩 + 控制条
        AnimatedVisibility(visible = chrome, enter = fadeIn(), exit = fadeOut()) {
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
                    subtitles = subtitles,
                    chapters = chapters,
                    fullscreen = fullscreen,
                    onBack = onBack,
                    onTogglePlay = core::togglePlay,
                    onSeekPreview = { seekPreviewMs = it },
                    onSeek = core::seekTo,
                    onToggleDanmaku = onToggleDanmaku,
                    onComposeDanmaku = onComposeDanmaku,
                    onOpenDanmakuSettings = onOpenDanmakuSettings,
                    onSpeed = core::changeSpeed,
                    onMenuOpen = { menuOpen = it },
                    onToggleFullscreen = onToggleFullscreen,
                    onOpenPlayerSettings = onOpenPlayerSettings
                )
            }
        }

        if (pip) {
            if (core.buffering) CircularProgressIndicator(Modifier.align(Alignment.Center).size(24.dp), strokeWidth = 2.dp)
            return@Box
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

        gestureHint?.let { hint ->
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

        overlay(chromeHeight)
    }
}

/** 字幕：贴着画面底部，控制条出来时让到 [lift] 上面。字号跟着画面大小走，不跟系统字号。 */
@Composable
internal fun BoxScope.SubtitleText(text: () -> String, pip: Boolean, lift: Dp) {
    val current by rememberUpdatedState(text)
    val shown by remember { derivedStateOf { current() } }
    if (shown.isEmpty()) return
    BoxWithConstraints(Modifier.matchParentSize()) {
        val size = minOf(maxWidth * 0.045f, maxHeight * 0.06f).coerceIn(if (pip) 8.dp else 12.dp, 28.dp)
        val style = with(LocalDensity.current) {
            MaterialTheme.typography.bodyMedium.copy(fontSize = size.toSp(), lineHeight = (size * 1.4f).toSp())
        }
        Text(
            shown,
            color = Color.White,
            style = style,
            textAlign = TextAlign.Center,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(start = 16.dp, end = 16.dp, bottom = maxOf(lift, maxHeight * 0.05f))
                .clip(RoundedCornerShape(4.dp))
                .background(Color.Black.copy(alpha = 0.6f))
                .padding(horizontal = 8.dp, vertical = 2.dp)
        )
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
 * 控制条。小窗里上面一行是返回、字幕、清晰度、倍速、更多，下面一行是播放、进度、时间、全屏，中间完全留给画面；
 * 标题和弹幕开关在小窗下方就有，只有全屏时才放进来。竖着全屏放不下一行，进度条单独占一行。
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
    onOpenPlayerSettings: () -> Unit,
    subtitles: SubtitleMenu? = null,
    chapters: List<BiliChapter> = emptyList(),
    onComposeDanmaku: (() -> Unit)? = null
) {
    val qualities = remember(acceptQuality, acceptLabels) { qualityOptions(acceptQuality, acceptLabels) }
    val speeds = SpeedSteps.map { it to speedText(it) }

    @Composable
    fun Menus() {
        subtitles?.let { SubtitleButton(it, onMenuOpen) }
        ChromeMenu(qualityLabel, tr("选择清晰度"), qualities, onSelectQuality, onMenuOpen)
        ChromeMenu(speedText(speed), tr("倍速"), speeds, onSpeed, onMenuOpen)
    }

    @Composable
    fun PlayButton() = IconButton(onClick = onTogglePlay) {
        Icon(
            if (isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow,
            if (isPlaying) tr("暂停") else tr("播放"),
            tint = Color.White
        )
    }

    @Composable
    fun RowScope.Progress() {
        VideoSeekBar(
            positionMs = positionMs,
            bufferedMs = bufferedMs,
            durationMs = durationMs,
            onPreview = onSeekPreview,
            onSeek = onSeek,
            chapters = chapters,
            modifier = Modifier.weight(1f)
        )
        Text(
            "${clockText(positionMs)} / ${formatPosition(durationMs)}",
            color = Color.White.copy(alpha = 0.92f),
            style = MaterialTheme.typography.labelSmall,
            maxLines = 1,
            modifier = Modifier.padding(start = 6.dp)
        )
    }

    @Composable
    fun DanmakuButtons() {
        IconButton(onClick = { onToggleDanmaku(!danmakuOn) }) {
            Icon(
                if (danmakuOn) Icons.Filled.Subtitles else Icons.Outlined.SubtitlesOff,
                tr("显示弹幕"),
                tint = if (danmakuOn) MaterialTheme.colorScheme.primary else Color.White.copy(alpha = 0.7f)
            )
        }
        if (onComposeDanmaku != null) IconButton(onClick = onComposeDanmaku) {
            Icon(Icons.Outlined.Edit, tr("发弹幕"), tint = Color.White)
        }
        IconButton(onClick = onOpenDanmakuSettings) {
            Icon(Icons.Outlined.Tune, tr("弹幕设置"), tint = Color.White)
        }
    }

    @Composable
    fun FullscreenButton() = IconButton(onClick = onToggleFullscreen) {
        Icon(
            if (fullscreen) Icons.Filled.FullscreenExit else Icons.Filled.Fullscreen,
            if (fullscreen) tr("退出全屏") else tr("全屏"),
            tint = Color.White
        )
    }

    BoxWithConstraints(Modifier.fillMaxSize().then(if (fullscreen) Modifier.displayCutoutPadding() else Modifier)) {
        val narrow = maxWidth < StackedWidth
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
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f)
                    )
                } else {
                    Spacer(Modifier.weight(1f))
                    Menus()
                }
                IconButton(onClick = onOpenPlayerSettings) {
                    Icon(Icons.Outlined.MoreVert, tr("更多"), tint = Color.White)
                }
            }
            Spacer(Modifier.weight(1f))
            if (chapters.isNotEmpty()) {
                val current = chapters.indexOfLast { it.startMs <= positionMs }.coerceAtLeast(0)
                ChromeMenu(
                    label = chapters[current].title,
                    description = tr("章节"),
                    options = chapters.mapIndexed { i, chapter -> i to "${clockText(chapter.startMs)}　${chapter.title}" },
                    onSelect = { onSeek(chapters[it].startMs) },
                    onOpen = onMenuOpen,
                    selected = { i, _ -> i == current },
                    modifier = Modifier.padding(start = if (fullscreen) 14.dp else 6.dp).widthIn(max = 260.dp)
                )
            }
            Row(
                Modifier.fillMaxWidth().padding(horizontal = if (fullscreen) 12.dp else 4.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                if (fullscreen && narrow) {
                    Progress()
                    Spacer(Modifier.width(8.dp))
                } else {
                    PlayButton()
                    Progress()
                    if (fullscreen) {
                        Spacer(Modifier.width(8.dp))
                        DanmakuButtons()
                        Menus()
                    }
                    FullscreenButton()
                }
            }
            if (fullscreen && narrow) {
                Row(
                    Modifier.fillMaxWidth().padding(start = 4.dp, end = 4.dp, bottom = 8.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    PlayButton()
                    DanmakuButtons()
                    Spacer(Modifier.weight(1f))
                    Menus()
                    FullscreenButton()
                }
            }
        }
    }
}

/** 字幕按钮：点开选语言或关闭；没取到时点开是重试。 */
@Composable
private fun SubtitleButton(menu: SubtitleMenu, onOpen: (Boolean) -> Unit) {
    if (menu.failed) {
        ChromeMenu(
            tr("字幕"), tr("字幕"), listOf(Unit to tr("没取到字幕，点击重试")), { menu.onRetry() }, onOpen,
            selected = { _, _ -> false }, icon = Icons.Outlined.ClosedCaptionOff, enabled = true
        )
    } else {
        val tracks = if (menu.tracks.isEmpty()) emptyList()
        else listOf<Pair<BiliSubtitle?, String>>(null to tr("关闭字幕")) + menu.tracks.map { it to it.name }
        ChromeMenu(
            tr("字幕"), tr("字幕"),
            tracks + listOfNotNull(menu.onSave?.takeIf { tracks.isNotEmpty() }?.let { SAVE to tr("保存字幕") }, menu.generate?.let { GENERATE to it.label }),
            { track ->
                when {
                    track === GENERATE -> menu.generate?.onClick?.invoke()
                    track === SAVE -> menu.onSave?.invoke()
                    else -> menu.onSelect(track)
                }
            },
            onOpen,
            selected = { track, _ -> track == menu.current },
            icon = if (menu.current == null) Icons.Outlined.ClosedCaptionOff else Icons.Filled.ClosedCaption,
            enabled = true
        )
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
                    onSelectQuality, onMenuOpen, selected = { quality, _ -> quality == source.quality }
                )
            }
        }
    }
}

/** 控制条上的按钮，点开是一个单选菜单（清晰度、倍速、字幕、章节）；给了 [icon] 就显示图标，不显示文字。 */
@Composable
private fun <T> ChromeMenu(
    label: String,
    description: String,
    options: List<Pair<T, String>>,
    onSelect: (T) -> Unit,
    onOpen: (Boolean) -> Unit,
    modifier: Modifier = Modifier,
    /** 哪个是正在用的；不给就看文字和 [label] 是不是一样。 */
    selected: (T, String) -> Boolean = { _, text -> text == label },
    icon: ImageVector? = null,
    enabled: Boolean = options.size > 1
) {
    var expanded by remember { mutableStateOf(false) }
    fun show(open: Boolean) {
        expanded = open
        onOpen(open)
    }
    Box(modifier) {
        Box(
            Modifier
                .height(40.dp)
                .clip(RoundedCornerShape(50))
                .clickable(enabled = enabled, role = Role.Button, onClickLabel = description) { show(true) }
                .padding(horizontal = 10.dp),
            contentAlignment = Alignment.Center
        ) {
            if (icon != null) Icon(icon, description, tint = Color.White, modifier = Modifier.size(22.dp))
            else Text(label, color = Color.White, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        NekoDropdownMenu(expanded = expanded, onDismissRequest = { show(false) }) {
            options.forEach { (value, text) ->
                DropdownMenuItem(
                    text = {
                        Text(text, color = if (selected(value, text)) MaterialTheme.colorScheme.primary else Color.Unspecified)
                    },
                    onClick = { show(false); onSelect(value) }
                )
            }
        }
    }
}
