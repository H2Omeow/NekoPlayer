package top.nekoh2o.player.ui.screens

import android.Manifest
import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.text.format.DateUtils
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.filled.Stop
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material3.Button
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.content.ContextCompat
import kotlinx.coroutines.launch
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.recognize.ListenStage
import top.nekoh2o.player.recognize.ListenState
import top.nekoh2o.player.recognize.Recognition
import top.nekoh2o.player.recognize.RecognizedSong
import top.nekoh2o.player.recognize.SoundSource
import top.nekoh2o.player.ui.a11y.clickableRow
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.ChipRow
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.SectionHeader
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 听歌识曲。 */
@Composable
internal fun RecognizeScreen(
    /** 找到能放的就放，返回 false 是没找到。 */
    onPlay: suspend (RecognizedSong) -> Boolean,
    onSearch: (RecognizedSong) -> Unit,
    onMessage: (String) -> Unit,
    onBack: () -> Unit,
    /** 打开就开始听；开始了叫 [onListening]。 */
    listenNow: Boolean = false,
    onListening: () -> Unit = {}
) {
    val context = LocalContext.current
    val listener = remember { Recognition.listener(context) }
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    var finding by remember { mutableStateOf<RecognizedSong?>(null) }
    var refused by remember { mutableStateOf(false) }
    BackHandler(onBack = onBack)
    DisposableEffect(listener) {
        // 听手机放的声音时，本来就要切到别处去放，离开页面也接着听
        onDispose { if (listener.state.source == SoundSource.MICROPHONE) listener.stop() }
    }
    val consent = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val answer = result.data
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && result.resultCode == Activity.RESULT_OK && answer != null) {
            Recognition.hearPhone(context, answer)
        }
    }
    fun listen() {
        if (listener.state.source == SoundSource.MICROPHONE) Recognition.hearMicrophone(context)
        else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) try {
            consent.launch(Recognition.consent(context))
        } catch (_: ActivityNotFoundException) {
            listener.fail(tr("录不到手机放的声音，可以改用麦克风"))
        }
    }
    val permission = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        refused = !granted
        if (granted) listen() else listener.fail(tr("要允许使用麦克风，才能听歌识曲"))
    }
    fun start() {
        refused = false
        // 录手机放的声音，系统也要麦克风权限
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.RECORD_AUDIO) == PackageManager.PERMISSION_GRANTED) listen()
        else permission.launch(Manifest.permission.RECORD_AUDIO)
    }
    LaunchedEffect(listenNow) {
        if (!listenNow) return@LaunchedEffect
        onListening()
        if (!listener.state.busy) start()
    }
    RecognizeContent(
        state = listener.state,
        level = { listener.level },
        progress = { listener.progress },
        finding = finding,
        canHearPhone = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q,
        needsSettings = refused,
        onSource = listener::choose,
        onStart = ::start,
        onStop = listener::stop,
        onSettings = {
            context.startActivity(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", context.packageName, null))
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            )
        },
        onPlay = { song ->
            if (finding == null) scope.launch {
                finding = song
                val found = try { onPlay(song) } finally { finding = null }
                if (!found) {
                    onMessage(tr("没有找到能直接放的，这是搜到的"))
                    onSearch(song)
                }
            }
        },
        onSearch = onSearch,
        onCopy = {
            clipboard.setText(AnnotatedString("${it.title} - ${it.artist}"))
            onMessage(tr("已复制"))
        },
        onRemove = listener::remove,
        onClear = { listener.restore(emptyList()) },
        onBack = onBack
    )
}

@Composable
internal fun RecognizeContent(
    state: ListenState,
    level: () -> Float,
    progress: () -> Float,
    /** 正在找哪一首来放。 */
    finding: RecognizedSong?,
    canHearPhone: Boolean,
    needsSettings: Boolean,
    onSource: (SoundSource) -> Unit,
    onStart: () -> Unit,
    onStop: () -> Unit,
    onSettings: () -> Unit,
    onPlay: (RecognizedSong) -> Unit,
    onSearch: (RecognizedSong) -> Unit,
    onCopy: (RecognizedSong) -> Unit,
    onRemove: (RecognizedSong) -> Unit,
    onClear: () -> Unit,
    onBack: () -> Unit
) {
    var clearing by remember { mutableStateOf(false) }
    Column(Modifier.fillMaxSize()) {
        DetailTopBar(tr("听歌识曲"), onBack)
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xxl)) {
            if (canHearPhone) item {
                ChipRow(
                    SoundSource.entries, state.source,
                    { if (it == SoundSource.MICROPHONE) tr("麦克风") else tr("手机放的声音") }, onSource
                )
            }
            item { ListenButton(state.busy, level, progress, onStart, onStop) }
            item { ListenStatus(state, needsSettings, onSettings) }
            val song = state.song
            if (state.stage == ListenStage.FOUND && song != null) item {
                FoundSong(song, finding != null, { onPlay(song) }, { onSearch(song) }, { onCopy(song) })
            }
            if (state.history.isNotEmpty()) {
                item {
                    SectionHeader(
                        tr("认出过的歌"), Modifier.padding(start = NekoSpace.lg, end = NekoSpace.sm, top = NekoSpace.xl),
                        actionLabel = tr("清空"), onAction = { clearing = true }
                    )
                }
                items(state.history, key = { "${it.at}-${it.title}" }) { old ->
                    HeardRow(old, old === finding, { onPlay(old) }, { onSearch(old) }, { onCopy(old) }, { onRemove(old) })
                }
            }
            item {
                Text(
                    tr("由 Shazam 识别。只把声纹发过去查歌名，录音不保存，也不上传；声纹还原不出原来的声音。"),
                    Modifier.fillMaxWidth().padding(horizontal = NekoSpace.xl, vertical = NekoSpace.xl),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center
                )
            }
        }
    }
    if (clearing) NekoAlertDialog(
        onDismissRequest = { clearing = false },
        title = { Text(tr("清空认出过的歌？")) },
        confirmButton = { TextButton(onClick = { clearing = false; onClear() }) { Text(tr("清空")) } },
        dismissButton = { TextButton(onClick = { clearing = false }) { Text(tr("取消")) } }
    )
}

/** 中间的大圆按钮：听的时候外面的圈跟着声音大小动，细圈是录了多少。 */
@Composable
private fun ListenButton(busy: Boolean, level: () -> Float, progress: () -> Float, onStart: () -> Unit, onStop: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Box(Modifier.fillMaxWidth().padding(top = NekoSpace.sm), Alignment.Center) {
        if (busy) {
            val wave by rememberInfiniteTransition(label = "识曲").animateFloat(
                0f, 1f, infiniteRepeatable(tween(2400, easing = LinearEasing)), label = "圈"
            )
            Canvas(Modifier.size(228.dp)) {
                val inner = BUTTON.toPx() / 2
                val room = size.minDimension / 2 - inner
                drawCircle(colors.primary.copy(alpha = 0.16f), inner + 6.dp.toPx() + level() * (room - 6.dp.toPx()) * 0.7f)
                for (ring in 0..1) {
                    val at = (wave + ring / 2f) % 1f
                    drawCircle(
                        colors.primary.copy(alpha = 0.35f * (1 - at)), inner + 4.dp.toPx() + at * (room - 6.dp.toPx()), style = Stroke(1.5.dp.toPx())
                    )
                }
                val radius = inner + 5.dp.toPx()
                if (progress() > 0) drawArc(
                    colors.primary, -90f, 360 * progress(), false, Offset(center.x - radius, center.y - radius), Size(radius * 2, radius * 2),
                    style = Stroke(3.dp.toPx(), cap = StrokeCap.Round)
                )
            }
        } else Box(Modifier.size(228.dp))
        Surface(onClick = if (busy) onStop else onStart, shape = CircleShape, color = colors.primary, modifier = Modifier.size(BUTTON)) {
            Box(contentAlignment = Alignment.Center) {
                Icon(
                    if (busy) Icons.Filled.Stop else Icons.Filled.GraphicEq, if (busy) tr("停止") else tr("开始听"),
                    Modifier.size(52.dp), tint = colors.onPrimary
                )
            }
        }
    }
}

private val BUTTON = 124.dp

@Composable
private fun ListenStatus(state: ListenState, needsSettings: Boolean, onSettings: () -> Unit) {
    val phone = state.source == SoundSource.PHONE
    val (title, hint) = when (state.stage) {
        ListenStage.IDLE -> tr("点一下，听听这是什么歌") to
            if (phone) tr("接下来系统会问要不要录屏，这里只用到声音，不看画面") else tr("离声音近一点更容易认出来")
        ListenStage.OPENING, ListenStage.WAITING -> tr("在等声音…") to
            if (phone) tr("可以切到别的软件去放，认出来会发通知") else tr("离声音近一点更容易认出来")
        ListenStage.LISTENING -> tr("正在听…") to tr("一般几秒就好，最多 12 秒")
        ListenStage.FOUND -> tr("认出来了") to ""
        ListenStage.MISSED -> tr("没认出来") to tr("换一段旋律清楚的地方再试；翻唱和现场版不一定认得出")
        ListenStage.FAILED -> state.message to if (needsSettings) "" else tr("点一下再试")
    }
    Column(
        Modifier.fillMaxWidth().padding(horizontal = NekoSpace.xl).semantics { liveRegion = LiveRegionMode.Polite },
        Arrangement.spacedBy(NekoSpace.xs), Alignment.CenterHorizontally
    ) {
        Text(title, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
        if (hint.isNotEmpty()) Text(
            hint, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurfaceVariant, textAlign = TextAlign.Center
        )
        if (state.stage == ListenStage.FAILED && needsSettings) TextButton(onClick = onSettings) { Text(tr("去设置")) }
    }
}

@Composable
private fun FoundSong(song: RecognizedSong, finding: Boolean, onPlay: () -> Unit, onSearch: () -> Unit, onCopy: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(
        color = colors.surfaceContainerLow, shape = RoundedCornerShape(NekoRadius.card),
        modifier = Modifier.fillMaxWidth().padding(start = NekoSpace.lg, end = NekoSpace.lg, top = NekoSpace.lg)
    ) {
        Row(Modifier.padding(NekoSpace.lg), Arrangement.spacedBy(NekoSpace.lg), Alignment.CenterVertically) {
            Artwork(song.artwork, size = 104.dp, shape = RoundedCornerShape(NekoRadius.card), thumbnail = null)
            Column(Modifier.weight(1f)) {
                Row {
                    Text(
                        song.title, Modifier.weight(1f).padding(top = 6.dp), style = MaterialTheme.typography.titleMedium,
                        maxLines = 2, overflow = TextOverflow.Ellipsis
                    )
                    IconButton(onClick = onCopy, Modifier.size(36.dp)) { Icon(Icons.Outlined.ContentCopy, tr("复制歌名"), Modifier.size(20.dp)) }
                }
                Text(
                    song.artist, style = MaterialTheme.typography.bodyMedium, color = colors.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis
                )
                Row(Modifier.padding(top = NekoSpace.sm), Arrangement.spacedBy(NekoSpace.sm)) {
                    val tight = PaddingValues(horizontal = NekoSpace.md)
                    Button(onClick = onPlay, enabled = !finding, contentPadding = tight) {
                        if (finding) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                        else Icon(Icons.Filled.PlayArrow, null, Modifier.size(18.dp))
                        Text(tr("播放"), Modifier.padding(start = NekoSpace.xs))
                    }
                    OutlinedButton(onClick = onSearch, contentPadding = tight) {
                        Icon(Icons.Filled.Search, null, Modifier.size(18.dp))
                        Text(tr("搜索"), Modifier.padding(start = NekoSpace.xs))
                    }
                }
            }
        }
    }
}

@Composable
private fun HeardRow(
    song: RecognizedSong, finding: Boolean, onPlay: () -> Unit, onSearch: () -> Unit, onCopy: () -> Unit, onRemove: () -> Unit
) {
    val context = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(start = NekoSpace.lg, end = NekoSpace.xs), verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier.weight(1f).clickableRow("${song.title}，${song.artist}", tr("播放"), onPlay).padding(vertical = NekoSpace.sm),
            Arrangement.spacedBy(NekoSpace.md), Alignment.CenterVertically
        ) {
            Artwork(song.artwork, thumbnail = null)
            Column(Modifier.weight(1f)) {
                Text(song.title, style = MaterialTheme.typography.bodyLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
                val flags = if (DateUtils.isToday(song.at)) DateUtils.FORMAT_SHOW_TIME else DateUtils.FORMAT_SHOW_DATE
                Text(
                    listOf(song.artist, DateUtils.formatDateTime(context, song.at, flags)).filter { it.isNotEmpty() }.joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1, overflow = TextOverflow.Ellipsis
                )
            }
        }
        if (finding) CircularProgressIndicator(Modifier.padding(NekoSpace.md).size(20.dp), strokeWidth = 2.dp)
        else Box {
            IconButton(onClick = { menu = true }) { Icon(Icons.Filled.MoreVert, tr("更多")) }
            DropdownMenu(menu, { menu = false }) {
                for ((label, act) in listOf(tr("搜索") to onSearch, tr("复制歌名") to onCopy, tr("从列表里删掉") to onRemove)) {
                    DropdownMenuItem({ Text(label) }, onClick = { menu = false; act() })
                }
            }
        }
    }
}
