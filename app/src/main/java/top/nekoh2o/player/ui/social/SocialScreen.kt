package top.nekoh2o.player.ui.social

import top.nekoh2o.player.ui.components.RegisterAccountButton
import top.nekoh2o.player.ui.components.ScreenHeader
import top.nekoh2o.player.ui.theme.NekoDefaults

import androidx.activity.compose.BackHandler

import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoBottomSheet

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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.PersonAdd
import androidx.compose.material.icons.filled.Search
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.social.ShareOptions
import top.nekoh2o.player.data.social.SocialConversation
import top.nekoh2o.player.data.social.SocialFeedItem
import top.nekoh2o.player.data.social.SocialListening
import top.nekoh2o.player.data.social.SocialPreferences
import top.nekoh2o.player.data.social.SocialVisibility
import top.nekoh2o.player.data.social.SocialMessage
import top.nekoh2o.player.data.social.SocialProfile
import top.nekoh2o.player.data.social.SocialProgress
import top.nekoh2o.player.data.social.SocialShare
import top.nekoh2o.player.data.social.SocialSong
import top.nekoh2o.player.data.social.platformLabel
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

private val SOCIAL_BASE = "https://player.nekoh2o.top"

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SocialScreen(vm: PlayerViewModel, onLogin: () -> Unit) {
    val state by vm.socialVm.state.collectAsState()
    val player by vm.ui.collectAsState()
    var tab by rememberSaveable { mutableIntStateOf(0) }

    LaunchedEffect(state.started, player.loggedIn) {
        if (player.loggedIn && !state.started) vm.socialVm.start()
    }
    LaunchedEffect(tab) {
        if (tab == 1) vm.socialVm.loadFeed()
    }

    if (!player.loggedIn) {
        LoginPrompt(onLogin)
        return
    }

    val active = state.active
    if (active != null) {
        ChatScreen(vm, active, state.messages, state.messagesLoading, active.peerId in state.online)
    } else {
        Column(Modifier.fillMaxSize()) {
            ScreenHeader(tr("社区"))
            PrimaryTabRow(selectedTabIndex = tab, containerColor = Color.Transparent) {
                Tab(selected = tab == 0, onClick = { tab = 0 }, text = {
                    Text(if (state.unread > 0) tr("消息 {count}", "count" to state.unread) else tr("消息"))
                })
                Tab(selected = tab == 1, onClick = { tab = 1 }, text = { Text(tr("关注动态")) })
                Tab(selected = tab == 2, onClick = { tab = 2 }, text = { Text(tr("发现")) })
            }
            when (tab) {
                0 -> MessagesTab(vm, state)
                1 -> FeedTab(vm, state, player.current)
                else -> DiscoverTab(vm, state)
            }
        }
    }

}

/** 用户主页弹窗，放在最上层（见 MainActivity）。 */
@Composable
fun SocialProfileHost(vm: PlayerViewModel) {
    val state by vm.socialVm.state.collectAsState()
    if (state.profile != null || state.profileLoading) ProfileSheet(vm, state)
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
private fun MessagesTab(vm: PlayerViewModel, state: SocialUiState) {
    if (state.loadingConversations && state.conversations.isEmpty()) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        return
    }
    if (state.conversations.isEmpty()) {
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
                vm.socialVm.openChat(conversation.peerId, conversation)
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
            Avatar(peer, 48.dp)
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
private fun ChatScreen(
    vm: PlayerViewModel,
    conversation: SocialConversation,
    messages: List<SocialMessage>,
    loading: Boolean,
    online: Boolean = false
) {
    var text by rememberSaveable(conversation.id) { mutableStateOf("") }
    val player by vm.ui.collectAsState()
    val listState = rememberLazyListState()

    LaunchedEffect(messages.size) {
        if (messages.isNotEmpty()) listState.animateScrollToItem(messages.lastIndex)
    }

    BackHandler { vm.socialVm.closeChat() }

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = NekoSpace.sm, vertical = NekoSpace.xs),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = { vm.socialVm.closeChat() }) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = tr("返回会话列表"))
            }
            Row(
                Modifier.weight(1f).clickable { conversation.peer?.id?.let(vm.socialVm::loadProfile) },
                verticalAlignment = Alignment.CenterVertically
            ) {
                Avatar(conversation.peer, 38.dp)
                Spacer(Modifier.width(NekoSpace.sm))
                Column(Modifier.weight(1f)) {
                    Text(
                        conversation.peer?.displayName ?: tr("用户"),
                        style = MaterialTheme.typography.titleMedium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    if (online) {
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
        if (loading && messages.isEmpty()) {
            Box(Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
        } else {
            LazyColumn(
                Modifier.weight(1f).fillMaxWidth(),
                state = listState,
                contentPadding = PaddingValues(NekoSpace.md),
                verticalArrangement = Arrangement.spacedBy(8.dp)
            ) {
                items(messages, key = { it.id }) { message ->
                    MessageBubble(vm, message)
                }
            }
        }
        Row(
            Modifier.fillMaxWidth().imePadding().padding(horizontal = NekoSpace.sm, vertical = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = { vm.socialVm.openShareComposer(player.current) }) {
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
            FilledIconButton(onClick = {
                val body = text.trim()
                if (body.isNotEmpty()) {
                    text = ""
                    vm.socialVm.sendText(body)
                }
            }) {
                Icon(Icons.AutoMirrored.Filled.Send, contentDescription = tr("发送"))
            }
        }
    }
}

@Composable
private fun MessageBubble(vm: PlayerViewModel, message: SocialMessage) {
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
                                onClick = { vm.playSharedSong(song.toSong(), 0) },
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
                modifier = Modifier.clickable { vm.socialVm.deleteMessage(message.id) }
            )
        }
    }
}

@Composable
private fun FeedTab(vm: PlayerViewModel, state: SocialUiState, current: Song?) {
    if (state.feedLoading && state.feed.isEmpty() && state.listening.isEmpty()) {
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
        return
    }
    if (state.feed.isEmpty() && state.listening.isEmpty()) {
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
            item(key = "listening") { ListeningStrip(vm, state.listening) }
        }
        items(state.feed, key = { it.id }) { item ->
            val share = item.share
            if (item.type == "share" && share != null) FeedCard(vm, share) else ActivityCard(vm, item)
        }
    }
}

/** 关注的人正在听的歌，点一下一起听。 */
@Composable
private fun ListeningStrip(vm: PlayerViewModel, entries: List<SocialListening>) {
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        Text(tr("正在听"), style = MaterialTheme.typography.titleSmall)
        androidx.compose.foundation.lazy.LazyRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            items(entries, key = { it.user?.id.orEmpty() }) { entry -> ListeningCard(vm, entry, Modifier.width(220.dp)) }
        }
    }
}

@Composable
private fun ListeningCard(vm: PlayerViewModel, entry: SocialListening, modifier: Modifier = Modifier) {
    val song = entry.song ?: return
    Surface(
        modifier,
        shape = RoundedCornerShape(NekoRadius.card),
        color = MaterialTheme.colorScheme.surfaceContainerHigh
    ) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(
                Modifier.clickable { entry.user?.id?.let(vm.socialVm::loadProfile) },
                verticalAlignment = Alignment.CenterVertically
            ) {
                Avatar(entry.user, 24.dp)
                Spacer(Modifier.width(6.dp))
                Text(
                    entry.user?.displayName ?: tr("用户"),
                    style = MaterialTheme.typography.labelLarge,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            SongLine(song)
            FilledTonalButton(onClick = { vm.socialVm.listenTogether(entry) }, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Filled.Headphones, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text(tr("一起听"))
            }
        }
    }
}

/** 收藏或评论了一首歌。 */
@Composable
private fun ActivityCard(vm: PlayerViewModel, item: SocialFeedItem) {
    val song = item.song ?: return
    Surface(
        Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(NekoRadius.card),
        color = MaterialTheme.colorScheme.surfaceContainerLow
    ) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
                Modifier.clickable { item.user?.id?.let(vm.socialVm::loadProfile) },
                verticalAlignment = Alignment.CenterVertically
            ) {
                Avatar(item.user, 32.dp)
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
            Row(verticalAlignment = Alignment.CenterVertically) {
                SongLine(song, Modifier.weight(1f))
                TextButton(onClick = { vm.socialVm.play(song) }) { Text(tr("播放")) }
            }
        }
    }
}

internal fun activityVerb(type: String): String = when (type) {
    "favorite" -> tr("收藏了")
    "comment" -> tr("评论了")
    else -> tr("分享了")
}

@Composable
private fun SongLine(song: SocialSong, modifier: Modifier = Modifier, detail: String? = null) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        Artwork(song.pc, size = 44.dp, thumbnail = 120)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(
                song.nm.ifBlank { tr("未知歌曲") },
                style = MaterialTheme.typography.titleSmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                listOfNotNull(song.ar.ifBlank { tr("未知歌手") }, detail).joinToString(" · "),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

@Composable
private fun FeedCard(vm: PlayerViewModel, share: SocialShare) {
    val context = LocalContext.current
    Surface(
        Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(NekoRadius.card),
        color = MaterialTheme.colorScheme.surfaceContainerLow
    ) {
        Column(Modifier.padding(12.dp)) {
            Row(
                Modifier.clickable { share.sharer?.id?.let(vm.socialVm::loadProfile) },
                verticalAlignment = Alignment.CenterVertically
            ) {
                Avatar(share.sharer, 32.dp)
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
                    vm.playSharedSong(share.song.toSong(), share.progress?.positionMs ?: 0)
                }) { Text(tr("播放")) }
                TextButton(onClick = {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("$SOCIAL_BASE/s/${share.token}")))
                }) { Text(tr("查看分享")) }
            }
        }
    }
}

@Composable
private fun DiscoverTab(vm: PlayerViewModel, state: SocialUiState) {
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
                shape = RoundedCornerShape(NekoRadius.card)
            )
            Spacer(Modifier.width(NekoSpace.sm))
            Button(onClick = { vm.socialVm.search(query) }, enabled = !state.searching) {
                Text(tr("搜索"))
            }
        }
        if (state.searching) LinearProgressIndicator(Modifier.fillMaxWidth())
        if (state.searchResults.isEmpty()) {
            EmptyState(
                Icons.Filled.Search,
                tr("发现用户"),
                description = tr("输入至少 2 个字符，找到朋友后可以关注或私信。")
            )
        } else {
            LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
                items(state.searchResults, key = { it.id }) { profile ->
                    Row(
                        Modifier.fillMaxWidth().clickable { vm.socialVm.loadProfile(profile.id) }
                            .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Avatar(profile, 44.dp)
                        Spacer(Modifier.width(NekoSpace.md))
                        Column(Modifier.weight(1f)) {
                            Text(profile.displayName, style = MaterialTheme.typography.titleSmall)
                            Text(
                                profile.bio.ifBlank { "@${profile.username}" },
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis
                            )
                        }
                        if (profile.isSelf) {
                            Text(tr("这是你"), style = MaterialTheme.typography.labelSmall)
                        } else {
                            if (profile.isFollowing) {
                                OutlinedButton(
                                    onClick = { vm.socialVm.toggleFollow(profile) },
                                    colors = NekoDefaults.outlinedButtonColors()
                                ) { Text(tr("已关注")) }
                            } else {
                                Button(onClick = { vm.socialVm.toggleFollow(profile) }) { Text(tr("关注")) }
                            }
                        }
                    }
                }
            }
        }
    }
}

/** 用户主页：资料、正在听、最近在听、听得最多、动态；自己的主页还能改公开范围。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ProfileSheet(vm: PlayerViewModel, state: SocialUiState) {
    var blockConfirm by remember { mutableStateOf(false) }
    NekoBottomSheet(onDismissRequest = { vm.socialVm.closeProfile() }) {
        val profile = state.profile
        if (state.profileLoading && profile == null) {
            Box(Modifier.fillMaxWidth().padding(40.dp), contentAlignment = Alignment.Center) {
                CircularProgressIndicator()
            }
            return@NekoBottomSheet
        }
        if (profile == null) return@NekoBottomSheet
        ProfileContent(vm, state, profile) { blockConfirm = true }
    }
    if (blockConfirm) {
        val profile = state.profile ?: return
        NekoAlertDialog(
            onDismissRequest = { blockConfirm = false },
            title = { Text(if (profile.blocked) tr("取消拉黑？") else tr("拉黑该用户？")) },
            text = { Text(if (profile.blocked) tr("取消后可以重新关注和私信。") else tr("拉黑后双方无法私信或关注。")) },
            confirmButton = {
                TextButton(onClick = {
                    blockConfirm = false
                    vm.socialVm.toggleBlock(profile)
                }) { Text(tr("确定")) }
            },
            dismissButton = { TextButton(onClick = { blockConfirm = false }) { Text(tr("取消")) } }
        )
    }
}

@Composable
private fun ProfileContent(vm: PlayerViewModel, state: SocialUiState, profile: SocialProfile, onBlock: () -> Unit) {
    LazyColumn(
        Modifier.fillMaxWidth(),
        contentPadding = PaddingValues(start = NekoSpace.xl, end = NekoSpace.xl, bottom = NekoSpace.xl),
        verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)
    ) {
        item(key = "head") { ProfileHeader(vm, profile, state, onBlock) }
        profile.listening?.let { entry ->
            item(key = "now") {
                SectionTitle(tr("正在听"))
                if (profile.isSelf) {
                    entry.song?.let { SongLine(it, detail = entry.platform.ifBlank { null }) }
                } else {
                    ListeningCard(vm, entry.copy(user = entry.user ?: profile), Modifier.fillMaxWidth())
                }
            }
        }
        if (profile.listeningHidden) {
            item(key = "hidden") { HiddenNote(tr("对方没有向你公开听歌记录")) }
        } else {
            playSection(vm, "recent", tr("最近在听"), profile.recentSongs.take(5)) { shortTime(it.lastAt) }
            playSection(vm, "top", tr("听得最多"), profile.topSongs.take(5)) { tr("{count} 次", "count" to it.count) }
            if (profile.recentSongs.isEmpty() && profile.listening == null) {
                item(key = "noplays") { HiddenNote(tr("还没有听歌记录")) }
            }
        }
        if (!profile.activityHidden && profile.activities.isNotEmpty()) {
            item(key = "acts") { SectionTitle(tr("动态")) }
            items(profile.activities.take(10), key = { "a" + it.id }) { act ->
                val song = act.song ?: act.share?.song ?: return@items
                Row(verticalAlignment = Alignment.CenterVertically) {
                    SongLine(song, Modifier.weight(1f), detail = activityVerb(act.type) + " · " + shortTime(act.createdAt))
                    TextButton(onClick = { vm.socialVm.play(song) }) { Text(tr("播放")) }
                }
                if (act.text.isNotBlank()) {
                    Text(
                        act.text,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                        modifier = Modifier.padding(start = 54.dp),
                        maxLines = 3,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
        if (profile.isSelf) item(key = "privacy") { PrivacySettings(vm, state.preferences) }
    }
}

@Composable
private fun ProfileHeader(vm: PlayerViewModel, profile: SocialProfile, state: SocialUiState, onBlock: () -> Unit) {
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        Avatar(profile, 76.dp)
        Spacer(Modifier.height(NekoSpace.md))
        Text(profile.displayName, style = MaterialTheme.typography.headlineSmall)
        Text(
            listOfNotNull(
                "@${profile.username}",
                when {
                    profile.isFollowing && profile.followsYou -> tr("互相关注")
                    profile.followsYou -> tr("关注了你")
                    else -> null
                }
            ).joinToString(" · "),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        if (profile.bio.isNotBlank()) {
            Spacer(Modifier.height(NekoSpace.sm))
            Text(profile.bio, style = MaterialTheme.typography.bodyMedium)
        }
        Spacer(Modifier.height(NekoSpace.md))
        Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.xl)) {
            Text(tr("{count} 粉丝", "count" to profile.followers), style = MaterialTheme.typography.labelLarge)
            Text(tr("{count} 关注", "count" to profile.following), style = MaterialTheme.typography.labelLarge)
        }
        Spacer(Modifier.height(NekoSpace.lg))
        if (!profile.isSelf) {
            Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Button(onClick = { vm.socialVm.toggleFollow(profile) }) {
                    Text(if (profile.isFollowing) tr("已关注") else tr("关注"))
                }
                OutlinedButton(onClick = {
                    vm.socialVm.closeProfile()
                    vm.socialVm.openChat(profile.id)
                }) { Text(tr("私信")) }
                OutlinedButton(onClick = onBlock) {
                    Text(if (profile.blocked) tr("取消拉黑") else tr("拉黑"))
                }
            }
        }
    }
}

private fun androidx.compose.foundation.lazy.LazyListScope.playSection(
    vm: PlayerViewModel,
    key: String,
    title: String,
    plays: List<top.nekoh2o.player.data.social.SocialPlay>,
    detail: (top.nekoh2o.player.data.social.SocialPlay) -> String
) {
    if (plays.isEmpty()) return
    item(key = key) { SectionTitle(title) }
    items(plays, key = { key + (it.song?.let { s -> s.source + s.id + s.hash + s.providerMediaId } ?: "") + it.lastAt }) { play ->
        val song = play.song ?: return@items
        Row(verticalAlignment = Alignment.CenterVertically) {
            SongLine(song, Modifier.weight(1f), detail = detail(play))
            TextButton(onClick = { vm.socialVm.play(song) }) { Text(tr("播放")) }
        }
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(text, style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(top = NekoSpace.md))
}

@Composable
private fun HiddenNote(text: String) {
    Text(
        text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = Modifier.padding(top = NekoSpace.md)
    )
}

/** 自己主页底部：私信、听歌记录、动态分别给谁看。 */
@Composable
private fun PrivacySettings(vm: PlayerViewModel, prefs: SocialPreferences) {
    LaunchedEffect(Unit) { vm.socialVm.loadPreferences() }
    Column(Modifier.fillMaxWidth().padding(top = NekoSpace.lg), verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        Text(tr("隐私"), style = MaterialTheme.typography.titleMedium)
        ChoiceRow(
            tr("私信接收范围"),
            listOf("everyone" to tr("所有人"), "following" to tr("我关注的人")),
            prefs.dmPolicy
        ) { vm.socialVm.savePreferences(prefs.copy(dmPolicy = it)) }
        ChoiceRow(tr("正在听和听歌记录给谁看"), visibilityChoices(), prefs.listening) {
            vm.socialVm.savePreferences(prefs.copy(listening = it))
        }
        ChoiceRow(tr("收藏和评论动态给谁看"), visibilityChoices(), prefs.activity) {
            vm.socialVm.savePreferences(prefs.copy(activity = it))
        }
    }
}

internal fun visibilityChoices() = listOf(
    SocialVisibility.NONE to tr("仅自己"),
    SocialVisibility.MUTUAL to tr("互相关注"),
    SocialVisibility.FOLLOWERS to tr("关注我的人"),
    SocialVisibility.EVERYONE to tr("所有人")
)

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ChoiceRow(title: String, choices: List<Pair<String, String>>, selected: String, onSelect: (String) -> Unit) {
    Column {
        Text(title, style = MaterialTheme.typography.bodyMedium)
        FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            choices.forEach { (value, label) ->
                FilterChip(selected = selected == value, onClick = { onSelect(value) }, label = { Text(label) })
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

// ==================== 通用小组件 ====================

@Composable
private fun Avatar(profile: SocialProfile?, size: androidx.compose.ui.unit.Dp) {
    if (profile?.avatar.isNullOrBlank()) {
        Box(
            Modifier.size(size).clip(CircleShape)
                .background(MaterialTheme.colorScheme.surfaceContainerHighest),
            contentAlignment = Alignment.Center
        ) {
            Icon(Icons.Filled.Person, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    } else {
        AsyncImage(
            model = profile?.avatar,
            contentDescription = null,
            modifier = Modifier.size(size).clip(CircleShape)
        )
    }
}

private fun preview(message: SocialMessage?): String = when {
    message == null -> tr("开始聊天")
    message.deleted -> tr("[消息已撤回]")
    message.kind == "song" -> tr("[歌曲] {title}", "title" to (message.song?.nm ?: tr("分享")))
    message.text.isNotBlank() -> message.text
    else -> tr("[消息]")
}

private fun shortTime(timestamp: Long): String {
    if (timestamp <= 0) return ""
    val date = Date(timestamp)
    val now = Date()
    val sameDay = SimpleDateFormat("yyyyMMdd", Locale.getDefault()).format(date) ==
        SimpleDateFormat("yyyyMMdd", Locale.getDefault()).format(now)
    return SimpleDateFormat(if (sameDay) "HH:mm" else "MM/dd HH:mm", Locale.getDefault()).format(date)
}
