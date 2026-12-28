package top.nekoh2o.player.ui.social

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.outlined.FavoriteBorder
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.social.SocialFeedItem
import top.nekoh2o.player.data.social.SocialProfile
import top.nekoh2o.player.data.social.SocialReply
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 动态详情：上面是动态，下面是回复，最下面写回复。点一条回复就是回复它。 */
@Composable
internal fun ItemContent(social: SocialViewModel, state: SocialUiState, panel: SocialPanel.Item, item: SocialFeedItem) {
    val community = social.community
    val likes = state.reaction(item)?.likes ?: 0
    val list = rememberLazyListState()
    // 自己刚发的排在最后，滚过去让人看到
    var sent by remember { mutableIntStateOf(0) }
    LaunchedEffect(sent) {
        if (sent == 0) return@LaunchedEffect
        withFrameNanos {}
        list.animateScrollToItem((list.layoutInfo.totalItemsCount - 1).coerceAtLeast(0))
    }
    Column(Modifier.fillMaxSize()) {
        LazyColumn(Modifier.weight(1f).fillMaxWidth(), state = list, contentPadding = PaddingValues(bottom = NekoSpace.md)) {
            item(key = "item") {
                Box(Modifier.padding(horizontal = NekoSpace.sm)) { ItemCard(social, state, item, full = true) }
            }
            if (likes > 0) item(key = "likes") {
                TextButton(onClick = { community.openLikers(item.id) }, modifier = Modifier.padding(horizontal = NekoSpace.sm)) {
                    Text(tr("{count} 人赞过", "count" to likes))
                }
            }
            item(key = "line") { HorizontalDivider(Modifier.padding(vertical = NekoSpace.xs)) }
            items(panel.replies, key = { it.id }) { reply ->
                ReplyRow(
                    social, reply,
                    onReply = { community.replyTo(panel.key, reply) },
                    onDelete = { community.deleteReply(panel.key, reply) }.takeIf { reply.owned || item.owned }
                )
            }
            item(key = "end") {
                Box(Modifier.fillMaxWidth().padding(NekoSpace.lg), contentAlignment = Alignment.Center) {
                    when {
                        panel.repliesError != null -> TextButton(onClick = { community.loadReplies(panel.key) }) {
                            Text(tr("没读出来，点这里重试"))
                        }
                        panel.more -> {
                            // 露出来了就接着读下一页
                            LaunchedEffect(panel.cursor, panel.loading) { if (!panel.loading) community.loadReplies(panel.key) }
                            CircularProgressIndicator()
                        }
                        panel.replies.isEmpty() -> Text(
                            tr("还没有回复"),
                            style = MaterialTheme.typography.bodyMedium,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
            }
        }
        ReplyInput(social, panel) { sent++ }
    }
}

@Composable
private fun ReplyInput(social: SocialViewModel, panel: SocialPanel.Item, onSent: () -> Unit) {
    var text by rememberSaveable { mutableStateOf("") }
    var sending by remember { mutableStateOf(false) }
    HorizontalDivider()
    Column(Modifier.fillMaxWidth().navigationBarsPadding().imePadding()) {
        panel.replyTo?.let { reply ->
            ReplyingBar(
                tr("回复 {name}", "name" to (reply.user?.displayName ?: tr("用户"))), reply.text, tr("取消回复")
            ) { social.community.replyTo(panel.key, null) }
        }
        Row(Modifier.padding(NekoSpace.sm), verticalAlignment = Alignment.CenterVertically) {
            OutlinedTextField(
                value = text,
                onValueChange = { text = it.take(SocialCommunity.REPLY_LENGTH) },
                modifier = Modifier.weight(1f),
                placeholder = { Text(tr("写回复…")) },
                maxLines = 4,
                shape = RoundedCornerShape(NekoRadius.card),
                colors = NekoDefaults.textFieldColors()
            )
            Spacer(Modifier.width(NekoSpace.xs))
            FilledIconButton(enabled = !sending && text.isNotBlank(), onClick = {
                val body = text
                sending = true
                // 发出去了才清空，没发成还能再点一次
                social.community.sendReply(panel.key, body) { sent ->
                    sending = false
                    if (sent && text == body) text = ""
                    if (sent) onSent()
                }
            }) { Icon(Icons.AutoMirrored.Filled.Send, contentDescription = tr("发送")) }
        }
    }
}

@Composable
private fun ReplyRow(social: SocialViewModel, reply: SocialReply, onReply: () -> Unit, onDelete: (() -> Unit)?) {
    val name = reply.user?.displayName ?: tr("用户")
    Row(
        Modifier.fillMaxWidth().clickable(onClickLabel = tr("回复 {name}", "name" to name), onClick = onReply)
            .padding(start = NekoSpace.xl, end = NekoSpace.sm, top = NekoSpace.sm, bottom = NekoSpace.sm)
    ) {
        Box(Modifier.clickable { reply.user?.id?.let(social::openProfile) }) { SocialAvatar(reply.user, 32.dp) }
        Spacer(Modifier.width(NekoSpace.md))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(name, style = MaterialTheme.typography.labelLarge, maxLines = 1, overflow = TextOverflow.Ellipsis)
            reply.replyTo?.let { parent ->
                Text(
                    tr("回复 {name}", "name" to (parent.user?.displayName ?: tr("用户"))) + "：" +
                        parent.text.ifBlank { tr("这条回复已经删了") },
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis
                )
            }
            Text(reply.text, style = MaterialTheme.typography.bodyMedium)
            if (reply.hidden) HiddenNote(tr("这条回复被人举报了，管理员看过之前只有你自己看得到。"))
            Text(
                shortTime(reply.createdAt),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        ContentMenu(
            copy = reply.text,
            deleteTitle = tr("删除这条回复？"),
            onDelete = onDelete,
            onReport = { social.community.openReport("r" + reply.id) }.takeIf { !reply.owned }
        )
    }
}

/** 谁赞了这条动态。 */
@Composable
internal fun LikersContent(social: SocialViewModel, state: SocialUiState, users: List<SocialProfile>) {
    if (users.isEmpty()) return EmptyState(Icons.Outlined.FavoriteBorder, tr("还没有人点赞"))
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
        items(users, key = { it.id }) { PersonRow(social, state, it) }
    }
}
