package top.nekoh2o.player.ui.screens.cloud

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Language
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.LinkOff
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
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
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextOverflow
import top.nekoh2o.player.data.cloud.CloudFile
import top.nekoh2o.player.data.cloud.CloudShare
import top.nekoh2o.player.data.cloud.cloudDate
import top.nekoh2o.player.data.cloud.formatBytes
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 选链接种类、有效期和下载次数。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun CloudShareDialog(file: CloudFile, onDismiss: () -> Unit, onShare: (direct: Boolean, days: Int, maxDownloads: Int) -> Unit) {
    var direct by remember { mutableStateOf(false) }
    var days by remember { mutableIntStateOf(7) }
    var limit by remember { mutableIntStateOf(0) }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("分享文件")) },
        text = {
            Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Text(file.name + " · " + formatBytes(file.size), maxLines = 2, overflow = TextOverflow.Ellipsis)
                ModeRow(!direct, Icons.Outlined.Language, tr("网页链接"), tr("对方打开网页，登录后点下载，用对方自己的下载额度。")) { direct = false }
                ModeRow(direct, Icons.Outlined.Link, tr("直接文件链接"), tr("点开就下载，不用登录，也能放进下载工具。每次下载扣你的额度，额度不够时对方下不了。")) { direct = true }
                Text(tr("有效期"), Modifier.padding(top = NekoSpace.sm), style = MaterialTheme.typography.labelLarge)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    listOf(1, 7, 30, 0).forEach { NekoChip(if (it == 0) tr("永不") else tr("{days} 天", "days" to it), days == it, { days = it }) }
                }
                Text(tr("下载次数"), style = MaterialTheme.typography.labelLarge)
                FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    listOf(0, 1, 5, 20, 100).forEach {
                        NekoChip(if (it == 0) tr("不限") else tr("{count} 次", "count" to it), limit == it, { limit = it })
                    }
                }
            }
        },
        confirmButton = { TextButton(onClick = { onShare(direct, days, limit) }) { Text(tr("生成链接")) } },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}

@Composable
private fun ModeRow(selected: Boolean, icon: ImageVector, title: String, subtitle: String, onClick: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Surface(
        selected = selected,
        onClick = onClick,
        shape = RoundedCornerShape(NekoRadius.control),
        color = if (selected) colors.primaryContainer else colors.surfaceContainerHighest
    ) {
        Row(
            Modifier.fillMaxWidth().padding(NekoSpace.md),
            horizontalArrangement = Arrangement.spacedBy(NekoSpace.md),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Icon(icon, contentDescription = null)
            Column(Modifier.weight(1f)) {
                Text(title, style = MaterialTheme.typography.bodyLarge)
                Text(subtitle, style = MaterialTheme.typography.bodySmall)
            }
            if (selected) Icon(Icons.Filled.Check, contentDescription = null)
        }
    }
}

/** 我发出去的、还有效的分享。 */
@Composable
internal fun CloudSharesContent(shares: List<CloudShare>, onCopy: (CloudShare) -> Unit, onSend: (CloudShare) -> Unit, onRevoke: (CloudShare) -> Unit) {
    if (shares.isEmpty()) {
        EmptyState(
            Icons.Outlined.LinkOff, tr("没有有效的分享"),
            description = tr("在「文件」里点分享，生成的链接会列在这里，随时可以取消。")
        )
        return
    }
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        shares.forEach { share ->
            CloudCard {
                Row(
                    Modifier.padding(start = NekoSpace.lg, end = NekoSpace.xs, top = NekoSpace.sm, bottom = NekoSpace.sm),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Column(Modifier.weight(1f)) {
                        Text(share.name, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyLarge)
                        Text(
                            listOf(
                                if (share.direct) tr("直接文件链接") else tr("网页链接"),
                                if (share.maxDownloads > 0) tr("已下载 {count} / {limit} 次", "count" to share.downloads, "limit" to share.maxDownloads)
                                else tr("已下载 {count} 次", "count" to share.downloads),
                                if (share.expiresAt == 0L) tr("永不过期") else tr("{date} 到期", "date" to cloudDate(share.expiresAt))
                            ).joinToString(" · "),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                    IconButton(onClick = { onSend(share) }) { Icon(Icons.AutoMirrored.Outlined.Send, tr("发送给好友")) }
                    IconButton(onClick = { onCopy(share) }) { Icon(Icons.Outlined.ContentCopy, tr("复制链接")) }
                    IconButton(onClick = { onRevoke(share) }) { Icon(Icons.Outlined.LinkOff, tr("取消分享")) }
                }
            }
        }
    }
}
