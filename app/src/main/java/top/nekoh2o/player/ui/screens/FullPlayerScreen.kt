package top.nekoh2o.player.ui.screens

import top.nekoh2o.player.data.repo.CitSource
import top.nekoh2o.player.ui.SystemPermissions
import top.nekoh2o.player.ui.components.bufferingText
import top.nekoh2o.player.ui.components.rememberStalledLong
import androidx.compose.ui.draw.clip

import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.ui.unit.Constraints
import top.nekoh2o.player.ui.components.songKey

import top.nekoh2o.player.ui.PlaybackProgress

import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoBottomSheet

import top.nekoh2o.player.data.plugins.qualityKey
import top.nekoh2o.player.i18n.NekoI18n.tr

import android.content.res.Configuration
import android.os.Build
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.Crossfade
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.automirrored.outlined.Comment
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.DragHandle
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Repeat
import androidx.compose.material.icons.filled.RepeatOne
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.filled.Shuffle
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.OndemandVideo
import androidx.compose.material.icons.outlined.Speed
import androidx.compose.material.icons.outlined.Subtitles
import androidx.compose.material.icons.outlined.GraphicEq
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.SubtitlesOff
import androidx.compose.material.icons.outlined.Timer
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.blur
import androidx.compose.ui.draw.scale
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.ExperimentalTextApi
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import sh.calvin.reorderable.ReorderableItem
import sh.calvin.reorderable.rememberReorderableLazyListState
import top.nekoh2o.player.asr.LyricGenerator
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.local.isLocal
import top.nekoh2o.player.data.model.BgSource
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.model.LyricWord
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.model.SpectrumSettings
import top.nekoh2o.player.ui.PlayMode
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.UiState
import top.nekoh2o.player.ui.a11y.clickableRow
import top.nekoh2o.player.ui.a11y.toggleSemantics
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.FavoriteButton
import top.nekoh2o.player.ui.components.SpectrumRing
import top.nekoh2o.player.ui.components.spectrumVisible
import top.nekoh2o.player.ui.components.songArtist
import top.nekoh2o.player.ui.components.songSourceLabel
import top.nekoh2o.player.ui.festival.lanternThumb
import top.nekoh2o.player.ui.local.LocalAsk
import top.nekoh2o.player.ui.theme.LocalFestive
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

// 播放器铺在封面 / 壁纸上，文字固定用白色系，不跟随主题
private val TextMain = Color.White
private val TextSub = Color.White.copy(alpha = 0.7f)
private val LyricIdle = Color.White.copy(alpha = 0.45f)

/** 全屏播放器的操作回调。 */
class PlayerControls(
    val onClose: () -> Unit,
    val onTogglePlay: () -> Unit,
    val onPrev: () -> Unit,
    val onNext: () -> Unit,
    val onCycleMode: () -> Unit,
    val onSeek: (Long) -> Unit,
    val onToggleFav: () -> Unit,
    val onQueue: () -> Unit,
    val onSpeed: () -> Unit,
    val onTimer: () -> Unit,
    val onDownload: () -> Unit,
    val onComments: () -> Unit,
    val onFloating: () -> Unit,
    val onDynamicLyrics: () -> Unit,
    val onShare: () -> Unit,
    val onWatchVideo: () -> Unit,
    /** 缓冲太慢时打开播放音质选项。 */
    val onLowerQuality: () -> Unit = {},
    /** 看本地文件的信息。 */
    val onFileInfo: () -> Unit = {},
    /** 开关封面周围的频谱。 */
    val onSpectrum: () -> Unit = {},
    val lyric: LyricControls = LyricControls()
)

@Composable
fun FullPlayerScreen(vm: PlayerViewModel, onClose: () -> Unit) {
    val state by vm.ui.collectAsState()
    val progress by vm.playbackProgress.collectAsState()
    val cur = state.current
    var showQueue by remember { mutableStateOf(false) }
    var showSpeedDialog by remember { mutableStateOf(false) }
    var showTimerDialog by remember { mutableStateOf(false) }
    var showFloatingPermDialog by remember { mutableStateOf(false) }
    // 窗口开着时自动切到下一首，下载和评论的还是点开时那首
    var downloading by remember { mutableStateOf<Song?>(null) }
    var commenting by remember { mutableStateOf<Song?>(null) }
    var showPlayQuality by remember { mutableStateOf(false) }
    var showLyrics by remember { mutableStateOf(false) }
    var showDynamicLyrics by remember { mutableStateOf(false) }
    // 正在修正哪首歌：切歌后还是改原来那首
    var editing by remember { mutableStateOf<Pair<Song, List<LyricLine>>?>(null) }
    val context = LocalContext.current
    // 设置中强制横屏时始终用横屏布局，否则跟随设备方向
    val landscape = state.settings.landscapeMode ||
        LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE

    val controls = remember(vm) {
        PlayerControls(
            onClose = onClose,
            onTogglePlay = vm::togglePlay,
            onPrev = vm::prev,
            onNext = vm::next,
            onCycleMode = vm::cyclePlayMode,
            onSeek = vm::seekTo,
            onToggleFav = { vm.ui.value.current?.let(vm::toggleFav) },
            onQueue = { showQueue = true },
            onSpeed = { showSpeedDialog = true },
            onTimer = { showTimerDialog = true },
            onDownload = { downloading = vm.ui.value.current },
            onComments = { commenting = vm.ui.value.current },
            onFloating = {
                if (!SystemPermissions.canDrawOverlays(context)) showFloatingPermDialog = true
                else vm.toggleFloatingLyric(context)
            },
            onDynamicLyrics = { showDynamicLyrics = true },
            onShare = { vm.socialVm.openShareComposer(vm.ui.value.current) },
            onWatchVideo = {
                // 本地视频盖在播放器上面，关掉就回来
                if (vm.ui.value.current?.isLocal == true) vm.watchCurrentLocal() else { vm.watchCurrentVideo(); onClose() }
            },
            onFileInfo = { vm.ui.value.current?.let { vm.localMedia.ask(LocalAsk.Info(it)) } },
            onLowerQuality = { showPlayQuality = true },
            onSpectrum = { vm.ui.value.settings.spectrum.let { vm.setSpectrum(it.copy(enabled = !it.enabled)) } },
            lyric = LyricControls(
                onNudge = vm::nudgeLyric,
                onReset = vm::resetLyricOffset,
                onAlign = vm::alignLyricToNow,
                onEdit = { vm.ui.value.run { current?.let { editing = it to lyrics } } },
                onSave = { to -> vm.ui.value.run { current?.let { vm.saveLyric(it, lyrics, to) } } },
                onWithdraw = vm::withdrawLyric,
                onSource = vm::chooseLyricSource,
                onGenerate = { vm.ui.value.current?.let { LyricGenerator.request(context, it) } },
                onCancelGenerate = { vm.ui.value.current?.let(LyricGenerator::cancel) },
                onDeleteGenerated = vm::deleteGeneratedLyric
            )
        )
    }

    FullPlayerContent(
        state = state,
        progress = progress,
        isFav = cur != null && vm.isFav(cur),
        landscape = landscape,
        showLyrics = showLyrics,
        onToggleLyrics = { showLyrics = !showLyrics },
        controls = controls
    )

    if (showDynamicLyrics) DynamicLyricsScreen(
        state = state,
        progress = progress,
        onClose = { showDynamicLyrics = false },
        onToggle = vm::togglePlay,
        onPrevious = vm::prev,
        onNext = vm::next,
        onSeek = vm::seekTo
    )
    editing?.let { (song, lines) ->
        LyricEditorDialog(
            title = song.nm,
            lines = lines,
            positionMs = progress.positionMs,
            isPlaying = state.isPlaying,
            saving = state.lyricInfo.saving,
            onToggle = vm::togglePlay,
            onSeek = vm::seekTo,
            onSave = { fixed, to -> vm.saveLyric(song, fixed, to) { editing = null } },
            onClose = { editing = null },
            canShare = BiliMusic.isBili(song)
        )
    }
    commenting?.let { song ->
        SongCommentsSheet(
            song,
            onOpenProfile = { vm.socialVm.openProfile(it) },
            onReport = { vm.socialVm.community.openReport("c$it") }
        ) { commenting = null }
    }
    if (showQueue) QueueSheet(vm, onDismiss = { showQueue = false })
    if (showFloatingPermDialog) {
        NekoAlertDialog(
            onDismissRequest = { showFloatingPermDialog = false },
            title = { Text(tr("需要悬浮窗权限")) },
            text = { Text(tr("悬浮歌词需要「显示在其他应用上层」权限，才能在其他应用和锁屏界面上显示当前歌词。")) },
            confirmButton = {
                TextButton(onClick = { showFloatingPermDialog = false; vm.toggleFloatingLyric(context) }) { Text(tr("去授权")) }
            },
            dismissButton = {
                TextButton(onClick = { showFloatingPermDialog = false }, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) }
            }
        )
    }
    if (showSpeedDialog) {
        OptionDialog(
            title = tr("播放速度"),
            options = listOf(0.5f, 0.75f, 1.0f, 1.25f, 1.5f, 2.0f).map { it to "${it}x" },
            current = state.settings.playbackSpeed,
            onSelect = { vm.setPlaybackSpeed(it); showSpeedDialog = false },
            onDismiss = { showSpeedDialog = false }
        )
    }
    if (showTimerDialog) {
        OptionDialog(
            title = tr("定时关闭"),
            options = listOf(0 to tr("不开启"), 15 to tr("{minutes} 分钟", "minutes" to 15), 30 to tr("{minutes} 分钟", "minutes" to 30), 45 to tr("{minutes} 分钟", "minutes" to 45), 60 to tr("{minutes} 分钟", "minutes" to 60)),
            current = state.sleepMinutes,
            onSelect = { vm.setSleepTimer(it); showTimerDialog = false },
            onDismiss = { showTimerDialog = false }
        )
    }
    if (showPlayQuality) {
        OptionDialog(
            title = tr("播放音质"),
            options = qualityLevels(),
            current = state.quality,
            onSelect = { vm.switchQualityNow(it); showPlayQuality = false },
            onDismiss = { showPlayQuality = false }
        )
    }
    downloading?.let { song ->
        QualityDialog(
            song = song,
            current = state.quality,
            onSelect = { q ->
                downloading = null
                vm.downloadSong(song, q)
            },
            onDismiss = { downloading = null }
        )
    }
}

@Composable
fun FullPlayerContent(
    state: UiState,
    progress: PlaybackProgress,
    isFav: Boolean,
    landscape: Boolean,
    showLyrics: Boolean,
    onToggleLyrics: () -> Unit,
    controls: PlayerControls
) {
    val cur = state.current
    Box(Modifier.fillMaxSize().background(Color.Black)) {
        val background = when (state.settings.fpBgSource) {
            BgSource.WALLPAPER -> state.wallpaperUrl
            BgSource.COVER -> cur?.pc?.let { "$it?param=800y800" }
        }
        AsyncImage(
            model = background,
            contentDescription = null,
            contentScale = ContentScale.Crop,
            modifier = Modifier.fillMaxSize().blur(state.settings.fpBlurRadius.dp)
        )
        // 遮罩 + 底部加深，保证控件区域的白字在亮色封面上也清晰
        Box(
            Modifier
                .fillMaxSize()
                .background(Color.Black.copy(alpha = state.settings.fpMaskAlpha))
                .background(Brush.verticalGradient(0.5f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.45f)))
        )
        if (landscape) LandscapeLayout(state, progress, isFav, controls)
        else PortraitLayout(state, progress, isFav, showLyrics, onToggleLyrics, controls)
    }
}

@Composable
private fun PortraitLayout(
    state: UiState,
    progress: PlaybackProgress,
    isFav: Boolean,
    showLyrics: Boolean,
    onToggleLyrics: () -> Unit,
    controls: PlayerControls
) {
    val cur = state.current
    Column(
        Modifier
            .fillMaxSize()
            .windowInsetsPadding(WindowInsets.systemBars)
    ) {
        PlayerTopBar(
            song = cur,
            controls = controls,
            modifier = Modifier.padding(horizontal = NekoSpace.sm),
            showLyrics = showLyrics,
            onToggleLyrics = onToggleLyrics
        )
        // 平板竖屏：封面、进度条和按钮限宽居中，不横跨整块屏幕；手机上宽度本来就不到这个值
        val tablet = LocalConfiguration.current.screenWidthDp >= 600
        Column(
            Modifier
                .weight(1f)
                .align(Alignment.CenterHorizontally)
                .widthIn(max = 600.dp)
                .fillMaxWidth()
                .padding(horizontal = NekoSpace.xl)
        ) {
            Box(
                Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .clickable(onClickLabel = if (showLyrics) tr("显示封面") else tr("显示歌词"), role = Role.Button) { onToggleLyrics() },
                contentAlignment = Alignment.Center
            ) {
                Crossfade(targetState = showLyrics, animationSpec = tween(300), label = "lyrics_cover_toggle") { show ->
                    if (show) {
                        LyricView(state, progress, controls, Modifier.fillMaxSize())
                    } else {
                        Column(
                            Modifier.fillMaxSize(),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.Center
                        ) {
                            PlayerArtwork(
                                cur?.pc,
                                state.isPlaying,
                                state.settings.spectrum,
                                // 不要求占满宽度：矮屏幕上高度不够，封面跟着变小，不压到下面的歌名
                                Modifier.weight(1f, fill = false).widthIn(max = if (tablet) 440.dp else if (state.settings.spectrum.enabled) 372.dp else 340.dp)
                            )
                            val preview = state.lyrics.getOrNull(progress.lyricIndex) ?: state.lyrics.firstOrNull()
                            if (preview != null) {
                                Spacer(Modifier.height(NekoSpace.lg))
                                Text(
                                    preview.text,
                                    color = TextMain.copy(alpha = 0.88f),
                                    style = MaterialTheme.typography.bodyMedium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    textAlign = TextAlign.Center
                                )
                                preview.translation?.takeIf { it.isNotBlank() }?.let { trans ->
                                    Text(
                                        trans,
                                        color = TextSub,
                                        style = MaterialTheme.typography.bodySmall,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        textAlign = TextAlign.Center,
                                        modifier = Modifier.padding(top = 2.dp)
                                    )
                                }
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(NekoSpace.lg))
            TrackHeader(cur, isFav, controls)
            Spacer(Modifier.height(NekoSpace.sm))
            ProgressBar(progress, controls.onSeek, controls.onLowerQuality.takeIf { canLowerQuality(state) })
            Transport(state, controls, Modifier.padding(vertical = NekoSpace.sm))
            ActionRow(state, controls, Modifier.padding(bottom = NekoSpace.lg))
        }
    }
}

@Composable
private fun LandscapeLayout(state: UiState, progress: PlaybackProgress, isFav: Boolean, controls: PlayerControls) {
    val cur = state.current
    Row(
        Modifier
            .fillMaxSize()
            .windowInsetsPadding(WindowInsets.systemBars)
            .padding(start = NekoSpace.sm, end = NekoSpace.xl)
    ) {
        Column(Modifier.weight(0.42f).fillMaxHeight()) {
            PlayerTopBar(cur, controls)
            // 左右留出和下方歌名一样的边距：平板横屏时封面会被列宽撑满，否则贴着屏幕边缘
            Box(Modifier.weight(1f).fillMaxWidth().padding(horizontal = NekoSpace.lg), contentAlignment = Alignment.Center) {
                PlayerArtwork(cur?.pc, state.isPlaying, state.settings.spectrum, Modifier.fillMaxHeight(0.9f))
            }
            TrackHeader(cur, isFav, controls, Modifier.padding(start = NekoSpace.lg, bottom = NekoSpace.lg))
        }
        Spacer(Modifier.width(NekoSpace.xxl))
        Column(Modifier.weight(0.58f).fillMaxHeight()) {
            LyricView(state, progress, controls, Modifier.weight(1f).fillMaxWidth())
            ProgressBar(progress, controls.onSeek, controls.onLowerQuality.takeIf { canLowerQuality(state) })
            Transport(state, controls)
            ActionRow(state, controls, Modifier.padding(bottom = NekoSpace.md))
        }
    }
}

@Composable
private fun PlayerTopBar(
    song: Song?,
    controls: PlayerControls,
    modifier: Modifier = Modifier,
    showLyrics: Boolean? = null,
    onToggleLyrics: (() -> Unit)? = null
) {
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = controls.onClose) {
            Icon(Icons.Filled.KeyboardArrowDown, contentDescription = tr("收起"), tint = TextMain)
        }
        Column(Modifier.weight(1f), horizontalAlignment = Alignment.CenterHorizontally) {
            if (showLyrics != null && onToggleLyrics != null) {
                Surface(
                    shape = RoundedCornerShape(50),
                    color = Color.White.copy(alpha = 0.12f)
                ) {
                    Row(Modifier.padding(2.dp), verticalAlignment = Alignment.CenterVertically) {
                        listOf(false to tr("封面"), true to tr("歌词")).forEach { (isLyricTab, label) ->
                            val selected = showLyrics == isLyricTab
                            Text(
                                label,
                                style = MaterialTheme.typography.labelMedium,
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                color = if (selected) Color.Black else TextSub,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(50))
                                    .background(if (selected) TextMain else Color.Transparent)
                                    .clickable(role = Role.Tab) { if (!selected) onToggleLyrics() }
                                    .padding(horizontal = 14.dp, vertical = 4.dp)
                            )
                        }
                    }
                }
            } else {
                Text(tr("正在播放"), style = MaterialTheme.typography.labelMedium, color = TextSub)
            }
            if (song != null) {
                Text(
                    songSourceLabel(song),
                    style = MaterialTheme.typography.labelSmall,
                    color = TextSub,
                    modifier = Modifier.padding(top = 2.dp)
                )
            }
        }
        if (song?.isLocal != true) IconButton(onClick = controls.onShare) {
            Icon(Icons.Filled.Share, contentDescription = tr("分享歌曲"), tint = TextMain)
        }
        // 4.4 自带的浏览器内核太旧，动态歌词的网页跑不起来
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.LOLLIPOP) {
            IconButton(onClick = controls.onDynamicLyrics) {
                Icon(Icons.Filled.AutoAwesome, contentDescription = tr("动态歌词"), tint = TextMain)
            }
        }
    }
}

/** 圆角方形封面；暂停时略微缩小，播放时弹回。 */
@Composable
private fun PlayerArtwork(url: String?, playing: Boolean, spectrum: SpectrumSettings, modifier: Modifier = Modifier) {
    val scale by animateFloatAsState(
        targetValue = if (playing) 1f else 0.86f,
        animationSpec = spring(dampingRatio = Spring.DampingRatioLowBouncy, stiffness = Spring.StiffnessLow),
        label = "artwork_scale"
    )
    val cover: @Composable (Modifier, Shape) -> Unit = { place, shape ->
        Box(place.scale(scale).shadow(24.dp, shape, ambientColor = Color.Black, spotColor = Color.Black)) {
            Artwork(url, Modifier.fillMaxSize(), size = null, shape = shape, thumbnail = 600)
        }
    }
    if (spectrumVisible(spectrum)) SpectrumRing(spectrum, playing, url, modifier.aspectRatio(1f)) { cover(it, CircleShape) }
    else cover(modifier.aspectRatio(1f), RoundedCornerShape(NekoRadius.artwork))
}

@Composable
private fun TrackHeader(song: Song?, isFav: Boolean, controls: PlayerControls, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(
                song?.nm ?: tr("未在播放"),
                style = MaterialTheme.typography.titleLarge.copy(fontWeight = FontWeight.Bold),
                color = TextMain,
                maxLines = 1, overflow = TextOverflow.Ellipsis
            )
            val byline = when {
                song == null -> tr("从音乐页选一首歌")
                song.isLocal -> listOf(song.ar, song.local?.album.orEmpty()).filter { it.isNotBlank() }.joinToString(" · ")
                else -> song.ar
            }
            // 本地文件可能没写歌手，不留一行空的
            if (byline.isNotEmpty() || song?.isLocal != true) Text(
                byline,
                style = MaterialTheme.typography.bodyMedium,
                color = TextSub,
                maxLines = 1, overflow = TextOverflow.Ellipsis
            )
            song?.local?.let { media ->
                Spacer(Modifier.height(NekoSpace.xs))
                listOf(media.name, media.summary).forEach { line ->
                    Text(
                        line, style = MaterialTheme.typography.labelSmall, color = TextSub,
                        maxLines = 1, overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
        if (song != null) {
            if (BiliMusic.isBili(song) || song.local?.isVideo == true) {
                Row(
                    Modifier
                        .padding(start = NekoSpace.md)
                        .clip(RoundedCornerShape(50))
                        .background(Color.White.copy(alpha = 0.12f))
                        .clickable(role = Role.Button, onClick = controls.onWatchVideo)
                        .heightIn(min = 36.dp)
                        .padding(horizontal = NekoSpace.md),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Icon(Icons.Outlined.OndemandVideo, contentDescription = null, tint = TextMain, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(tr("看视频"), style = MaterialTheme.typography.labelMedium, color = TextMain, maxLines = 1)
                }
            }
            FavoriteButton(isFav, controls.onToggleFav, idleTint = TextSub)
        }
    }
}

@Composable
private fun Transport(state: UiState, controls: PlayerControls, modifier: Modifier = Modifier) {
    Row(
        modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically
    ) {
        val modeLabel = when (state.playMode) {
            PlayMode.LOOP -> tr("列表循环")
            PlayMode.SINGLE -> tr("单曲循环")
            PlayMode.RANDOM -> tr("随机播放")
        }
        IconButton(onClick = controls.onCycleMode, modifier = Modifier.toggleSemantics(tr("播放模式"), modeLabel)) {
            AnimatedContent(
                targetState = state.playMode,
                transitionSpec = {
                    (fadeIn(tween(200)) + scaleIn(tween(200), initialScale = 0.8f))
                        .togetherWith(fadeOut(tween(200)) + scaleOut(tween(200), targetScale = 0.8f))
                },
                label = "play_mode"
            ) { mode ->
                Icon(
                    when (mode) {
                        PlayMode.LOOP -> Icons.Filled.Repeat
                        PlayMode.SINGLE -> Icons.Filled.RepeatOne
                        PlayMode.RANDOM -> Icons.Filled.Shuffle
                    },
                    contentDescription = null, tint = TextSub
                )
            }
        }
        IconButton(onClick = controls.onPrev, modifier = Modifier.size(56.dp)) {
            Icon(Icons.Filled.SkipPrevious, contentDescription = tr("上一首"), tint = TextMain, modifier = Modifier.size(36.dp))
        }
        FilledIconButton(
            onClick = controls.onTogglePlay,
            modifier = Modifier.size(72.dp),
            colors = IconButtonDefaults.filledIconButtonColors(containerColor = TextMain, contentColor = Color.Black)
        ) {
            AnimatedContent(
                targetState = state.isPlaying,
                transitionSpec = {
                    (fadeIn(tween(150)) + scaleIn(tween(150), initialScale = 0.8f))
                        .togetherWith(fadeOut(tween(150)) + scaleOut(tween(150), targetScale = 0.8f))
                },
                label = "play_pause"
            ) { playing ->
                Icon(
                    if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow,
                    contentDescription = if (playing) tr("暂停") else tr("播放"),
                    modifier = Modifier.size(36.dp)
                )
            }
        }
        IconButton(onClick = controls.onNext, modifier = Modifier.size(56.dp)) {
            Icon(Icons.Filled.SkipNext, contentDescription = tr("下一首"), tint = TextMain, modifier = Modifier.size(36.dp))
        }
        IconButton(onClick = controls.onQueue) {
            Icon(Icons.AutoMirrored.Filled.QueueMusic, contentDescription = tr("播放列表"), tint = TextSub)
        }
    }
}

@Composable
private fun ActionRow(state: UiState, controls: PlayerControls, modifier: Modifier = Modifier) {
    val sleep = state.sleepMinutes
    val floating = state.settings.floatingLyricEnabled
    Row(modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceEvenly) {
        ActionItem(Icons.Outlined.Speed, "${state.settings.playbackSpeed}x", tr("倍速"), onClick = controls.onSpeed)
        ActionItem(
            Icons.Outlined.Timer, if (sleep > 0) tr("{minutes} 分钟", "minutes" to sleep) else tr("定时"), tr("定时关闭"),
            active = sleep > 0, state = if (sleep > 0) tr("已设定 {minutes} 分钟", "minutes" to sleep) else tr("未开启"), onClick = controls.onTimer
        )
        // 本地文件不用下载，网上也没有它的评论
        if (state.current?.isLocal == true) ActionItem(Icons.Outlined.Info, tr("信息"), tr("文件信息"), onClick = controls.onFileInfo)
        else {
            ActionItem(Icons.AutoMirrored.Outlined.Comment,tr("评论"), tr("查看歌曲评论"), onClick = controls.onComments)
            ActionItem(Icons.Outlined.Download, tr("下载"), tr("下载当前歌曲"), onClick = controls.onDownload)
        }
        ActionItem(
            if (floating) Icons.Outlined.Subtitles else Icons.Outlined.SubtitlesOff, tr("悬浮词"), tr("悬浮歌词"),
            active = floating, state = if (floating) tr("已开启") else tr("已关闭"), onClick = controls.onFloating
        )
        val spectrum = state.settings.spectrum.enabled
        ActionItem(
            Icons.Outlined.GraphicEq, tr("频谱"), tr("环形频谱"),
            active = spectrum, state = if (spectrum) tr("已开启") else tr("已关闭"), onClick = controls.onSpectrum
        )
    }
}

@Composable
private fun RowScope.ActionItem(
    icon: ImageVector,
    label: String,
    description: String,
    active: Boolean = false,
    state: String? = null,
    onClick: () -> Unit
) {
    val tint = if (active) MaterialTheme.colorScheme.primary else TextSub
    // 图标与文字合并为一个按钮节点，TalkBack 朗读「名称，状态，按钮」
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier
            .weight(1f)
            .clickable(onClick = onClick, role = Role.Button)
            .semantics(mergeDescendants = true) {
                contentDescription = description
                role = Role.Button
                state?.let { stateDescription = it }
            }
            .padding(horizontal = 2.dp, vertical = NekoSpace.xs)
    ) {
        Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(22.dp))
        Spacer(Modifier.height(2.dp))
        Text(label, style = MaterialTheme.typography.labelSmall, color = tint, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

/** B 站歌曲的音质由 B 站给、本地文件只有一种，这里不提供切换；本来就是最低一档时也没得降。 */
internal fun canLowerQuality(state: UiState): Boolean =
    state.current?.let { !BiliMusic.isBili(it) && !it.isLocal } == true && state.quality != qualityLevels().first().first

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ProgressBar(
    progress: PlaybackProgress,
    onSeek: (Long) -> Unit,
    /** 卡久了建议降低音质；没有更低的可选时是 null。 */
    onLowerQuality: (() -> Unit)?,
    stalledLong: Boolean = rememberStalledLong(progress.bufferSpeed != null)
) {
    val positionMs = progress.positionMs
    val durationMs = progress.durationMs
    var dragging by remember { mutableStateOf(false) }
    var dragValue by remember { mutableFloatStateOf(0f) }
    val fraction = if (durationMs > 0) positionMs.toFloat() / durationMs else 0f
    Column(Modifier.fillMaxWidth()) {
        Slider(
            value = (if (dragging) dragValue else fraction).coerceIn(0f, 1f),
            onValueChange = { dragging = true; dragValue = it },
            onValueChangeFinished = {
                dragging = false
                if (durationMs > 0) onSeek((dragValue * durationMs).toLong())
            },
            thumb = { ProgressThumb(dragging) },
            track = { sliderState ->
                val value = sliderState.value
                Canvas(Modifier.fillMaxWidth().height(4.dp)) {
                    val y = size.height / 2
                    val stroke = size.height
                    drawLine(
                        TextMain.copy(alpha = 0.2f),
                        Offset(0f, y),
                        Offset(size.width, y),
                        stroke, StrokeCap.Round
                    )
                    if (durationMs > 0) drawLine(
                        TextMain.copy(alpha = 0.35f),
                        Offset(0f, y),
                        Offset(size.width * (progress.bufferedMs.toFloat() / durationMs).coerceIn(value, 1f), y),
                        stroke, StrokeCap.Round
                    )
                    drawLine(
                        TextMain,
                        Offset(0f, y),
                        Offset(size.width * value, y),
                        stroke, StrokeCap.Round
                    )
                }
            }
        )
        Row(
            Modifier.fillMaxWidth().heightIn(min = 28.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween
        ) {
            Text(
                fmtTime(if (dragging) (dragValue * durationMs).toLong() else positionMs),
                style = MaterialTheme.typography.labelSmall, color = TextSub
            )
            progress.bufferSpeed?.let { speed ->
                val lower = onLowerQuality?.takeIf { stalledLong }
                Row(
                    Modifier.clip(RoundedCornerShape(50))
                        .then(if (lower != null) Modifier.background(TextMain.copy(alpha = 0.16f)).clickable(role = Role.Button, onClick = lower) else Modifier)
                        .padding(horizontal = NekoSpace.md, vertical = 5.dp),
                    horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)
                ) {
                    Text(bufferingText(speed), style = MaterialTheme.typography.labelSmall, color = TextSub, maxLines = 1)
                    if (lower != null) Text(tr("降低音质"), style = MaterialTheme.typography.labelSmall, color = TextMain, fontWeight = FontWeight.Bold, maxLines = 1)
                }
            }
            Text(fmtTime(durationMs), style = MaterialTheme.typography.labelSmall, color = TextSub)
        }
    }
}

/** 播放进度条上的小圆点，拖动时放大；过节时是一盏小灯笼。 */
@Composable
internal fun ProgressThumb(dragging: Boolean) {
    val festive = LocalFestive.current
    val size by animateFloatAsState(
        when {
            festive -> if (dragging) 21f else 17f
            else -> if (dragging) 18f else 12f
        },
        label = "thumb"
    )
    Canvas(Modifier.size(24.dp)) {
        if (festive) lanternThumb(center, size.dp.toPx()) else drawCircle(TextMain, size.dp.toPx() / 2)
    }
}

private fun fmtTime(ms: Long): String {
    if (ms <= 0) return "00:00"
    val total = ms / 1000
    return "%02d:%02d".format(total / 60, total % 60)
}

@Composable
private fun LyricView(state: UiState, progress: PlaybackProgress, controls: PlayerControls, modifier: Modifier = Modifier) {
    val song = state.current
    val info = state.lyricInfo
    val canEdit = song != null && BiliMusic.isBili(song)
    if (state.lyrics.isEmpty()) {
        Column(modifier, Arrangement.Center, Alignment.CenterHorizontally) {
            Text(if (info.loading) tr("正在找歌词…") else tr("暂无歌词"), color = LyricIdle)
            if (song != null && !info.loading) GenerateLyric(song, controls.lyric)
            if (canEdit && !info.loading) TextButton(controls.lyric.onEdit, colors = ButtonDefaults.textButtonColors(contentColor = TextMain)) {
                Text(tr("添加歌词"))
            }
        }
        return
    }
    var tuning by remember(song?.source, song?.id) { mutableStateOf(false) }
    val jobs by LyricGenerator.jobs.collectAsState()
    val generating = song?.let { LyricGenerator.jobOf(jobs, it) }
    Column(modifier) {
        LyricLines(
            state, progress, Modifier.weight(1f).fillMaxWidth(),
            clickLabel = if (tuning) tr("把这句对到现在") else tr("跳转到此句")
        ) { index, line ->
            if (tuning) controls.lyric.onAlign(index) else controls.onSeek((line.time * 1000.0).toLong().coerceAtLeast(0L))
        }
        // 选了别的来源、又没有的时候会去生成，这时原来的歌词还在，进度放在下面
        if (generating != null) GenerateProgress(generating, controls.lyric.onCancelGenerate)
        if (tuning) LyricTuningPanel(info, canEdit, controls.lyric, onDone = { tuning = false }, modifier = Modifier.padding(top = NekoSpace.sm))
        else LyricFooter(info, onTune = { tuning = true })
    }
}

@Composable
private fun LyricLines(
    state: UiState,
    progress: PlaybackProgress,
    modifier: Modifier,
    clickLabel: String,
    onLine: (Int, LyricLine) -> Unit
) {
    val lyrics = state.lyrics
    val activeIndex = progress.lyricIndex
    val activeColor = TextMain
    val listState = rememberLazyListState()
    val density = LocalDensity.current

    LaunchedEffect(activeIndex) {
        if (activeIndex < 0) return@LaunchedEffect
        val viewport = listState.layoutInfo.viewportEndOffset - listState.layoutInfo.viewportStartOffset
        val itemPx = with(density) { (20 * 1.6f + 16).dp.toPx() }.toInt()
        listState.animateScrollToItem(activeIndex, -(viewport / 2 - itemPx / 2))
    }

    LazyColumn(
        modifier = modifier,
        state = listState,
        horizontalAlignment = Alignment.CenterHorizontally,
        contentPadding = PaddingValues(vertical = 48.dp),
        verticalArrangement = Arrangement.spacedBy(NekoSpace.lg)
    ) {
        items(lyrics.size) { i ->
            val line = lyrics[i]
            Box(
                Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(NekoRadius.control))
                    .clickable(onClickLabel = clickLabel, role = Role.Button) { onLine(i, line) }
                    .padding(horizontal = NekoSpace.sm, vertical = NekoSpace.xs),
                contentAlignment = Alignment.Center
            ) {
                LyricRow(line, i == activeIndex, progress.positionMs / 1000.0, state.isPlaying, activeColor)
            }
        }
    }
}

@Composable
private fun LyricRow(
    line: LyricLine,
    isActive: Boolean,
    positionSec: Double,
    isPlaying: Boolean,
    activeColor: Color
) {
    Column(horizontalAlignment = Alignment.CenterHorizontally) {
        if (isActive && line.words != null) {
            KaraokeLine(line.words, positionSec, isPlaying, activeColor, LyricIdle)
        } else {
            Text(
                line.text,
                color = if (isActive) activeColor else LyricIdle,
                fontSize = if (isActive) 20.sp else 16.sp,
                fontWeight = if (isActive) FontWeight.Bold else FontWeight.Medium,
                textAlign = TextAlign.Center
            )
        }
        line.translation?.let {
            Text(
                it,
                color = if (isActive) activeColor.copy(alpha = 0.8f) else LyricIdle,
                fontSize = 13.sp, textAlign = TextAlign.Center,
                modifier = Modifier.padding(top = 2.dp)
            )
        }
    }
}

@OptIn(ExperimentalTextApi::class)
@Composable
private fun KaraokeLine(
    words: List<LyricWord>,
    positionSec: Double,
    isPlaying: Boolean,
    activeColor: Color,
    idleColor: Color
) {
    val measurer = rememberTextMeasurer()
    val style = MaterialTheme.typography.titleMedium.copy(fontWeight = FontWeight.Bold, fontSize = 20.sp, textAlign = TextAlign.Center)
    val fullText = remember(words) { words.joinToString("") { it.text } }

    var anchorSec by remember { mutableDoubleStateOf(positionSec) }
    var anchorNanos by remember { mutableLongStateOf(0L) }
    var frameSec by remember { mutableDoubleStateOf(positionSec) }

    LaunchedEffect(positionSec) {
        anchorSec = positionSec; anchorNanos = 0L; frameSec = positionSec
    }
    LaunchedEffect(isPlaying, words) {
        if (!isPlaying) { frameSec = positionSec; return@LaunchedEffect }
        while (true) {
            withFrameNanos { now ->
                if (anchorNanos == 0L) anchorNanos = now
                frameSec = anchorSec + (now - anchorNanos) / 1_000_000_000.0
            }
        }
    }
    val drivePos = if (isPlaying) frameSec else positionSec

    BoxWithConstraints(Modifier.fillMaxWidth()) {
        val maxW = constraints.maxWidth.coerceAtLeast(1)
        val layout = remember(fullText, style, maxW) {
            measurer.measure(text = fullText, style = style, constraints = Constraints(maxWidth = maxW))
        }
        val heightDp = with(LocalDensity.current) { layout.size.height.toDp() + 8.dp }
        Canvas(Modifier.fillMaxWidth().height(heightDp)) {
            val startX = (size.width - layout.size.width) / 2f
            val topY = (size.height - layout.size.height) / 2f
            var cursor = 0
            var filledChars = 0f
            for (w in words) {
                val len = w.text.length
                val p = ((drivePos - w.start) / w.dur.coerceAtLeast(0.001)).coerceIn(0.0, 1.0).toFloat()
                if (p >= 1f) { cursor += len; filledChars = cursor.toFloat() }
                else { filledChars = cursor + len * p; break }
            }
            drawText(layout, color = idleColor, topLeft = Offset(startX, topY))
            if (filledChars <= 0f) return@Canvas
            for (line in 0 until layout.lineCount) {
                val ls = layout.getLineStart(line)
                val le = layout.getLineEnd(line, visibleEnd = true)
                if (le <= ls) continue
                if (filledChars <= ls) break
                val top = topY + layout.getLineTop(line)
                val bottom = topY + layout.getLineBottom(line)
                val left = startX + layout.getLineLeft(line)
                val right = if (filledChars >= le) {
                    startX + layout.getLineRight(line)
                } else {
                    val whole = filledChars.toInt().coerceIn(ls, le - 1)
                    val box = layout.getBoundingBox(whole)
                    startX + box.left + (box.right - box.left) * (filledChars - whole).coerceIn(0f, 1f)
                }
                clipRect(left = left, top = top, right = right, bottom = bottom) {
                    drawText(layout, color = activeColor, topLeft = Offset(startX, topY))
                }
            }
        }
    }
}

@Composable
private fun <T> OptionDialog(
    title: String,
    options: List<Pair<T, String>>,
    current: T,
    onSelect: (T) -> Unit,
    onDismiss: () -> Unit
) {
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column {
                options.forEach { (value, label) ->
                    Row(
                        Modifier
                            .fillMaxWidth()
                            .clickable(role = Role.RadioButton) { onSelect(value) }
                            .padding(vertical = NekoSpace.sm),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        RadioButton(selected = value == current, onClick = null)
                        Spacer(Modifier.width(NekoSpace.md))
                        Text(label, style = MaterialTheme.typography.bodyLarge)
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = {
            TextButton(onClick = onDismiss, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) }
        }
    )
}

@Composable
private fun QualityDialog(song: Song?, current: String, onSelect: (String) -> Unit, onDismiss: () -> Unit) {
    var options by remember(song) { mutableStateOf<List<top.nekoh2o.player.data.repo.AudioQuality>>(emptyList()) }
    var loading by remember(song) { mutableStateOf(true) }
    var error by remember(song) { mutableStateOf<String?>(null) }
    var retry by remember { mutableIntStateOf(0) }
    LaunchedEffect(song, retry) {
        loading = true; error = null
        try { options = song?.let { top.nekoh2o.player.data.repo.SongQualityRepository().downloadable(it) }.orEmpty() }
        catch (e: kotlinx.coroutines.CancellationException) { throw e }
        catch (e: Exception) { error = e.message ?: tr("音质查询失败") }
        finally { loading = false }
    }
    val preferred = top.nekoh2o.player.data.repo.SongQualityRepository.preferredFor(song?.source.orEmpty(), current).let { id ->
        // 内置音源的歌可能是问官方要的，音质的叫法不一样
        if (options.any { it.id == id }) id
        else options.firstOrNull { qualityKey(it.id) == qualityKey(current) }?.id
    }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("下载音质")) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                when {
                    loading -> Row(verticalAlignment = Alignment.CenterVertically) {
                        CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                        Spacer(Modifier.width(NekoSpace.md))
                        Text(tr("正在查询音质和下载权限…"))
                    }
                    error != null -> {
                        Text(error!!, color = MaterialTheme.colorScheme.error)
                        TextButton(onClick = { retry++ }) { Text(tr("重试")) }
                    }
                    options.isEmpty() -> Text(tr("当前账号没有可下载的音质，请登录对应音乐平台或检查歌曲版权。"))
                    else -> LazyColumn {
                        if (song != null && CitSource.handles(song)) item {
                            Text(
                                tr("这首歌从 Cit 下载，开始下载时才知道有没有这种音质。"),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                        items(options, key = { it.id }) { option ->
                            Row(
                                Modifier
                                    .fillMaxWidth()
                                    .clickable { onSelect(option.id) }
                                    .padding(vertical = NekoSpace.md),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Text(
                                    option.label,
                                    style = MaterialTheme.typography.bodyLarge,
                                    fontWeight = if (option.id == preferred) FontWeight.Bold else FontWeight.Normal,
                                    modifier = Modifier.weight(1f)
                                )
                                if (option.size > 0) {
                                    Text(
                                        "%.1f MB".format(option.size / 1048576.0),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant
                                    )
                                }
                            }
                        }
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = { TextButton(onClick = onDismiss, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) } }
    )
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun QueueSheet(vm: PlayerViewModel, onDismiss: () -> Unit) {
    val state by vm.ui.collectAsState()
    val listState = rememberLazyListState()
    val reorderState = rememberReorderableLazyListState(listState) { from, to ->
        vm.moveInQueue(from.index, to.index)
    }

    val keyedQueue = remember(state.queue) {
        val seen = HashMap<String, Int>()
        state.queue.map { song ->
            val base = songKey(song)
            val count = seen[base] ?: 0
            seen[base] = count + 1
            (if (count == 0) base else "$base#$count") to song
        }
    }

    NekoBottomSheet(onDismissRequest = onDismiss) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = NekoSpace.xl, vertical = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(tr("播放队列"), style = MaterialTheme.typography.titleLarge, modifier = Modifier.weight(1f))
            Text(tr("{count} 首", "count" to state.queue.size), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        if (state.queue.isEmpty()) {
            Box(Modifier.fillMaxWidth().padding(NekoSpace.xxl), Alignment.Center) {
                Text(tr("播放队列是空的"), color = MaterialTheme.colorScheme.onSurfaceVariant)
            }
        } else {
            LazyColumn(
                state = listState,
                modifier = Modifier.fillMaxWidth().heightIn(max = 480.dp),
                contentPadding = PaddingValues(bottom = NekoSpace.lg)
            ) {
                itemsIndexed(keyedQueue, key = { _, pair -> pair.first }) { index, (itemKey, song) ->
                    val playing = index == state.currentIndex
                    ReorderableItem(reorderState, key = itemKey) { dragging ->
                        Surface(
                            color = if (dragging) MaterialTheme.colorScheme.surfaceContainerHighest else Color.Transparent,
                            modifier = Modifier.animateItem()
                        ) {
                            Row(
                                Modifier.fillMaxWidth().padding(start = NekoSpace.lg, end = NekoSpace.xs),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                Row(
                                    Modifier
                                        .weight(1f)
                                        .clickableRow(
                                            rowLabel = "${song.nm}，${songArtist(song)}" + if (playing) tr("，正在播放") else "",
                                            actionLabel = tr("播放")
                                        ) { vm.playAt(index); onDismiss() }
                                        .padding(vertical = NekoSpace.sm),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
                                ) {
                                    Box(contentAlignment = Alignment.Center) {
                                        Artwork(song.pc, size = 40.dp, thumbnail = 100)
                                        if (playing) Box(
                                            Modifier.size(40.dp).background(Color.Black.copy(alpha = 0.5f), RoundedCornerShape(NekoRadius.cover)),
                                            contentAlignment = Alignment.Center
                                        ) {
                                            Icon(Icons.Filled.GraphicEq, null, tint = MaterialTheme.colorScheme.primary, modifier = Modifier.size(20.dp))
                                        }
                                    }
                                    Column(Modifier.weight(1f)) {
                                        Text(
                                            song.nm, maxLines = 1, overflow = TextOverflow.Ellipsis,
                                            style = MaterialTheme.typography.bodyLarge,
                                            color = if (playing) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface
                                        )
                                        Text(
                                            songArtist(song), style = MaterialTheme.typography.bodySmall,
                                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                                            maxLines = 1, overflow = TextOverflow.Ellipsis
                                        )
                                    }
                                }
                                IconButton(onClick = { vm.removeFromQueue(index) }) {
                                    Icon(Icons.Filled.Close, contentDescription = tr("移除"), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                                }
                                Icon(
                                    Icons.Filled.DragHandle,
                                    contentDescription = tr("拖动排序"),
                                    tint = MaterialTheme.colorScheme.onSurfaceVariant,
                                    modifier = Modifier.draggableHandle().padding(NekoSpace.md)
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
