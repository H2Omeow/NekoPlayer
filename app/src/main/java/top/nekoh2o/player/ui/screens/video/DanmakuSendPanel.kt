package top.nekoh2o.player.ui.screens.video

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.Add
import androidx.compose.material.icons.outlined.FormatColorText
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.bilibili.DanmakuColors
import top.nekoh2o.player.data.bilibili.DanmakuStyle
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.theme.NekoSolid
import top.nekoh2o.player.ui.theme.NekoSpace

/** 发弹幕：输入栏加样式选项，小窗和横屏全屏都用它。点别处、按返回会关掉，写到一半的内容会留着。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun DanmakuSendPanel(
    text: String,
    onTextChange: (String) -> Unit,
    style: DanmakuStyle,
    onStyle: (DanmakuStyle) -> Unit,
    vip: Boolean,
    sending: Boolean,
    onSend: () -> Unit,
    onAdvanced: () -> Unit,
    onDismiss: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val focus = remember { FocusRequester() }
    val keyboard = LocalSoftwareKeyboardController.current
    var options by remember { mutableStateOf(false) }
    LaunchedEffect(Unit) { focus.requestFocus() }
    BackHandler { if (options) options = false else onDismiss() }
    // 收起键盘就是不写了；为了选样式收起的不算
    val imeVisible = WindowInsets.isImeVisible
    var imeShown by remember { mutableStateOf(false) }
    LaunchedEffect(imeVisible) {
        if (imeVisible) { imeShown = true; options = false } else if (imeShown && !options) onDismiss()
    }

    Box(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { onDismiss() } })
        Surface(color = NekoSolid.sheet, modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().imePadding()) {
            Column(Modifier.pointerInput(Unit) { detectTapGestures { } }) {
                Row(Modifier.padding(horizontal = NekoSpace.sm, vertical = NekoSpace.sm), verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = {
                        options = !options
                        if (options) keyboard?.hide() else { focus.requestFocus(); keyboard?.show() }
                    }) {
                        Icon(Icons.Outlined.FormatColorText, tr("弹幕样式"), tint = if (options) colors.primary else colors.onSurfaceVariant)
                    }
                    Box(
                        Modifier.weight(1f).heightIn(min = 40.dp).clip(RoundedCornerShape(20.dp))
                            .background(colors.surfaceContainerHighest).padding(horizontal = 14.dp, vertical = 10.dp),
                        contentAlignment = Alignment.CenterStart
                    ) {
                        if (text.isEmpty()) Text(
                            tr("发个友善的弹幕见证当下"), style = MaterialTheme.typography.bodySmall,
                            color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis
                        )
                        BasicTextField(
                            value = text, onValueChange = onTextChange,
                            textStyle = MaterialTheme.typography.bodySmall.copy(color = colors.onSurface),
                            singleLine = true, cursorBrush = SolidColor(colors.primary),
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                            keyboardActions = KeyboardActions(onSend = { onSend() }),
                            modifier = Modifier.fillMaxWidth().focusRequester(focus)
                        )
                    }
                    TextButton(onClick = onSend, enabled = text.isNotBlank() && !sending) { Text(if (sending) tr("发送中…") else tr("发送")) }
                }
                if (options) DanmakuStyleOptions(style, onStyle, vip, onAdvanced)
            }
        }
    }
}

@Composable
private fun DanmakuStyleOptions(style: DanmakuStyle, onStyle: (DanmakuStyle) -> Unit, vip: Boolean, onAdvanced: () -> Unit) {
    var custom by remember { mutableStateOf(false) }
    var explainVip by remember { mutableStateOf(false) }
    Column(
        // 横屏时放不下，可以上下滑
        Modifier.fillMaxWidth().heightIn(max = 260.dp).verticalScroll(rememberScrollState())
            .navigationBarsPadding().padding(horizontal = NekoSpace.lg).padding(bottom = NekoSpace.md),
        verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)
    ) {
        OptionRow(tr("位置")) {
            for ((mode, label) in listOf(1 to tr("滚动"), 5 to tr("顶部"), 4 to tr("底部"))) {
                VideoChip(label, style.mode == mode) { onStyle(style.copy(mode = mode)) }
            }
        }
        OptionRow(tr("字号")) {
            for ((size, label) in listOf(18 to tr("小"), 25 to tr("标准"), 36 to tr("大"))) {
                VideoChip(label, style.size == size) { onStyle(style.copy(size = size)) }
            }
        }
        OptionRow(tr("颜色")) {
            for (color in DanmakuColors) {
                ColorDot(SolidColor(Color(0xFF000000 or color.toLong())), !style.gradient && style.color == color, tr("颜色 {name}", "name" to hexColor(color))) {
                    onStyle(style.copy(color = color, gradient = false))
                }
            }
            val isCustom = !style.gradient && style.color !in DanmakuColors
            ColorDot(
                if (isCustom) SolidColor(Color(0xFF000000 or style.color.toLong())) else SolidColor(MaterialTheme.colorScheme.surfaceContainerHighest),
                isCustom, tr("自定义颜色"), plus = !isCustom
            ) { custom = true }
        }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Box(
                Modifier.clip(RoundedCornerShape(50)).background(Brush.linearGradient(VipGradient))
                    .then(if (style.gradient) Modifier.border(2.dp, MaterialTheme.colorScheme.onSurface, RoundedCornerShape(50)) else Modifier)
                    .clickable(role = Role.Checkbox) { if (vip) onStyle(style.copy(gradient = !style.gradient)) else explainVip = true }
                    .semantics { selected = style.gradient }
                    .padding(horizontal = 14.dp, vertical = 9.dp)
            ) { Text(tr("大会员渐变色"), style = MaterialTheme.typography.labelLarge, color = Color(0xFF3A2030)) }
            Spacer(Modifier.weight(1f))
            TextButton(onClick = onAdvanced) { Text(tr("高级弹幕…")) }
        }
    }
    if (custom) ColorDialog(style.color, { custom = false; onStyle(style.copy(color = it, gradient = false)) }) { custom = false }
    if (explainVip) NekoAlertDialog(
        onDismissRequest = { explainVip = false },
        title = { Text(tr("大会员渐变色")) },
        text = { Text(tr("这是 B 站大会员专属的弹幕颜色，你现在登录的账号还不是大会员。")) },
        confirmButton = { TextButton(onClick = { explainVip = false }) { Text(tr("知道了")) } }
    )
}

@Composable
private fun OptionRow(label: String, content: @Composable RowScope.() -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.width(48.dp))
        Row(
            Modifier.weight(1f).horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm), verticalAlignment = Alignment.CenterVertically, content = content
        )
    }
}

@Composable
internal fun ColorDot(fill: Brush, selected: Boolean, label: String, plus: Boolean = false, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Box(
        Modifier.size(36.dp).clip(CircleShape).clickable(role = Role.RadioButton, onClick = onClick)
            .semantics { this.selected = selected; contentDescription = label },
        contentAlignment = Alignment.Center
    ) {
        Box(
            Modifier.size(28.dp).clip(CircleShape).background(fill)
                .border(if (selected) 2.dp else 1.dp, if (selected) colors.primary else colors.outlineVariant, CircleShape),
            contentAlignment = Alignment.Center
        ) {
            if (plus) Icon(Icons.Outlined.Add, null, Modifier.size(16.dp), tint = colors.onSurfaceVariant)
            else if (selected) Icon(
                Icons.Filled.Check, null, Modifier.size(16.dp),
                tint = if (fill is SolidColor && fill.value.run { red * 0.3f + green * 0.59f + blue * 0.11f } > 0.6f) Color.Black else Color.White
            )
        }
    }
}

internal fun hexColor(color: Int): String = "#%06X".format(java.util.Locale.ROOT, color and 0xFFFFFF)

/** 认 `#66CCFF`、`66ccff`，别的返回 null。 */
internal fun parseHexColor(text: String): Int? =
    text.trim().removePrefix("#").takeIf { it.length == 6 }?.toIntOrNull(16)?.takeIf { it >= 0 }

/** 自定义颜色：调色相、鲜艳程度和明暗，或者直接填色号。 */
@Composable
internal fun ColorDialog(initial: Int, onPick: (Int) -> Unit, onDismiss: () -> Unit) {
    val start = remember { FloatArray(3).also { android.graphics.Color.colorToHSV(0xFF000000.toInt() or initial, it) } }
    var hue by remember { mutableFloatStateOf(start[0]) }
    var saturation by remember { mutableFloatStateOf(start[1]) }
    var value by remember { mutableFloatStateOf(start[2]) }
    var hex by remember { mutableStateOf(hexColor(initial)) }
    val color = parseHexColor(hex)
    fun slide() { hex = hexColor(android.graphics.Color.HSVToColor(floatArrayOf(hue, saturation, value))) }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("自定义颜色")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Box(
                        Modifier.size(44.dp).clip(CircleShape)
                            .background(color?.let { Color(0xFF000000 or it.toLong()) } ?: Color.Transparent)
                            .border(1.dp, MaterialTheme.colorScheme.outline, CircleShape)
                    )
                    Spacer(Modifier.width(NekoSpace.md))
                    OutlinedTextField(
                        hex, { text ->
                            hex = text.take(7)
                            parseHexColor(hex)?.let {
                                val hsv = FloatArray(3)
                                android.graphics.Color.colorToHSV(0xFF000000.toInt() or it, hsv)
                                hue = hsv[0]; saturation = hsv[1]; value = hsv[2]
                            }
                        },
                        label = { Text(tr("色号")) }, isError = color == null, singleLine = true, modifier = Modifier.weight(1f)
                    )
                }
                for ((label, current, change) in listOf(
                    Triple(tr("色相"), hue / 360f) { v: Float -> hue = v * 360f; slide() },
                    Triple(tr("鲜艳"), saturation) { v: Float -> saturation = v; slide() },
                    Triple(tr("明暗"), value) { v: Float -> value = v; slide() }
                )) Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(label, style = MaterialTheme.typography.bodySmall, modifier = Modifier.width(52.dp))
                    Slider(current, change, Modifier.weight(1f))
                }
            }
        },
        confirmButton = { TextButton(enabled = color != null, onClick = { color?.let(onPick) }) { Text(tr("确定")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}
