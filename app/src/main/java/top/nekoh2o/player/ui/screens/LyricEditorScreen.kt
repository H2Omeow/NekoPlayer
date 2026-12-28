package top.nekoh2o.player.ui.screens

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.clickable
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Forward5
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Replay5
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import top.nekoh2o.player.data.model.LyricLine
import top.nekoh2o.player.data.repo.LyricSaveTo
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.lyric.DraftLine
import top.nekoh2o.player.lyric.LyricDraft
import top.nekoh2o.player.lyric.LyricFormat
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 一句句修正歌词：边听边点时间，字也能改。 */
@Composable
fun LyricEditorDialog(
    title: String,
    lines: List<LyricLine>,
    positionMs: Long,
    isPlaying: Boolean,
    saving: Boolean,
    onToggle: () -> Unit,
    onSeek: (Long) -> Unit,
    onSave: (lines: List<LyricLine>, to: LyricSaveTo) -> Unit,
    onClose: () -> Unit,
    /** 只有 B 站视频的歌词能同步和共享，别的直接存本机。 */
    canShare: Boolean = true
) {
    val initial = remember { LyricDraft.of(lines) }
    var draft by remember { mutableStateOf(initial) }
    var leaving by remember { mutableStateOf(false) }
    var choosing by remember { mutableStateOf(false) }
    fun close() { if (draft.toLines() == initial.toLines()) onClose() else leaving = true }
    Dialog(::close, DialogProperties(usePlatformDefaultWidth = false)) {
        LyricEditorContent(title, draft, { draft = it }, positionMs, isPlaying, saving, onToggle, onSeek, {
            if (canShare) choosing = true else onSave(draft.toLines(), LyricSaveTo.DEVICE)
        }, ::close)
    }
    if (choosing) LyricSaveDialog({ choosing = false }) { onSave(draft.toLines(), it) }
    if (leaving) NekoAlertDialog(
        onDismissRequest = { leaving = false },
        title = { Text(tr("不保存就离开？")) },
        text = { Text(tr("刚才的修改会丢失。")) },
        confirmButton = { TextButton(onClose) { Text(tr("不保存")) } },
        dismissButton = { TextButton({ leaving = false }, colors = NekoDefaults.textButtonColors()) { Text(tr("继续修改")) } }
    )
}

@Composable
fun LyricEditorContent(
    title: String,
    draft: LyricDraft,
    onChange: (LyricDraft) -> Unit,
    positionMs: Long,
    isPlaying: Boolean,
    saving: Boolean,
    onToggle: () -> Unit,
    onSeek: (Long) -> Unit,
    onSave: () -> Unit,
    onClose: () -> Unit
) {
    var following by remember { mutableStateOf(true) }
    var selected by remember { mutableStateOf<Int?>(null) }
    var pasting by remember { mutableStateOf(false) }
    val now = positionMs / 1000.0
    val playing = draft.lines.filter { it.time <= now }.maxByOrNull { it.time }?.id
    // 打开时先滚到正在唱的那句
    val list = rememberLazyListState(draft.lines.indexOfFirst { it.id == playing }.minus(2).coerceAtLeast(0))

    Surface(Modifier.fillMaxSize()) {
        Column(Modifier.fillMaxSize().systemBarsPadding().imePadding(), horizontalAlignment = Alignment.CenterHorizontally) {
            Row(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.sm), verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClose) { Icon(Icons.Filled.Close, tr("关闭")) }
                Column(Modifier.weight(1f).padding(horizontal = NekoSpace.xs)) {
                    Text(tr("修正歌词"), style = MaterialTheme.typography.titleMedium)
                    Text(title, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1,
                        overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis)
                }
                Button(onSave, enabled = !saving && draft.lines.any { it.text.isNotBlank() }) {
                    Text(if (saving) tr("正在保存…") else tr("保存"))
                }
            }
            Column(Modifier.widthIn(max = 720.dp).weight(1f).fillMaxWidth()) {
                Row(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.lg), verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        tr("唱到哪句，就点哪句前面的时间"), Modifier.weight(1f),
                        style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                    TextButton({ pasting = true }, colors = NekoDefaults.textButtonColors()) { Text(tr("粘贴歌词")) }
                }
                Row(
                    Modifier.fillMaxWidth().clickable(role = Role.Switch) { following = !following }
                        .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.xs),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(tr("后面的歌词一起移动"), Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
                    Switch(following, null)
                }
                LazyColumn(
                    Modifier.weight(1f).fillMaxWidth(), list,
                    contentPadding = PaddingValues(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
                    verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)
                ) {
                    items(draft.lines, key = { it.id }) { line ->
                        DraftRow(
                            line, active = line.id == playing, selected = line.id == selected,
                            onSelect = { selected = line.id },
                            onStamp = { selected = line.id; onChange(draft.stamp(line.id, now, following)) },
                            onMove = { onChange(draft.move(line.id, it, following)) },
                            onText = { onChange(draft.edit(line.id, it)) },
                            onTranslation = { onChange(draft.editTranslation(line.id, it)) },
                            onListen = { onSeek((line.time * 1000).toLong()) },
                            onInsert = { onChange(draft.insertAfter(line.id, now)) },
                            onRemove = { onChange(draft.remove(line.id)) }
                        )
                    }
                    item {
                        TextButton({ onChange(draft.insertAfter(null, now)) }, colors = NekoDefaults.textButtonColors()) {
                            Icon(Icons.Filled.Add, null, Modifier.size(18.dp)); Spacer(Modifier.width(NekoSpace.xs)); Text(tr("在最后加一句"))
                        }
                    }
                }
            }
            Row(Modifier.padding(vertical = NekoSpace.sm), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(NekoSpace.lg)) {
                IconButton({ onSeek((positionMs - 5000).coerceAtLeast(0)) }) { Icon(Icons.Filled.Replay5, tr("后退 5 秒")) }
                FilledIconButton(onToggle, Modifier.size(52.dp)) {
                    Icon(if (isPlaying) Icons.Filled.Pause else Icons.Filled.PlayArrow, if (isPlaying) tr("暂停") else tr("播放"))
                }
                IconButton({ onSeek(positionMs + 5000) }) { Icon(Icons.Filled.Forward5, tr("前进 5 秒")) }
                Text(LyricFormat.clock(now), style = MaterialTheme.typography.titleSmall)
            }
        }
    }

    if (pasting) {
        var source by remember { mutableStateOf("") }
        NekoAlertDialog(
            onDismissRequest = { pasting = false },
            title = { Text(tr("粘贴歌词")) },
            text = {
                Column {
                    Text(tr("会替换现在的歌词。带时间的 LRC 和纯文字都可以，纯文字要再一句句点时间。"), style = MaterialTheme.typography.bodySmall)
                    Spacer(Modifier.height(NekoSpace.sm))
                    OutlinedTextField(source, { source = it }, Modifier.fillMaxWidth().heightIn(min = 140.dp, max = 280.dp), colors = NekoDefaults.textFieldColors())
                }
            },
            confirmButton = { TextButton({ onChange(LyricDraft.paste(source, now)); pasting = false }, enabled = source.isNotBlank()) { Text(tr("替换")) } },
            dismissButton = { TextButton({ pasting = false }, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) } }
        )
    }
}

@Composable
private fun DraftRow(
    line: DraftLine,
    active: Boolean,
    selected: Boolean,
    onSelect: () -> Unit,
    onStamp: () -> Unit,
    onMove: (Double) -> Unit,
    onText: (String) -> Unit,
    onTranslation: (String) -> Unit,
    onListen: () -> Unit,
    onInsert: () -> Unit,
    onRemove: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    Column(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(NekoRadius.control))
            .background(if (selected) colors.surfaceContainerHigh else if (active) colors.surfaceContainer else Color.Transparent)
            .padding(NekoSpace.xs)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                LyricFormat.clock(line.time),
                Modifier.clip(RoundedCornerShape(NekoRadius.control)).background(colors.surfaceContainerHighest)
                    .clickable(onClickLabel = tr("这句从现在开始"), role = Role.Button, onClick = onStamp)
                    .padding(horizontal = NekoSpace.sm, vertical = NekoSpace.md),
                style = MaterialTheme.typography.labelLarge, color = if (active) colors.primary else colors.onSurface
            )
            Column(Modifier.weight(1f).padding(horizontal = NekoSpace.md)) {
                Field(line.text, onText, onSelect, tr("歌词"), MaterialTheme.typography.bodyLarge.copy(color = colors.onSurface))
                if (line.translation.isNotEmpty() || selected) {
                    Field(line.translation, onTranslation, onSelect, tr("翻译（可不填）"), MaterialTheme.typography.bodySmall.copy(color = colors.onSurfaceVariant))
                }
            }
        }
        if (selected) Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            SmallButton("−0.1") { onMove(-0.1) }
            SmallButton("+0.1") { onMove(0.1) }
            SmallButton(tr("从这句听"), onListen)
            Spacer(Modifier.weight(1f))
            IconButton(onInsert) { Icon(Icons.Filled.Add, tr("在后面加一句")) }
            IconButton(onRemove) { Icon(Icons.Filled.Delete, tr("删除这句")) }
        }
    }
}

@Composable
private fun SmallButton(label: String, onClick: () -> Unit) =
    TextButton(onClick, colors = NekoDefaults.textButtonColors(), contentPadding = PaddingValues(horizontal = NekoSpace.sm)) { Text(label, maxLines = 1) }

@Composable
private fun Field(value: String, onChange: (String) -> Unit, onFocus: () -> Unit, hint: String, style: TextStyle) {
    BasicTextField(
        value, { onChange(it.replace('\n', ' ')) },
        Modifier.fillMaxWidth().padding(vertical = NekoSpace.xs).onFocusChanged { if (it.isFocused) onFocus() },
        textStyle = style, cursorBrush = SolidColor(MaterialTheme.colorScheme.primary),
        decorationBox = { inner -> Box { if (value.isEmpty()) Text(hint, style = style, color = style.color.copy(alpha = 0.5f)); inner() } }
    )
}
