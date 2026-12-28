package top.nekoh2o.player.ui.screens.storage

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import java.io.File
import java.util.Locale
import kotlin.math.roundToLong
import top.nekoh2o.player.data.storage.STORAGE_MEGABYTE
import top.nekoh2o.player.data.storage.StorageItem
import top.nekoh2o.player.data.storage.StorageKind
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

private const val GIGABYTE = 1024 * STORAGE_MEGABYTE

@Composable
private fun Cancel(onClick: () -> Unit) =
    TextButton(onClick, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) }

@Composable
private fun Danger(label: String, onClick: () -> Unit) = TextButton(
    onClick, colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)
) { Text(label) }

@Composable
internal fun ConfirmDialog(title: String, body: String, action: String, onDismiss: () -> Unit, onConfirm: () -> Unit) = NekoAlertDialog(
    onDismissRequest = onDismiss,
    title = { Text(title) },
    text = { Text(body) },
    confirmButton = { Danger(action) { onDismiss(); onConfirm() } },
    dismissButton = { Cancel(onDismiss) }
)

/** 整类清空；[onConfirm] 的参数是保留的要不要一起删。 */
@Composable
internal fun ClearDialog(kind: StorageKind, kept: Int, onDismiss: () -> Unit, onConfirm: (Boolean) -> Unit) {
    var all by remember { mutableStateOf(false) }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("清空{name}？", "name" to kindLabel(kind))) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Text(lossLabel(kind))
                if (kept > 0) Row(
                    Modifier.fillMaxWidth().toggleable(all, role = Role.Checkbox) { all = it }.padding(vertical = NekoSpace.sm),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
                ) {
                    Checkbox(all, onCheckedChange = null)
                    Text(tr("标了保留的 {count} 项也一起删", "count" to kept))
                }
            }
        },
        confirmButton = { Danger(tr("清空")) { onDismiss(); onConfirm(all) } },
        dismissButton = { Cancel(onDismiss) }
    )
}

/** 几个里面选一个，点了就算；关掉弹窗由外面来做。 */
@Composable
internal fun <T> ChooseDialog(title: String, options: List<Pair<T, String>>, current: T, onDismiss: () -> Unit, onChoose: (T) -> Unit) =
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(title) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                options.forEach { (value, label) ->
                    Row(
                        Modifier.fillMaxWidth()
                            .selectable(value == current, role = Role.RadioButton) { onChoose(value) }
                            .heightIn(min = 48.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
                    ) {
                        RadioButton(value == current, onClick = null)
                        Text(label)
                    }
                }
            }
        },
        confirmButton = {},
        dismissButton = { Cancel(onDismiss) }
    )

private val Limits = listOf<Long>(100, 256, 512, 1024, 2048, 5120, 10240).map { it * STORAGE_MEGABYTE }

/** 选上限（字节），0 是不限。 */
@Composable
internal fun LimitDialog(current: Long, onDismiss: () -> Unit, onChoose: (Long) -> Unit) {
    var custom by remember { mutableStateOf(false) }
    if (custom) return CustomLimitDialog(current, onDismiss, onChoose)
    ChooseDialog(
        title = tr("最多占用"),
        options = (Limits + 0L + current).toSortedSet().map { it to limitLabel(it) } + (-1L to tr("自定义")),
        current = current,
        onDismiss = onDismiss,
        onChoose = { if (it < 0) custom = true else { onDismiss(); onChoose(it) } }
    )
}

/** 用户填的数字；太小什么也存不下，太大没有意义，都不收。 */
internal fun parseLimit(text: String, gigabytes: Boolean): Long? {
    val number = text.trim().toDoubleOrNull()?.takeIf { it.isFinite() } ?: return null
    return (number * if (gigabytes) GIGABYTE else STORAGE_MEGABYTE).roundToLong()
        .takeIf { it in 10 * STORAGE_MEGABYTE..10 * 1024 * GIGABYTE }
}

@Composable
internal fun CustomLimitDialog(current: Long, onDismiss: () -> Unit, onChoose: (Long) -> Unit) {
    var gigabytes by remember { mutableStateOf(current >= GIGABYTE) }
    var text by remember {
        val value = current.toDouble() / if (gigabytes) GIGABYTE else STORAGE_MEGABYTE
        mutableStateOf(if (current <= 0) "" else String.format(Locale.US, "%.1f", value).removeSuffix(".0"))
    }
    val value = parseLimit(text, gigabytes)
    val submit = { if (value != null) { onDismiss(); onChoose(value) } }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("最多占用")) },
        text = {
            Row(verticalAlignment = Alignment.Top, horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                OutlinedTextField(
                    value = text,
                    onValueChange = { input -> text = input.filter { it.isDigit() || it == '.' }.take(8) },
                    singleLine = true,
                    isError = text.isNotEmpty() && value == null,
                    supportingText = if (text.isNotEmpty() && value == null) ({ Text(tr("最少 10MB")) }) else null,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Decimal, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { submit() }),
                    colors = NekoDefaults.textFieldColors(),
                    modifier = Modifier.weight(1f)
                )
                Row(Modifier.padding(top = NekoSpace.sm), horizontalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
                    NekoChip("MB", !gigabytes, { gigabytes = false })
                    NekoChip("GB", gigabytes, { gigabytes = true })
                }
            }
        },
        confirmButton = {
            TextButton(submit, enabled = value != null, colors = NekoDefaults.textButtonColors()) { Text(tr("确定")) }
        },
        dismissButton = { Cancel(onDismiss) }
    )
}

/** 看一张缓存的壁纸；[onUse] 为 null 时不能换上（已经在用）。 */
@Composable
internal fun WallpaperDialog(item: StorageItem, onDismiss: () -> Unit, onUse: (() -> Unit)?) = NekoAlertDialog(
    onDismissRequest = onDismiss,
    title = { Text(item.title, maxLines = 1, overflow = TextOverflow.Ellipsis) },
    text = {
        AsyncImage(
            model = File(item.path.orEmpty()),
            contentDescription = item.title,
            contentScale = ContentScale.Fit,
            modifier = Modifier.fillMaxWidth().heightIn(max = 420.dp).clip(RoundedCornerShape(NekoRadius.control))
        )
    },
    confirmButton = {
        if (onUse != null) TextButton({ onDismiss(); onUse() }, colors = NekoDefaults.textButtonColors()) { Text(tr("设为背景")) }
    },
    dismissButton = { TextButton(onDismiss, colors = NekoDefaults.textButtonColors()) { Text(tr("关闭")) } }
)
