package top.nekoh2o.player.ui.components

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoSpace
import java.util.Locale

/** 常用颜色，取色窗口最上面那几排。 */
private val Swatches = listOf(
    0xFFFFFFFF, 0xFFCAC2DC, 0xFF8A8894, 0xFF000000, 0xFFF0546E, 0xFFFF7A45, 0xFFFFB03A,
    0xFFFFE08A, 0xFF8BD450, 0xFF5EF0C0, 0xFF39E8FF, 0xFF4CA3FF, 0xFFB388FF, 0xFFFF5FD2
).map { it.toInt() }

fun colorHex(argb: Int): String = String.format(Locale.US, "#%06X", argb and 0xFFFFFF)

/** 认「#F0546E」「f0546e」「#F56」；不像颜色就是 null。 */
fun parseHex(text: String): Int? {
    var digits = text.trim().removePrefix("#")
    if (digits.length == 3) digits = digits.map { "$it$it" }.joinToString("")
    if (!Regex("[0-9a-fA-F]{6}").matches(digits)) return null
    return digits.toInt(16) or 0xFF000000.toInt()
}

/** 选一个颜色。拖动时就通过 [onChange] 告诉外面，好边看边调；取消时换回原来的颜色。 */
@Composable
fun ColorPickerDialog(title: String, initial: Int, onChange: (Int) -> Unit, onDone: () -> Unit) {
    val original = remember { initial }
    // 直接存色相、鲜艳、明亮：调到黑色或灰色再调回来时色相不会丢
    var hsv by remember { mutableStateOf(FloatArray(3).also { android.graphics.Color.colorToHSV(initial, it) }) }
    var hex by remember { mutableStateOf(colorHex(initial)) }
    val value = android.graphics.Color.HSVToColor(hsv)
    fun set(next: FloatArray, typed: Boolean = false) {
        hsv = next
        val color = android.graphics.Color.HSVToColor(next)
        if (!typed) hex = colorHex(color)
        onChange(color)
    }
    fun with(index: Int, part: Float) = hsv.copyOf().also { it[index] = part }
    fun pick(color: Int, typed: Boolean = false) = set(FloatArray(3).also { android.graphics.Color.colorToHSV(color, it) }, typed)
    fun shade(hue: Float, saturation: Float, bright: Float) = Color(android.graphics.Color.HSVToColor(floatArrayOf(hue, saturation, bright)))

    NekoAlertDialog(
        onDismissRequest = { onChange(original); onDone() },
        title = { Text(title) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Swatches.chunked(7).forEach { row ->
                    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.SpaceBetween) {
                        row.forEach { color -> ColorDot(color, colorHex(color), selected = value == color) { pick(color) } }
                    }
                }
                GradientSlider(tr("色相"), hsv[0] / 360f, (0..360 step 60).map { shade(it % 360f, 1f, 1f) }) { set(with(0, (it * 360f).coerceAtMost(359.9f))) }
                GradientSlider(tr("鲜艳"), hsv[1], listOf(shade(hsv[0], 0f, hsv[2]), shade(hsv[0], 1f, hsv[2]))) { set(with(1, it)) }
                GradientSlider(tr("明亮"), hsv[2], listOf(Color.Black, shade(hsv[0], hsv[1], 1f))) { set(with(2, it)) }
                Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)) {
                    Box(
                        Modifier.size(44.dp).clip(RoundedCornerShape(10.dp)).background(Color(value))
                            .border(1.dp, MaterialTheme.colorScheme.outlineVariant, RoundedCornerShape(10.dp))
                    )
                    OutlinedTextField(
                        value = hex,
                        onValueChange = { text ->
                            hex = text.take(7)
                            parseHex(hex)?.let { pick(it, typed = true) }
                        },
                        label = { Text(tr("颜色代码")) },
                        singleLine = true,
                        isError = parseHex(hex) == null,
                        modifier = Modifier.weight(1f)
                    )
                }
            }
        },
        confirmButton = { TextButton(onClick = onDone, colors = NekoDefaults.textButtonColors()) { Text(tr("确定")) } },
        dismissButton = {
            TextButton(onClick = { onChange(original); onDone() }, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) }
        }
    )
}

@Composable
private fun GradientSlider(label: String, value: Float, colors: List<Color>, onChange: (Float) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(label, style = MaterialTheme.typography.bodySmall, modifier = Modifier.width(48.dp))
        Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
            Box(Modifier.fillMaxWidth().padding(horizontal = 8.dp).height(12.dp).clip(CircleShape).background(Brush.horizontalGradient(colors)))
            Slider(
                value.coerceIn(0f, 1f), onChange,
                colors = SliderDefaults.colors(
                    thumbColor = Color.White, activeTrackColor = Color.Transparent, inactiveTrackColor = Color.Transparent
                ),
                modifier = Modifier.semantics { contentDescription = label }
            )
        }
    }
}

@Composable
private fun ColorDot(color: Int, label: String, selected: Boolean = false, onClick: () -> Unit) {
    val scheme = MaterialTheme.colorScheme
    Box(
        Modifier.size(32.dp).clip(CircleShape).background(Color(color))
            .border(if (selected) 3.dp else 1.dp, if (selected) scheme.primary else scheme.outlineVariant, CircleShape)
            .clickable(role = Role.Button, onClick = onClick)
            .semantics { contentDescription = label }
    )
}

/** 设置里的一行颜色：点开取色。给了 [onEnd] 就能再加一个颜色变成渐变。 */
@Composable
fun ColorTile(
    title: String,
    color: Int,
    onChange: (Int) -> Unit,
    subtitle: String? = null,
    end: Int? = null,
    onEnd: ((Int?) -> Unit)? = null
) {
    var picking by remember { mutableStateOf(false) }
    var pickingEnd by remember { mutableStateOf(false) }
    SettingsTile(title = title, subtitle = subtitle, onClick = { picking = true }, trailing = {
        ColorDot(color, "$title ${colorHex(color)}") { picking = true }
        if (onEnd != null) {
            if (end != null) {
                Icon(
                    Icons.AutoMirrored.Filled.ArrowForward, contentDescription = null,
                    tint = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.size(16.dp)
                )
                ColorDot(end, "${tr("渐变到")} ${colorHex(end)}") { pickingEnd = true }
                IconButton(onClick = { onEnd(null) }) {
                    Icon(Icons.Default.Close, contentDescription = tr("去掉渐变"), modifier = Modifier.size(18.dp))
                }
            } else {
                TextButton(
                    onClick = {
                        val hsv = FloatArray(3).also { android.graphics.Color.colorToHSV(color, it) }
                        hsv[0] = (hsv[0] + 40f) % 360f
                        onEnd(android.graphics.Color.HSVToColor(hsv))
                    },
                    colors = NekoDefaults.textButtonColors()
                ) { Text(tr("加渐变")) }
            }
        }
    })
    if (picking) ColorPickerDialog(title, color, onChange) { picking = false }
    if (pickingEnd && end != null && onEnd != null) ColorPickerDialog(tr("渐变到"), end, { onEnd(it) }) { pickingEnd = false }
}
