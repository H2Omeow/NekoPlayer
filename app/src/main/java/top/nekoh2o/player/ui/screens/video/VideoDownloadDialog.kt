package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material3.Checkbox
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.repo.VideoDownloadChoice
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoDropdownMenu
import top.nekoh2o.player.ui.theme.NekoSpace

/**
 * 选好要下什么。[qualities] 是这个账号能看的清晰度和名字，从高到低。
 * [onConfirm] 的最后一个参数是要不要把这次的选择记为默认。
 */
@Composable
fun VideoDownloadDialog(
    title: String,
    initial: VideoDownloadChoice,
    qualities: List<Pair<Int, String>>,
    quality: Int,
    onDismiss: () -> Unit,
    onConfirm: (VideoDownloadChoice, Int, Boolean) -> Unit
) {
    var choice by remember { mutableStateOf(initial) }
    var picked by remember { mutableIntStateOf(quality) }
    var keep by remember { mutableStateOf(false) }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("下载")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState())) {
                Text(title, maxLines = 2, overflow = TextOverflow.Ellipsis)
                Option(tr("视频"), null, choice.video) { choice = choice.copy(video = it) }
                Option(tr("音频"), null, choice.audio) { choice = choice.copy(audio = it) }
                Option(tr("字幕"), tr("有字幕就存成 SRT 文件，没有就跳过"), choice.subtitles) { choice = choice.copy(subtitles = it) }
                Option(tr("弹幕"), tr("存成 ASS 文件，多数播放器会当字幕自动加载"), choice.danmaku) { choice = choice.copy(danmaku = it) }
                HorizontalDivider(Modifier.padding(vertical = NekoSpace.xs))
                val both = choice.video && choice.audio
                Option(
                    tr("合并成一个视频文件"),
                    if (both) null else tr("视频和音频都选了才能合并"),
                    choice.merging,
                    enabled = both
                ) { choice = choice.copy(merge = it) }
                if (choice.video && qualities.size > 1) {
                    QualityPicker(qualities, picked) { picked = it }
                }
                HorizontalDivider(Modifier.padding(vertical = NekoSpace.xs))
                Option(tr("记为默认选择"), tr("不勾选就只用这一次"), keep) { keep = it }
            }
        },
        confirmButton = {
            TextButton(onClick = { onConfirm(choice, picked, keep) }, enabled = !choice.empty) { Text(tr("下载")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}

@Composable
private fun Option(label: String, hint: String?, checked: Boolean, enabled: Boolean = true, onChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().heightIn(min = 48.dp)
            .toggleable(checked, enabled = enabled, role = Role.Checkbox, onValueChange = onChange),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Checkbox(checked, onCheckedChange = null, enabled = enabled, modifier = Modifier.padding(end = NekoSpace.md))
        Column {
            Text(
                label,
                style = MaterialTheme.typography.bodyLarge,
                color = MaterialTheme.colorScheme.onSurface.copy(alpha = if (enabled) 1f else 0.5f)
            )
            if (hint != null) Text(hint, style = MaterialTheme.typography.bodySmall)
        }
    }
}

@Composable
private fun QualityPicker(qualities: List<Pair<Int, String>>, picked: Int, onPick: (Int) -> Unit) {
    var open by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(vertical = NekoSpace.xs), verticalAlignment = Alignment.CenterVertically) {
        Text(tr("清晰度"), Modifier.weight(1f), style = MaterialTheme.typography.bodyLarge, color = MaterialTheme.colorScheme.onSurface)
        Box {
            OutlinedButton(onClick = { open = true }) {
                Text(qualities.firstOrNull { it.first == picked }?.second ?: tr("自动"))
                Icon(Icons.Filled.ArrowDropDown, null, Modifier.padding(start = NekoSpace.xs))
            }
            NekoDropdownMenu(expanded = open, onDismissRequest = { open = false }, modifier = Modifier.width(200.dp)) {
                qualities.forEach { (value, label) ->
                    DropdownMenuItem(text = { Text(label) }, onClick = { open = false; onPick(value) })
                }
            }
        }
    }
}
