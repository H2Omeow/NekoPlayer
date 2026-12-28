package top.nekoh2o.player.ui.screens

import androidx.compose.foundation.clickable
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.filled.CloudUpload
import androidx.compose.material.icons.filled.PhoneAndroid
import androidx.compose.material.icons.filled.Public
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.semantics.Role
import top.nekoh2o.player.data.repo.LyricSaveTo
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.theme.NekoDefaults
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.util.Locale
import kotlin.math.abs
import top.nekoh2o.player.data.repo.LyricOrigin
import top.nekoh2o.player.data.repo.LyricSource
import top.nekoh2o.player.data.repo.source
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.LyricInfo
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 调歌词时间、修正歌词的操作。 */
class LyricControls(
    /** 整体挪多少毫秒，正数是延后。 */
    val onNudge: (Long) -> Unit = {},
    val onReset: () -> Unit = {},
    /** 这一句正在唱，对到现在。 */
    val onAlign: (Int) -> Unit = {},
    val onEdit: () -> Unit = {},
    val onSave: (LyricSaveTo) -> Unit = {},
    val onWithdraw: () -> Unit = {},
    val onSource: (LyricSource) -> Unit = {},
    val onGenerate: () -> Unit = {},
    val onCancelGenerate: () -> Unit = {},
    val onDeleteGenerated: () -> Unit = {}
)

private val Soft = Color.White.copy(alpha = 0.7f)

/** 歌词从哪来的一句说明；普通歌曲没什么可说的。 */
internal fun lyricOriginLabel(info: LyricInfo): String = when (info.origin) {
    LyricOrigin.NORMAL -> ""
    LyricOrigin.SUBTITLE -> tr("来自 B 站字幕")
    LyricOrigin.ALIGNED -> tr("已按视频自动对齐")
    LyricOrigin.UNALIGNED -> tr("没能自动对齐，可以手动调")
    LyricOrigin.SHARED -> if (info.owned) tr("你修正过的歌词，已共享") else tr("{name} 修正过的歌词", "name" to info.author)
    LyricOrigin.SYNCED -> tr("你修正过的歌词，已同步到账号")
    LyricOrigin.MINE -> tr("你修正过的歌词，只在本机")
    LyricOrigin.GENERATED -> tr("自动生成，可能有错")
}

internal fun lyricOffsetLabel(offsetMs: Long): String {
    if (offsetMs == 0L) return tr("没有调整")
    val seconds = String.format(Locale.ROOT, "%.1f", abs(offsetMs) / 1000.0)
    return if (offsetMs > 0) tr("延后 {seconds} 秒", "seconds" to seconds) else tr("提前 {seconds} 秒", "seconds" to seconds)
}

/** 歌词下面的一行：左边说明来历，右边进入调整。 */
@Composable
internal fun LyricFooter(info: LyricInfo, onTune: () -> Unit, modifier: Modifier = Modifier) {
    Row(modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
        val note = listOf(lyricOriginLabel(info), if (info.offsetMs != 0L) lyricOffsetLabel(info.offsetMs) else "")
            .filter { it.isNotEmpty() }.joinToString(" · ")
        Text(
            note, Modifier.weight(1f).padding(end = NekoSpace.sm), color = Soft,
            style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis
        )
        TextButton(onTune, colors = ButtonDefaults.textButtonColors(contentColor = Color.White)) {
            Icon(Icons.Filled.Tune, null, Modifier.size(16.dp))
            Spacer(Modifier.width(NekoSpace.xs))
            Text(tr("调歌词"), style = MaterialTheme.typography.labelMedium)
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun LyricTuningPanel(
    info: LyricInfo,
    /** B 站视频才能选来源和共享。 */
    canShare: Boolean,
    controls: LyricControls,
    onDone: () -> Unit,
    modifier: Modifier = Modifier
) {
    var choosing by remember { mutableStateOf(false) }
    // 别的歌只有生成的、自己改过的能改，而且只存本机
    val canEdit = canShare || info.origin == LyricOrigin.GENERATED || info.origin == LyricOrigin.MINE
    if (choosing) LyricSaveDialog({ choosing = false }, controls.onSave)
    Column(
        modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(NekoRadius.card))
            .background(Color.Black.copy(alpha = 0.35f))
            .padding(horizontal = NekoSpace.md, vertical = NekoSpace.sm)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                tr("点一下正在唱的那句，歌词就会对到现在"), Modifier.weight(1f), color = Soft,
                style = MaterialTheme.typography.bodySmall
            )
            PanelButton(tr("完成"), onClick = onDone)
        }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
            Step("−0.5", tr("提前 {seconds} 秒", "seconds" to "0.5")) { controls.onNudge(-500) }
            Step("−0.1", tr("提前 {seconds} 秒", "seconds" to "0.1")) { controls.onNudge(-100) }
            Text(
                lyricOffsetLabel(info.offsetMs), Modifier.weight(1f), color = Color.White, textAlign = TextAlign.Center,
                style = MaterialTheme.typography.titleSmall, fontWeight = FontWeight.SemiBold, maxLines = 1
            )
            Step("+0.1", tr("延后 {seconds} 秒", "seconds" to "0.1")) { controls.onNudge(100) }
            Step("+0.5", tr("延后 {seconds} 秒", "seconds" to "0.5")) { controls.onNudge(500) }
        }
        if (canShare) SourcePicker(info, controls.onSource)
        if (canEdit || info.offsetMs != 0L) FlowRow(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.Center) {
            if (info.offsetMs != 0L) PanelButton(tr("恢复"), !info.saving, onClick = controls.onReset)
            if (canEdit) {
                PanelButton(tr("修改歌词"), !info.saving, onClick = controls.onEdit)
                if (info.origin == LyricOrigin.GENERATED) PanelButton(tr("删除生成的歌词"), !info.saving, onClick = controls.onDeleteGenerated)
                if (info.owned) PanelButton(tr("撤回我的修正"), !info.saving, onClick = controls.onWithdraw)
                if (info.offsetMs != 0L || canShare && (info.origin == LyricOrigin.MINE || info.origin == LyricOrigin.SYNCED)) {
                    PanelButton(if (info.saving) tr("正在保存…") else tr("保存…"), !info.saving) {
                        if (canShare) choosing = true else controls.onSave(LyricSaveTo.DEVICE)
                    }
                }
            }
        }
    }
}

/** 修正过的歌词存到哪，每次保存都由用户选。 */
@Composable
internal fun LyricSaveDialog(onDismiss: () -> Unit, onPick: (LyricSaveTo) -> Unit) {
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("这份歌词存到哪？")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                SaveChoice(Icons.Filled.PhoneAndroid, tr("只存本机"), tr("只在这台设备上用")) { onDismiss(); onPick(LyricSaveTo.DEVICE) }
                SaveChoice(Icons.Filled.CloudUpload, tr("同步到本站账号"), tr("登录同一账号的设备都能用，别人看不到")) { onDismiss(); onPick(LyricSaveTo.ACCOUNT) }
                SaveChoice(Icons.Filled.Public, tr("共享给所有人"), tr("播放同一个视频的人都能用，会显示你的名字")) { onDismiss(); onPick(LyricSaveTo.EVERYONE) }
            }
        },
        confirmButton = { TextButton(onDismiss, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) } }
    )
}

@Composable
private fun SaveChoice(icon: ImageVector, title: String, detail: String, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clip(RoundedCornerShape(NekoRadius.control)).clickable(role = Role.Button, onClick = onClick)
            .padding(NekoSpace.sm),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(NekoSpace.md)
    ) {
        Icon(icon, null, tint = MaterialTheme.colorScheme.primary)
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleSmall, color = MaterialTheme.colorScheme.onSurface)
            Text(detail, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    }
}

internal fun lyricSourceLabel(source: LyricSource): String = when (source) {
    LyricSource.SUBTITLE -> tr("B 站字幕")
    LyricSource.MATCHED -> tr("网易云歌词")
    LyricSource.CORRECTED -> tr("修正过的歌词")
    LyricSource.GENERATED -> tr("自动生成")
}

/** 选歌词来源，只影响正在放的这首。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun SourcePicker(info: LyricInfo, onSource: (LyricSource) -> Unit) {
    val current = info.origin.source
    val enabled = !info.loading && !info.saving
    Column(Modifier.fillMaxWidth().padding(top = NekoSpace.sm)) {
        Text(
            if (info.loading) tr("正在找歌词…") else tr("歌词来源"), color = Soft,
            style = MaterialTheme.typography.labelMedium
        )
        FlowRow(Modifier.fillMaxWidth().selectableGroup(), horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            LyricSource.entries.forEach { source ->
                val selected = source == current
                FilterChip(
                    selected = selected, onClick = { if (!selected) onSource(source) }, enabled = enabled,
                    label = { Text(lyricSourceLabel(source), maxLines = 1) },
                    border = null,
                    colors = FilterChipDefaults.filterChipColors(
                        containerColor = Color.White.copy(alpha = 0.14f), labelColor = Color.White,
                        disabledContainerColor = Color.White.copy(alpha = 0.08f), disabledLabelColor = Soft,
                        selectedContainerColor = Color.White, selectedLabelColor = Color.Black,
                        disabledSelectedContainerColor = Soft
                    )
                )
            }
        }
    }
}

@Composable
private fun Step(label: String, description: String, onClick: () -> Unit) {
    TextButton(
        onClick, Modifier.heightIn(min = 44.dp).semantics { contentDescription = description },
        contentPadding = PaddingValues(horizontal = NekoSpace.sm),
        shape = RoundedCornerShape(NekoRadius.control),
        colors = ButtonDefaults.textButtonColors(containerColor = Color.White.copy(alpha = 0.14f), contentColor = Color.White)
    ) { Text(label, maxLines = 1) }
}

@Composable
private fun PanelButton(label: String, enabled: Boolean = true, onClick: () -> Unit) {
    TextButton(
        onClick, enabled = enabled, contentPadding = PaddingValues(horizontal = NekoSpace.md),
        colors = ButtonDefaults.textButtonColors(contentColor = Color.White, disabledContentColor = Color.White.copy(alpha = 0.4f))
    ) { Text(label, maxLines = 1) }
}
