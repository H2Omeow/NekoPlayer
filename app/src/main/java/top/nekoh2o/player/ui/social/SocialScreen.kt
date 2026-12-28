package top.nekoh2o.player.ui.social

import top.nekoh2o.player.ui.components.RegisterAccountButton
import top.nekoh2o.player.ui.components.ScreenHeader


import top.nekoh2o.player.ui.components.NekoBottomSheet
import top.nekoh2o.player.ui.components.NekoTab

import top.nekoh2o.player.i18n.NekoI18n.tr

import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.social.ShareOptions
import top.nekoh2o.player.data.social.SocialConversation
import top.nekoh2o.player.data.social.SocialMessage
import top.nekoh2o.player.data.social.SocialProgress
import top.nekoh2o.player.data.social.platformLabel
import top.nekoh2o.player.data.social.summary
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.theme.NekoSpace

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SocialScreen(vm: PlayerViewModel, onLogin: () -> Unit) {
    val social = vm.socialVm
    val state by social.state.collectAsState()
    val player by vm.ui.collectAsState()
    var tab by rememberSaveable { mutableIntStateOf(0) }

    LaunchedEffect(tab, state.started) {
        if (!state.started) return@LaunchedEffect
        // 回到这一页时补上新的，翻过的不丢
        if (tab == 1) social.loadFeed(keepOlder = true)
        if (tab == 2) social.community.loadDiscover()
    }

    if (!player.loggedIn) {
        LoginPrompt(onLogin)
        return
    }

    val active = state.active
    if (active != null) {
        ChatScreen(social, state, active, player.current, player.playlists)
    } else {
        Column(Modifier.fillMaxSize()) {
            ScreenHeader(tr("社区")) {
                NoticeBell(state.noticeUnread, social.community::openNotices)
                IconButton(onClick = social::openMyProfile) {
                    Icon(Icons.Outlined.AccountCircle, contentDescription = tr("我的主页"))
                }
            }
            PrimaryTabRow(selectedTabIndex = tab, containerColor = Color.Transparent) {
                val messages = if (state.unread > 0) tr("消息 {count}", "count" to state.unread) else tr("消息")
                listOf(messages, tr("动态"), tr("发现")).forEachIndexed { i, label -> NekoTab(label, tab == i) { tab = i } }
            }
            when (tab) {
                0 -> MessagesTab(social, state)
                1 -> FeedTab(social, state)
                else -> DiscoverTab(social, state)
            }
        }
        PostSheet(social, state, player.current)
    }
}

@Composable
private fun LoginPrompt(onLogin: () -> Unit) {
    Column(
        Modifier.fillMaxSize().padding(NekoSpace.xl),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center
    ) {
        Icon(
            Icons.Outlined.ChatBubbleOutline,
            contentDescription = null,
            modifier = Modifier.size(54.dp),
            tint = MaterialTheme.colorScheme.primary
        )
        Spacer(Modifier.height(NekoSpace.lg))
        Text(tr("登录后使用社区"), style = MaterialTheme.typography.titleLarge)
        Spacer(Modifier.height(NekoSpace.sm))
        Text(
            tr("关注喜欢的人、发送私信，把正在听的歌分享给朋友。"),
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.height(NekoSpace.xl))
        Button(onClick = onLogin) { Text(tr("登录 NekoPlayer 账号")) }
        RegisterAccountButton()
    }
}

@Composable
private fun MessagesTab(social: SocialViewModel, state: SocialUiState) {
    if (state.conversations.isEmpty()) {
        if (state.loadingConversations) return SocialLoading()
        state.conversationsError?.let { return SocialFailure(it, social::refreshConversations) }
        EmptyState(
            Icons.Outlined.ChatBubbleOutline,
            tr("还没有私信"),
            description = tr("在「发现」里找到朋友，开始聊天吧。")
        )
        return
    }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
        items(state.conversations, key = { it.id }) { conversation ->
            ConversationRow(conversation, online = conversation.peerId in state.online) {
                social.openChat(conversation.peerId, conversation)
            }
        }
    }
}

@Composable
private fun ConversationRow(
    conversation: SocialConversation,
    online: Boolean = false,
    onClick: () -> Unit
) {
    val peer = conversation.peer
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick)
            .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Box {
            SocialAvatar(peer, 48.dp)
            if (online) {
                Box(
                    Modifier
                        .align(Alignment.BottomEnd)
                        .size(12.dp)
                        .clip(CircleShape)
                        .background(Color(0xFF4ADE80))
                        .border(2.dp, MaterialTheme.colorScheme.surface, CircleShape)
                )
            }
        }
        Spacer(Modifier.width(NekoSpace.md))
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    peer?.displayName ?: tr("用户"),
                    style = MaterialTheme.typography.titleSmall,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
                Text(
                    shortTime(conversation.updatedAt),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            Spacer(Modifier.height(3.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    preview(conversation.lastMessage),
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f)
                )
                if (conversation.unread > 0) {
                    Spacer(Modifier.width(NekoSpace.sm))
                    Badge { Text(if (conversation.unread > 99) "99+" else conversation.unread.toString()) }
                }
            }
        }
    }
}

// ==================== 分享弹窗 ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ShareSongSheet(vm: PlayerViewModel) {
    val state by vm.socialVm.state.collectAsState()
    val player by vm.ui.collectAsState()
    val playbackProgress by vm.playbackProgress.collectAsState()
    val song = state.shareComposer ?: return
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    var message by rememberSaveable(song.id, song.source) { mutableStateOf("") }
    var showSharer by rememberSaveable(song.id, song.source) { mutableStateOf(true) }
    var cover by rememberSaveable(song.id, song.source) { mutableStateOf(true) }
    var album by rememberSaveable(song.id, song.source) { mutableStateOf(false) }
    var lyric by rememberSaveable(song.id, song.source) { mutableStateOf(false) }
    var progress by rememberSaveable(song.id, song.source) { mutableStateOf(false) }
    val isCurrent = player.current?.let { it.id == song.id && it.source == song.source } == true
    val currentLyric = if (isCurrent && playbackProgress.lyricIndex in player.lyrics.indices) {
        player.lyrics[playbackProgress.lyricIndex].text
    } else ""

    NekoBottomSheet(onDismissRequest = { vm.socialVm.closeShareComposer() }) {
        Column(
            Modifier.fillMaxWidth().padding(horizontal = NekoSpace.xl).padding(bottom = NekoSpace.xl)
        ) {
            Text(tr("分享歌曲"), style = MaterialTheme.typography.titleLarge)
            Spacer(Modifier.height(NekoSpace.md))
            Row(verticalAlignment = Alignment.CenterVertically) {
                Artwork(song.pc, size = 54.dp)
                Spacer(Modifier.width(NekoSpace.md))
                Column {
                    Text(song.nm, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(
                        "${song.ar} · ${platformLabel(song)}",
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
            Spacer(Modifier.height(NekoSpace.md))
            OutlinedTextField(
                value = message,
                onValueChange = { message = it.take(200) },
                modifier = Modifier.fillMaxWidth(),
                placeholder = { Text(tr("写一句留言（可选）")) },
                maxLines = 3
            )
            Spacer(Modifier.height(NekoSpace.sm))
            SwitchRow(tr("显示分享者身份"), showSharer) { showSharer = it }
            SwitchRow(tr("包含封面"), cover) { cover = it }
            SwitchRow(tr("包含专辑名"), album) { album = it }
            if (isCurrent && currentLyric.isNotBlank()) {
                SwitchRow(tr("包含当前歌词片段"), lyric) { lyric = it }
            }
            if (isCurrent) {
                SwitchRow(tr("包含播放进度"), progress) { progress = it }
            }
            Spacer(Modifier.height(NekoSpace.md))
            val result = state.shareResult
            if (result != null) {
                Text(
                    tr("分享链接已生成"),
                    color = MaterialTheme.colorScheme.primary,
                    style = MaterialTheme.typography.titleSmall
                )
                Spacer(Modifier.height(NekoSpace.sm))
                OutlinedTextField(
                    value = result.url,
                    onValueChange = {},
                    readOnly = true,
                    modifier = Modifier.fillMaxWidth(),
                    singleLine = true
                )
                Row(Modifier.padding(top = NekoSpace.sm), horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    OutlinedButton(onClick = {
                        clipboard.setText(AnnotatedString(result.url))
                        android.widget.Toast.makeText(context, tr("已复制链接"), android.widget.Toast.LENGTH_SHORT).show()
                    }) { Text(tr("复制")) }
                    OutlinedButton(onClick = {
                        val share = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, "${result.song.nm} - ${result.song.ar}\n${result.url}")
                        }
                        context.startActivity(Intent.createChooser(share, tr("分享链接")))
                    }) { Text(tr("系统分享")) }
                    if (state.active != null) {
                        OutlinedButton(onClick = {
                            vm.socialVm.sendSong(song)
                            vm.socialVm.closeShareComposer()
                        }) { Text(tr("发到当前会话")) }
                    }
                }
            } else {
                Button(
                    onClick = {
                        vm.socialVm.createShare(
                            song = song,
                            messageText = message,
                            options = ShareOptions(
                                showSharer = showSharer,
                                cover = cover,
                                album = album,
                                lyric = lyric && isCurrent,
                                progress = progress && isCurrent
                            ),
                            lyric = if (isCurrent) currentLyric else "",
                            progress = if (isCurrent && playbackProgress.durationMs > 0) {
                                SocialProgress(playbackProgress.positionMs, playbackProgress.durationMs)
                            } else null
                        )
                    },
                    modifier = Modifier.fillMaxWidth(),
                    enabled = !state.shareBusy
                ) {
                    if (state.shareBusy) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                    else Text(tr("生成分享链接"))
                }
                state.shareError?.let {
                    Spacer(Modifier.height(NekoSpace.sm))
                    Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
                }
            }
        }
    }
}

@Composable
private fun SwitchRow(title: String, checked: Boolean, onCheckedChange: (Boolean) -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable { onCheckedChange(!checked) }.padding(vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(title, Modifier.weight(1f), style = MaterialTheme.typography.bodyMedium)
        Switch(checked = checked, onCheckedChange = onCheckedChange)
    }
}

private fun preview(message: SocialMessage?): String =
    if (message == null) tr("开始聊天") else message.summary().ifBlank { tr("[消息]") }
