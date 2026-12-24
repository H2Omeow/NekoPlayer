package top.nekoh2o.player.ui.social

import top.nekoh2o.player.ui.components.RegisterAccountButton
import top.nekoh2o.player.ui.components.ScreenHeader

import androidx.activity.compose.BackHandler

import top.nekoh2o.player.ui.components.NekoBottomSheet
import top.nekoh2o.player.ui.components.NekoTab

import top.nekoh2o.player.i18n.NekoI18n.tr

import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.PersonAdd
import androidx.compose.material.icons.filled.Search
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import coil.compose.AsyncImage
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.social.ShareOptions
import top.nekoh2o.player.data.social.SocialConversation
import top.nekoh2o.player.data.social.SocialFeedItem
import top.nekoh2o.player.data.social.SocialListening
import top.nekoh2o.player.data.social.SocialMessage
import top.nekoh2o.player.data.social.SocialProgress
import top.nekoh2o.player.data.social.SocialShare
import top.nekoh2o.player.data.social.platformLabel
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

private val SOCIAL_BASE = "https://player.nekoh2o.top"

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SocialScreen(vm: PlayerViewModel, onLogin: () -> Unit) {
    val social = vm.socialVm
    val state by social.state.collectAsState()
    val player by vm.ui.collectAsState()
    var tab by rememberSaveable { mutableIntStateOf(0) }

    LaunchedEffect(tab, state.started) {
        if (tab == 1 && state.started) social.loadFeed()
    }

    if (!player.loggedIn) {
        LoginPrompt(onLogin)
        return
    }

    val active = state.active
    if (active != null) {
        ChatScreen(social, state, active, player.current)
    } else {
        Column(Modifier.fillMaxSize()) {
            ScreenHeader(tr("社区")) {
                IconButton(onClick = social::openMyProfile) {
                    Icon(Icons.Outlined.AccountCircle, contentDescription = tr("我的主页"))
                }
            }
            PrimaryTabRow(selectedTabIndex = tab, containerColor = Color.Transparent) {
                val messages = if (state.unread > 0) tr("消息 {count}", "count" to state.unread) else tr("消息")
                listOf(messages, tr("关注动态"), tr("发现")).forEachIndexed { i, label -> NekoTab(label, tab == i) { tab = i } }
            }
            when (tab) {
                0 -> MessagesTab(social, state)
                1 -> FeedTab(social, state)
                else -> DiscoverTab(social, state)
            }
        }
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

@Composable
private fun ChatScreen(social: SocialViewModel, state: SocialUiState, conversation: SocialConversation, current: Song?) {
    val messages = state.messages
    val error = state.chatError
    var text by rememberSaveable(conversation.id) { mutableStateOf("") }
    val listState = rememberLazyListState()

    // 看得见的时候收到的消息才算看过
    LifecycleResumeEffect(social) {
        social.setChatShown(true)
        onPauseOrDispose { social.setChatShown(false) }
    }

    // 往上翻看以前的消息时不往下拽；本来就在底部，或者是自己刚发的，才跟到最新一条
    var shown by remember(conversation.id) { mutableIntStateOf(0) }
    var sending by remember(conversation.id) { mutableStateOf(false) }
    LaunchedEffect(messages.size) {
        val newest = messages.lastOrNull() ?: return@LaunchedEffect
        val bottom = listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0
        if (shown == 0) listState.scrollToItem(messages.lastIndex)
        else if (newest.owned || bottom >= shown - 2) listState.animateScrollToItem(messages.lastIndex)
        shown = messages.size
    }

    BackHandler(onBack = social::closeChat)

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = NekoSpace.sm, vertical = NekoSpace.xs),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = social::closeChat) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = tr("返回会话列表"))
            }
            Row(
                Modifier.weight(1f).clickable { conversation.peer?.id?.let(social::openProfile) },
                verticalAlignment = Alignment.CenterVertically
            ) {
                SocialAvatar(conversation.peer, 38.dp)
                Spacer(Modifier.width(NekoSpace.sm))
                Column(Modifier.weight(1f)) {
                    Text(
                        conversation.peer?.displayName ?: tr("用户"),
                        style = MaterialTheme.typography.titleMedium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    if (conversation.peerId in state.online) {
                        Text(
                            tr("在线"),
                            style = MaterialTheme.typography.labelSmall,
                            color = Color(0xFF4ADE80)
                        )
                    }
                }
            }
        }
        HorizontalDivider()
        if (messages.isEmpty() && (state.messagesLoading || error != null)) {
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                if (error != null) SocialFailure(error, social::retryChat) else CircularProgressIndicator()
            }
        } else {
            LazyColumn(
                Modifier.weight(1f).fillMaxWidth(),
                state = listState,
                contentPadding = PaddingValues(NekoSpace.md),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                items(messages, key = { it.id }) { message ->
                    MessageBubble(social, message)
                }
            }
        }
        Row(
            Modifier.fillMaxWidth().imePadding().padding(horizontal = NekoSpace.sm, vertical = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = { social.openShareComposer(current) }) {
                Icon(Icons.Filled.MusicNote, contentDescription = tr("分享当前歌曲"))
            }
            OutlinedTextField(
                value = text,
                onValueChange = { text = it.take(2000) },
                modifier = Modifier.weight(1f),
                placeholder = { Text(tr("输入消息…")) },
                maxLines = 4,
                shape = RoundedCornerShape(NekoRadius.card)
            )
            Spacer(Modifier.width(NekoSpace.xs))
            FilledIconButton(enabled = !sending && text.isNotBlank(), onClick = {
                val body = text
                sending = true
                // 发出去了才清空，没发成还能再点一次
                social.sendText(body) { sent ->
                    sending = false
                    if (sent && text == body) text = ""
                }
            }) {
                Icon(Icons.AutoMirrored.Filled.Send, contentDescription = tr("发送"))
            }
        }
    }
}

@Composable
private fun MessageBubble(social: SocialViewModel, message: SocialMessage) {
    val context = LocalContext.current
    if (message.deleted) {
        Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
            Text(
                if (message.owned) tr("你撤回了一条消息") else tr("对方撤回了一条消息"),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        return
    }
    val bubbleText = if (message.owned) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.onSurface
    val bubbleAction = if (message.owned) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.primary
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = if (message.owned) Arrangement.End else Arrangement.Start
    ) {
        CompositionLocalProvider(LocalContentColor provides bubbleText) {
        Column(
            Modifier.widthIn(max = 300.dp).clip(RoundedCornerShape(14.dp))
                .background(
                    if (message.owned) MaterialTheme.colorScheme.primary.copy(alpha = 0.92f)
                    else MaterialTheme.colorScheme.surfaceContainerHigh
                )
                .padding(horizontal = 12.dp, vertical = 9.dp)
        ) {
            if (message.kind == "song" && message.song != null) {
                val song = message.song
                Row(verticalAlignment = Alignment.CenterVertically) {
                    AsyncImage(
                        model = song.pc,
                        contentDescription = null,
                        modifier = Modifier.size(52.dp).clip(RoundedCornerShape(8.dp))
                    )
                    Spacer(Modifier.width(10.dp))
                    Column {
                        Text(
                            song.nm,
                            style = MaterialTheme.typography.bodyMedium,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Text(
                            song.ar,
                            style = MaterialTheme.typography.labelSmall,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                        Row {
                            TextButton(
                                onClick = { social.play(song) },
                                colors = ButtonDefaults.textButtonColors(contentColor = bubbleAction)
                            ) { Text(tr("播放")) }
                            if (!message.shareToken.isNullOrBlank()) {
                                TextButton(
                                    onClick = {
                                        context.startActivity(
                                            Intent(
                                                Intent.ACTION_VIEW,
                                                Uri.parse("$SOCIAL_BASE/s/${message.shareToken}")
                                            )
                                        )
                                    },
                                    colors = ButtonDefaults.textButtonColors(contentColor = bubbleAction)
                                ) { Text(tr("查看")) }
                            }
                        }
                    }
                }
                if (message.text.isNotBlank()) {
                    Spacer(Modifier.height(4.dp))
                    Text(message.text, style = MaterialTheme.typography.bodyMedium)
                }
            } else {
                Text(message.text.ifBlank { " " }, style = MaterialTheme.typography.bodyMedium)
            }
        }
        }
    }
    Row(
        Modifier.fillMaxWidth(),
        horizontalArrangement = if (message.owned) Arrangement.End else Arrangement.Start
    ) {
        Text(
            shortTime(message.createdAt),
            style = MaterialTheme.typography.labelSmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        if (message.owned) {
            Spacer(Modifier.width(NekoSpace.sm))
            Text(
                tr("撤回"),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.clickable { social.deleteMessage(message.id) }
            )
        }
    }
}

@Composable
private fun FeedTab(social: SocialViewModel, state: SocialUiState) {
    if (state.feed.isEmpty() && state.listening.isEmpty()) {
        if (state.feedLoading) return SocialLoading()
        state.feedError?.let { return SocialFailure(it, social::loadFeed) }
        EmptyState(
            Icons.Filled.PersonAdd,
            tr("还没有关注动态"),
            description = tr("去「发现」关注喜欢的人。他们正在听的歌、分享、收藏和评论都会出现在这里。")
        )
        return
    }
    LazyColumn(
        Modifier.fillMaxSize(),
        contentPadding = PaddingValues(NekoSpace.md),
        verticalArrangement = Arrangement.spacedBy(NekoSpace.md)
    ) {
        if (state.listening.isNotEmpty()) {
            item(key = "listening") { ListeningStrip(social, state.listening) }
        }
        items(state.feed, key = { it.id }) { item ->
            val share = item.share
            if (item.type == "share" && share != null) FeedCard(social, share) else ActivityCard(social, item)
        }
    }
}

/** 关注的人正在听的歌，点一下一起听。 */
@Composable
private fun ListeningStrip(social: SocialViewModel, entries: List<SocialListening>) {
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        Text(tr("正在听"), style = MaterialTheme.typography.titleSmall)
        androidx.compose.foundation.lazy.LazyRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            items(entries, key = { it.user?.id.orEmpty() }) { entry -> ListeningCard(social, entry, Modifier.width(220.dp)) }
        }
    }
}

/** 收藏、评论了一首歌，或者公开了一个歌单。 */
@Composable
private fun ActivityCard(social: SocialViewModel, item: SocialFeedItem) {
    val song = item.song
    val playlist = item.playlist
    Surface(
        Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(NekoRadius.card),
        color = MaterialTheme.colorScheme.surfaceContainerLow
    ) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
                Modifier.clickable { item.user?.id?.let(social::openProfile) },
                verticalAlignment = Alignment.CenterVertically
            ) {
                SocialAvatar(item.user, 32.dp)
                Spacer(Modifier.width(8.dp))
                Column {
                    Text(
                        (item.user?.displayName ?: tr("用户")) + " " + activityVerb(item.type),
                        style = MaterialTheme.typography.labelLarge
                    )
                    Text(
                        shortTime(item.createdAt),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
            if (item.text.isNotBlank()) Text(item.text, style = MaterialTheme.typography.bodyMedium)
            if (playlist != null) PlaylistLine(playlist) { social.openPlaylist(playlist.id) }
            else if (song != null) Row(verticalAlignment = Alignment.CenterVertically) {
                SongLine(song, Modifier.weight(1f))
                TextButton(onClick = { social.play(song) }) { Text(tr("播放")) }
            }
        }
    }
}

@Composable
private fun FeedCard(social: SocialViewModel, share: SocialShare) {
    val context = LocalContext.current
    Surface(
        Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(NekoRadius.card),
        color = MaterialTheme.colorScheme.surfaceContainerLow
    ) {
        Column(Modifier.padding(12.dp)) {
            Row(
                Modifier.clickable { share.sharer?.id?.let(social::openProfile) },
                verticalAlignment = Alignment.CenterVertically
            ) {
                SocialAvatar(share.sharer, 32.dp)
                Spacer(Modifier.width(8.dp))
                Column {
                    Text(share.sharer?.displayName ?: tr("用户"), style = MaterialTheme.typography.labelLarge)
                    Text(
                        "${shortTime(share.createdAt)} · ${tr(share.platform)}",
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
            Spacer(Modifier.height(10.dp))
            Row(verticalAlignment = Alignment.CenterVertically) {
                AsyncImage(
                    model = share.song.pc,
                    contentDescription = null,
                    modifier = Modifier.size(60.dp).clip(RoundedCornerShape(9.dp))
                )
                Spacer(Modifier.width(10.dp))
                Column(Modifier.weight(1f)) {
                    Text(
                        share.song.nm.ifBlank { tr("未知歌曲") },
                        style = MaterialTheme.typography.titleSmall,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Text(
                        share.song.ar.ifBlank { tr("未知歌手") },
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
            if (share.message.isNotBlank()) {
                Spacer(Modifier.height(8.dp))
                Text(share.message, style = MaterialTheme.typography.bodySmall)
            }
            if (share.lyricSnippet.isNotBlank()) {
                Spacer(Modifier.height(8.dp))
                Text(
                    share.lyricSnippet,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
            Row(Modifier.padding(top = 4.dp)) {
                TextButton(onClick = {
                    social.play(share.song, share.progress?.positionMs ?: 0)
                }) { Text(tr("播放")) }
                TextButton(onClick = {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("$SOCIAL_BASE/s/${share.token}")))
                }) { Text(tr("查看分享")) }
            }
        }
    }
}

@Composable
private fun DiscoverTab(social: SocialViewModel, state: SocialUiState) {
    var query by rememberSaveable { mutableStateOf("") }
    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(NekoSpace.md),
            verticalAlignment = Alignment.CenterVertically
        ) {
            OutlinedTextField(
                value = query,
                onValueChange = { query = it.take(64) },
                modifier = Modifier.weight(1f),
                placeholder = { Text(tr("搜索用户名或昵称")) },
                leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
                singleLine = true,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { social.search(query) }),
                shape = RoundedCornerShape(NekoRadius.card)
            )
            Spacer(Modifier.width(NekoSpace.sm))
            Button(onClick = { social.search(query) }, enabled = !state.searching) {
                Text(tr("搜索"))
            }
        }
        if (state.searching) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (state.searchResults.isEmpty()) {
            EmptyState(
                Icons.Filled.Search,
                state.searchNote ?: tr("发现用户"),
                description = tr("输入至少 2 个字符，找到朋友后可以关注或私信。")
            )
        } else {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
                items(state.searchResults, key = { it.id }) { PersonRow(social, state, it) }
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

private fun preview(message: SocialMessage?): String = when {
    message == null -> tr("开始聊天")
    message.deleted -> tr("[消息已撤回]")
    message.kind == "song" -> tr("[歌曲] {title}", "title" to (message.song?.nm ?: tr("分享")))
    message.text.isNotBlank() -> message.text
    else -> tr("[消息]")
}
