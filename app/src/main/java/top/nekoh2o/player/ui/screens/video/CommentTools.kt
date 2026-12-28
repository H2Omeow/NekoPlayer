package top.nekoh2o.player.ui.screens.video

import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import top.nekoh2o.player.data.bilibili.CommentItem
import top.nekoh2o.player.data.bilibili.ReportReason
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoDropdownMenu
import top.nekoh2o.player.ui.theme.NekoSpace

/** 评论右下角的「更多」。 */
@Composable
internal fun CommentMenu(comment: CommentItem, actions: CommentActions) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }, modifier = Modifier.size(40.dp)) {
            Icon(Icons.Outlined.MoreVert, tr("更多"), Modifier.size(18.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
        NekoDropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            DropdownMenuItem(
                text = { Text(tr("不看这条")) },
                leadingIcon = { Icon(Icons.Outlined.VisibilityOff, null) },
                onClick = { open = false; actions.onHide(comment) }
            )
            DropdownMenuItem(
                text = { Text(tr("举报")) },
                leadingIcon = { Icon(Icons.Outlined.Flag, null) },
                onClick = { open = false; actions.onReport(comment) }
            )
        }
    }
}

/** 从中间某条开始看时，上面的入口。 */
@Composable
internal fun EarlierReplies(replies: CommentList) {
    Box(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 44.dp)
            .clickable(enabled = !replies.loadingEarlier, role = Role.Button, onClick = replies::loadEarlier),
        contentAlignment = Alignment.Center
    ) {
        if (replies.loadingEarlier) CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
        else Text(
            if (replies.earlierFailed) tr("加载失败，点击重试") else tr("查看前面的回复"),
            style = MaterialTheme.typography.labelLarge, color = MaterialTheme.colorScheme.primary
        )
    }
}

/** 底色亮一下再慢慢褪掉，告诉人点的是这条。 */
@Composable
internal fun Modifier.briefHighlight(active: Boolean, onDone: () -> Unit): Modifier {
    val color by animateColorAsState(
        MaterialTheme.colorScheme.primary.copy(alpha = if (active) 0.2f else 0f), tween(if (active) 0 else 900), label = "highlight"
    )
    val done by rememberUpdatedState(onDone)
    if (active) LaunchedEffect(Unit) { delay(1600); done() }
    return background(color)
}

/** 选原因再举报。 */
@Composable
internal fun ReportCommentDialog(comment: CommentItem, sending: Boolean, onSubmit: (ReportReason, String) -> Unit, onDismiss: () -> Unit) {
    var reason by remember { mutableStateOf<ReportReason?>(null) }
    var detail by remember { mutableStateOf("") }
    NekoAlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(tr("举报 {name} 的评论", "name" to comment.uname)) },
        text = {
            Column(Modifier.heightIn(max = 380.dp).verticalScroll(rememberScrollState())) {
                for (item in ReportReason.entries) Row(
                    Modifier.fillMaxWidth().selectable(reason == item, role = Role.RadioButton) { reason = item }.heightIn(min = 42.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    RadioButton(selected = reason == item, onClick = null)
                    Spacer(Modifier.width(NekoSpace.md))
                    Text(item.label, style = MaterialTheme.typography.bodyMedium)
                }
                if (reason == ReportReason.OTHER) OutlinedTextField(
                    detail, { detail = it.take(200) },
                    label = { Text(tr("说说是什么问题")) }, modifier = Modifier.fillMaxWidth(), maxLines = 4
                )
            }
        },
        confirmButton = {
            TextButton(
                enabled = !sending && reason != null && (reason != ReportReason.OTHER || detail.isNotBlank()),
                onClick = { reason?.let { onSubmit(it, detail.trim()) } }
            ) { Text(tr("举报")) }
        },
        dismissButton = { TextButton(onClick = onDismiss) { Text(tr("取消")) } }
    )
}
