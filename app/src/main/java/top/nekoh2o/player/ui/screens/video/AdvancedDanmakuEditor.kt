@file:OptIn(ExperimentalLayoutApi::class)

package top.nekoh2o.player.ui.screens.video

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.drag
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import top.nekoh2o.player.data.bilibili.AdvancedDanmaku
import top.nekoh2o.player.data.bilibili.AdvancedPermission
import top.nekoh2o.player.data.bilibili.DanmakuColors
import top.nekoh2o.player.data.bilibili.DanmakuStage
import top.nekoh2o.player.data.bilibili.StagePoint
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.theme.NekoSolid
import top.nekoh2o.player.ui.theme.NekoSpace
import kotlin.math.hypot

/** 正在编的高级弹幕。编辑页改它，画面上的预览读它。 */
@Stable
internal class AdvancedEditorState(text: String = "") {
    var body by mutableStateOf(AdvancedDanmaku(text.ifBlank { tr("在这里写弹幕") }, from = StagePoint(0.2f, 0.3f), to = StagePoint(0.6f, 0.3f), lifeMs = 4000, moveMs = 2000))
        private set
    var size by mutableIntStateOf(36)
    var color by mutableIntStateOf(0xFFFFFF)

    /** 直接改原文时写到一半的内容；读不懂时画面上仍是上一次能读懂的样子。 */
    var raw by mutableStateOf<String?>(null)
        private set
    var rawBroken by mutableStateOf(false)
        private set

    /** 正在画面上画路径。 */
    var drawing by mutableStateOf(false)
    /** 每点一次预览加一，从头放一遍。 */
    var playCount by mutableIntStateOf(0)
        private set

    /** 不预览时把字停在哪一刻：刚出现时，或者移动完。 */
    var showEnd by mutableStateOf(false)

    fun edit(change: (AdvancedDanmaku) -> AdvancedDanmaku) {
        body = change(body)
        if (raw != null) raw = body.encode()
        rawBroken = false
    }

    fun openRaw() { raw = body.encode(); rawBroken = false }
    fun closeRaw() { raw = null; rawBroken = false }

    fun typeRaw(text: String) {
        raw = text
        val parsed = AdvancedDanmaku.parse(text)
        rawBroken = parsed == null
        if (parsed != null) body = parsed
    }

    fun preview() { drawing = false; playCount++ }

    /** 发出去的正文。直接写的原文原样发，不替人改格式。 */
    val content: String get() = raw?.takeIf { !rawBroken } ?: body.encode()
    val sendable: Boolean get() = !rawBroken && body.text.isNotBlank()
}

/** 画在视频画面上的预览：拖「起」「终」两个点改位置，或者直接画出路径。只在本机画，不会发出去。 */
@Composable
internal fun AdvancedPreview(state: AdvancedEditorState, modifier: Modifier = Modifier) {
    val measurer = rememberTextMeasurer()
    var age by remember { mutableLongStateOf(-1L) }
    LaunchedEffect(state.playCount) {
        if (state.playCount == 0) return@LaunchedEffect
        val started = withFrameMillis { it }
        do {
            val now = withFrameMillis { it } - started
            age = now
        } while (now <= state.body.lifeMs)
        age = -1
    }
    val primary = MaterialTheme.colorScheme.primary
    Canvas(
        modifier.pointerInput(state) {
            awaitEachGesture {
                val down = awaitFirstDown().also { it.consume() }
                val stage = DanmakuStage(size.width.toFloat(), size.height.toFloat())
                fun point(at: Offset) = StagePoint(stage.ratioX(at.x).coerceIn(-0.2f, 1.2f), stage.ratioY(at.y).coerceIn(-0.2f, 1.2f))
                fun distance(to: StagePoint) = hypot(stage.x(to.x) - down.position.x, stage.y(to.y) - down.position.y)
                val body = state.body
                if (state.drawing) {
                    var points = listOf(point(down.position))
                    drag(down.id) { change ->
                        change.consume()
                        val next = point(change.position)
                        // 隔开一点再记，不然一笔下来几百个点，超过长度发不出去
                        if (hypot(next.x - points.last().x, next.y - points.last().y) > 0.03f && points.size < 40) points = points + next
                        if (points.size >= 2) state.edit { it.copy(path = points, from = points.first(), to = points.last()) }
                    }
                    state.drawing = false
                    return@awaitEachGesture
                }
                val moveEnd = distance(body.to) < distance(body.from)
                state.showEnd = moveEnd
                // 按住的地方和点差一截，整体跟着手指走，不会一碰就跳过去
                val grabbed = if (moveEnd) body.to else body.from
                val start = point(down.position)
                drag(down.id) { change ->
                    change.consume()
                    val now = point(change.position)
                    val next = StagePoint(grabbed.x + now.x - start.x, grabbed.y + now.y - start.y)
                    state.edit { if (moveEnd) it.copy(to = next, path = emptyList()) else it.copy(from = next, path = emptyList()) }
                }
            }
        }
    ) {
        val stage = DanmakuStage(size.width, size.height)
        val body = state.body
        val item = PreparedAdvanced(0, body, Color(0xFF000000.toInt() or state.color), state.size)
        if (age >= 0) {
            drawAdvancedAt(measurer, item, stage, age)
            return@Canvas
        }
        // 静止时让半透明的也看得见，不然透明度从 0 开始的弹幕什么都没有
        val still = body.copy(alphaFrom = maxOf(body.alphaFrom, 0.35f), alphaTo = maxOf(body.alphaTo, 0.35f))
        drawAdvancedAt(measurer, PreparedAdvanced(0, still, item.color, item.fontSize), stage, if (state.showEnd) body.delayMs + body.moveMs else 0)
        fun at(point: StagePoint) = Offset(stage.x(point.x), stage.y(point.y))
        val points = body.path.ifEmpty { listOf(body.from, body.to) }
        val line = Path().apply { points.forEachIndexed { i, p -> at(p).let { if (i == 0) moveTo(it.x, it.y) else lineTo(it.x, it.y) } } }
        drawPath(line, Color.Black.copy(alpha = 0.5f), style = Stroke(4.dp.toPx()))
        drawPath(line, primary, style = Stroke(2.dp.toPx()))
        for ((point, label) in listOf(points.last() to tr("终"), points.first() to tr("起"))) {
            val center = at(point)
            drawCircle(Color.Black.copy(alpha = 0.5f), 12.dp.toPx(), center)
            drawCircle(primary, 10.dp.toPx(), center)
            val mark = measurer.measure(label, TextStyle(fontSize = 10.sp, color = Color.White))
            drawText(mark, topLeft = center - Offset(mark.size.width / 2f, mark.size.height / 2f))
        }
    }
}

/** 高级弹幕的编辑页，放在画面下面（两栏时在右边），画面上同时有 [AdvancedPreview]。 */
@Composable
internal fun AdvancedDanmakuEditor(
    state: AdvancedEditorState,
    /** null 是还没查到。 */
    permission: AdvancedPermission?,
    permissionError: String?,
    onRetryPermission: () -> Unit,
    onRequest: () -> Unit,
    requesting: Boolean,
    sending: Boolean,
    onSend: () -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier
) {
    val colors = MaterialTheme.colorScheme
    var customColor by remember { mutableStateOf(false) }
    BackHandler(onBack = onClose)
    Surface(modifier, color = NekoSolid.sheet) {
        Column(Modifier.fillMaxSize().imePadding()) {
            Row(Modifier.fillMaxWidth().padding(start = NekoSpace.xs, end = NekoSpace.sm), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = onClose) { Icon(Icons.Filled.Close, tr("关闭")) }
                Text(tr("高级弹幕"), style = MaterialTheme.typography.titleMedium, modifier = Modifier.weight(1f))
                TextButton(onClick = state::preview, enabled = state.sendable) {
                    Icon(Icons.Filled.PlayArrow, null, Modifier.size(18.dp))
                    Text(tr("预览"))
                }
                Button(onClick = onSend, enabled = state.sendable && !sending && permission?.granted == true, contentPadding = PaddingValues(horizontal = 16.dp)) {
                    Text(if (sending) tr("发送中…") else tr("发送"))
                }
            }
            HorizontalDivider(color = colors.outlineVariant.copy(alpha = 0.5f))
            Column(
                Modifier.fillMaxSize().verticalScroll(rememberScrollState()).navigationBarsPadding().padding(NekoSpace.lg),
                verticalArrangement = Arrangement.spacedBy(NekoSpace.md)
            ) {
                PermissionCard(permission, permissionError, onRetryPermission, onRequest, requesting)
                val raw = state.raw
                Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    VideoChip(tr("填参数"), raw == null) { state.closeRaw() }
                    VideoChip(tr("改原文"), raw != null) { if (raw == null) state.openRaw() }
                }
                if (raw != null) {
                    OutlinedTextField(
                        raw, state::typeRaw, Modifier.fillMaxWidth(), minLines = 5,
                        textStyle = MaterialTheme.typography.bodySmall.copy(fontFamily = FontFamily.Monospace),
                        isError = state.rawBroken,
                        supportingText = {
                            Text(
                                if (state.rawBroken) tr("格式不对，看不懂这段内容")
                                else tr("依次是：起点横、起点纵、透明度、停留秒数、文字、平面旋转、立体旋转、终点横、终点纵、移动毫秒、等待毫秒、描边、字体、匀速、路径")
                            )
                        }
                    )
                } else ParameterFields(state)
                Label(tr("字号"))
                FlowChips {
                    for (size in listOf(12, 16, 18, 25, 36, 45, 64)) VideoChip("$size", state.size == size) { state.size = size }
                }
                Label(tr("颜色"))
                FlowChips {
                    for (color in DanmakuColors) ColorDot(SolidColor(Color(0xFF000000 or color.toLong())), state.color == color, tr("颜色 {name}", "name" to hexColor(color))) { state.color = color }
                    ColorDot(SolidColor(colors.surfaceContainerHighest), false, tr("自定义颜色"), plus = true) { customColor = true }
                }
            }
        }
    }
    if (customColor) ColorDialog(state.color, { customColor = false; state.color = it }) { customColor = false }
}

@Composable
private fun PermissionCard(permission: AdvancedPermission?, error: String?, onRetry: () -> Unit, onRequest: () -> Unit, requesting: Boolean) {
    var asking by remember { mutableStateOf(false) }
    if (permission?.granted == true) return
    val colors = MaterialTheme.colorScheme
    Surface(color = colors.surfaceContainerHigh, shape = MaterialTheme.shapes.medium) {
        Row(Modifier.fillMaxWidth().padding(NekoSpace.md), verticalAlignment = Alignment.CenterVertically) {
            Text(
                when {
                    error != null -> error
                    permission == null -> tr("正在查你能不能在这个视频发高级弹幕…")
                    permission.requested -> tr("已经申请过了，等 UP 主同意后就能发。现在可以先编好、看预览。")
                    permission.open -> tr("要 UP 主同意才能在这个视频发高级弹幕。现在可以先编好、看预览。")
                    else -> tr("UP 主没有开放高级弹幕申请，这里只能编辑和看预览。")
                },
                style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f)
            )
            if (error != null) TextButton(onClick = onRetry) { Text(tr("重试")) }
            else if (permission != null && !permission.requested && permission.open) {
                TextButton(onClick = { asking = true }, enabled = !requesting) { Text(tr("申请权限")) }
            }
        }
    }
    if (asking && permission != null) NekoAlertDialog(
        onDismissRequest = { asking = false },
        title = { Text(tr("申请发送高级弹幕权限")) },
        text = {
            Text(
                if (permission.coins > 0) tr("申请要花你 B 站账号里的 {count} 个硬币，只对这个视频有效，要等 UP 主同意才能发。UP 主不同意时退不退硬币由 B 站决定。", "count" to permission.coins)
                else tr("这个视频申请不用花硬币，要等 UP 主同意才能发。")
            )
        },
        confirmButton = {
            TextButton(onClick = { asking = false; onRequest() }) {
                Text(if (permission.coins > 0) tr("花 {count} 个硬币申请", "count" to permission.coins) else tr("申请"))
            }
        },
        dismissButton = { TextButton(onClick = { asking = false }) { Text(tr("取消")) } }
    )
}

@Composable
private fun Label(text: String) = Text(text, style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.onSurfaceVariant)

@Composable
private fun FlowChips(content: @Composable FlowRowScope.() -> Unit) =
    FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm), content = content)

@Composable
private fun ParameterFields(state: AdvancedEditorState) {
    val body = state.body
    val percent = { value: Float -> "${Math.round(value * 100)}%" }
    val seconds = { ms: Float -> tr("{seconds} 秒", "seconds" to AdvancedDanmaku.number(ms / 1000f, 1)) }
    val degrees = { value: Float -> "${Math.round(value)}°" }
    OutlinedTextField(
        body.text, { text -> state.edit { it.copy(text = text.take(300)) } }, Modifier.fillMaxWidth(),
        label = { Text(tr("文字")) }, maxLines = 5
    )
    Text(
        if (state.drawing) tr("在画面上按住划一笔，弹幕就沿着这条线走") else tr("在画面上拖「起」和「终」两个点，决定从哪走到哪"),
        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant
    )
    FlowChips {
        VideoChip(tr("画一条路径"), state.drawing) { state.drawing = !state.drawing }
        if (body.path.isNotEmpty()) VideoChip(tr("去掉路径"), false) { state.edit { it.copy(path = emptyList()) } }
        VideoChip(tr("停在原地"), body.path.isEmpty() && body.from == body.to) { state.edit { it.copy(to = it.from, path = emptyList()) } }
    }
    ParameterSlider(tr("起点横向"), body.from.x, 0f..1f, percent) { v -> state.showEnd = false; state.edit { it.copy(from = it.from.copy(x = v), path = emptyList()) } }
    ParameterSlider(tr("起点纵向"), body.from.y, 0f..1f, percent) { v -> state.showEnd = false; state.edit { it.copy(from = it.from.copy(y = v), path = emptyList()) } }
    ParameterSlider(tr("终点横向"), body.to.x, 0f..1f, percent) { v -> state.showEnd = true; state.edit { it.copy(to = it.to.copy(x = v), path = emptyList()) } }
    ParameterSlider(tr("终点纵向"), body.to.y, 0f..1f, percent) { v -> state.showEnd = true; state.edit { it.copy(to = it.to.copy(y = v), path = emptyList()) } }
    ParameterSlider(tr("显示多久"), body.lifeMs.toFloat(), 100f..10_000f, seconds) { v -> state.edit { it.copy(lifeMs = tenth(v)) } }
    ParameterSlider(tr("移动多久"), body.moveMs.toFloat(), 0f..10_000f, seconds) { v -> state.edit { it.copy(moveMs = tenth(v)) } }
    ParameterSlider(tr("先等多久再动"), body.delayMs.toFloat(), 0f..10_000f, seconds) { v -> state.edit { it.copy(delayMs = tenth(v)) } }
    ParameterSlider(tr("出现时的不透明度"), body.alphaFrom, 0f..1f, percent) { v -> state.edit { it.copy(alphaFrom = v) } }
    ParameterSlider(tr("消失时的不透明度"), body.alphaTo, 0f..1f, percent) { v -> state.edit { it.copy(alphaTo = v) } }
    ParameterSlider(tr("平面旋转"), body.rotateZ, 0f..360f, degrees) { v -> state.edit { it.copy(rotateZ = v) } }
    ParameterSlider(tr("立体旋转"), body.rotateY, 0f..360f, degrees) { v -> state.edit { it.copy(rotateY = v) } }
    Label(tr("字体"))
    FlowChips {
        for ((font, label) in listOf("" to tr("默认"), "SimHei" to tr("黑体"), "SimSun" to tr("宋体"), "Consolas" to tr("等宽"))) {
            VideoChip(label, body.font == font) { state.edit { it.copy(font = font) } }
        }
        VideoChip(tr("描边"), body.outline) { state.edit { it.copy(outline = !it.outline) } }
    }
}

/** 时间按 0.1 秒一格。 */
private fun tenth(ms: Float): Long = Math.round(ms / 100f) * 100L

@Composable
private fun ParameterSlider(label: String, value: Float, range: ClosedFloatingPointRange<Float>, show: (Float) -> String, onChange: (Float) -> Unit) {
    Column {
        Row {
            Text(label, style = MaterialTheme.typography.bodySmall, modifier = Modifier.weight(1f))
            Text(show(value), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.primary)
        }
        Slider(value.coerceIn(range), onChange, valueRange = range, modifier = Modifier.height(32.dp))
    }
}
