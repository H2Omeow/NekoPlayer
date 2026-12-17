package top.nekoh2o.player.ui.screens.cloud

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.OpenInNew
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.ArrowUpward
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.outlined.SwapVert
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.cloud.CloudTransfer
import top.nekoh2o.player.data.cloud.TransferPhase
import top.nekoh2o.player.data.cloud.cloudTime
import top.nekoh2o.player.data.cloud.formatBytes
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.theme.NekoSpace

internal class TransferActions(
    val pause: (CloudTransfer) -> Unit,
    val resume: (CloudTransfer) -> Unit,
    val remove: (CloudTransfer) -> Unit,
    val open: (CloudTransfer) -> Unit,
    val clearDone: () -> Unit,
    val borrow: () -> Unit,
    val useCard: () -> Unit
)

@Composable
internal fun CloudTransfersContent(tasks: List<CloudTransfer>, actions: TransferActions) {
    if (tasks.isEmpty()) {
        EmptyState(
            Icons.Outlined.SwapVert, tr("没有传输任务"),
            description = tr("上传和下载的进度都在这里，可以暂停，中断后能接着传。")
        )
        return
    }
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        tasks.firstOrNull { it.phase == TransferPhase.QUOTA }?.let { QuotaStopped(it, actions) }
        tasks.forEach { TransferRow(it, actions) }
        if (tasks.any { it.phase == TransferPhase.DONE }) {
            TextButton(onClick = actions.clearDone) { Text(tr("清除已完成的记录")) }
        }
    }
}

@Composable
private fun QuotaStopped(task: CloudTransfer, actions: TransferActions) = CloudCard {
    Column(Modifier.padding(NekoSpace.lg), verticalArrangement = Arrangement.spacedBy(NekoSpace.md)) {
        Text(
            if (task.resetAt > 0) tr("{reason}，{time} 恢复。下载已暂停，不会自动预支。", "reason" to task.error, "time" to cloudTime(task.resetAt))
            else tr("{reason}。下载已暂停，不会自动预支。", "reason" to task.error),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.error
        )
        Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            FilledTonalButton(onClick = actions.borrow) { Text(tr("去预支")) }
            FilledTonalButton(onClick = actions.useCard) { Text(tr("用重置卡")) }
        }
    }
}

private fun status(task: CloudTransfer): String {
    val progress = formatBytes(task.transferred) + " / " + formatBytes(task.size)
    return when (task.phase) {
        TransferPhase.QUEUED -> tr("排队中 · {size}", "size" to formatBytes(task.size))
        TransferPhase.RUNNING -> if (task.speed > 0) progress + " · " + formatBytes(task.speed) + "/s" else progress
        TransferPhase.PAUSED -> tr("已暂停 · {progress}", "progress" to progress)
        TransferPhase.QUOTA -> task.error + " · " + progress
        TransferPhase.FAILED -> task.error ?: tr("传输失败")
        TransferPhase.DONE ->
            if (task.upload) tr("已上传 · {size}", "size" to formatBytes(task.size))
            else tr("已下载 · {size}", "size" to formatBytes(task.size))
    }
}

@Composable
private fun TransferRow(task: CloudTransfer, actions: TransferActions) = CloudCard {
    val colors = MaterialTheme.colorScheme
    val stopped = task.phase == TransferPhase.FAILED || task.phase == TransferPhase.QUOTA
    Column(Modifier.padding(start = NekoSpace.lg, end = NekoSpace.xs, top = NekoSpace.xs, bottom = NekoSpace.sm)) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(
                if (task.upload) Icons.Filled.ArrowUpward else Icons.Filled.ArrowDownward,
                contentDescription = if (task.upload) tr("上传") else tr("下载"), tint = colors.onSurfaceVariant
            )
            Column(Modifier.weight(1f).padding(start = NekoSpace.md)) {
                Text(task.name, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodyLarge)
                Text(
                    status(task), maxLines = 2, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.bodySmall,
                    color = if (stopped) colors.error else colors.onSurfaceVariant
                )
            }
            when {
                task.active -> IconButton(onClick = { actions.pause(task) }) { Icon(Icons.Filled.Pause, tr("暂停")) }
                task.phase == TransferPhase.FAILED -> IconButton(onClick = { actions.resume(task) }) { Icon(Icons.Filled.Refresh, tr("重试")) }
                task.phase != TransferPhase.DONE -> IconButton(onClick = { actions.resume(task) }) { Icon(Icons.Filled.PlayArrow, tr("继续")) }
                !task.upload -> IconButton(onClick = { actions.open(task) }) { Icon(Icons.AutoMirrored.Outlined.OpenInNew, tr("打开文件")) }
            }
            IconButton(onClick = { actions.remove(task) }) {
                Icon(Icons.Filled.Close, if (task.phase == TransferPhase.DONE) tr("移除记录") else tr("取消"))
            }
        }
        if (task.phase != TransferPhase.DONE) {
            LinearProgressIndicator(
                progress = { task.progress },
                modifier = Modifier.fillMaxWidth().padding(end = NekoSpace.md, bottom = NekoSpace.xs).height(4.dp),
                color = if (stopped) colors.error else colors.primary,
                drawStopIndicator = {}
            )
        }
    }
}
