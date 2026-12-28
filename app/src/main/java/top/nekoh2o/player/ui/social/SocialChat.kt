package top.nekoh2o.player.ui.social

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.automirrored.outlined.Reply
import androidx.compose.material.icons.automirrored.outlined.Undo
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.LifecycleResumeEffect
import coil.compose.AsyncImage
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.model.Playlist
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.social.SocialConversation
import top.nekoh2o.player.data.social.SocialMessage
import top.nekoh2o.player.data.social.SocialQuote
import top.nekoh2o.player.data.social.SocialSong
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.NekoBottomSheet
import top.nekoh2o.player.ui.components.NekoDropdownMenu
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

@Composable
internal fun ChatScreen(
    social: SocialViewModel,
    state: SocialUiState,
    conversation: SocialConversation,
    current: Song?,
    playlists: List<Playlist>
) {
    val messages = state.messages
    val error = state.chatError
    val listState = rememberLazyListState()
    val scope = rememberCoroutineScope()

    // 看得见的时候收到的消息才算看过
    LifecycleResumeEffect(social) {
        social.setChatShown(true)
        onPauseOrDispose { social.setChatShown(false) }
    }

    // 往上翻看以前的消息时不往下拽；本来就在底部，或者是自己刚发的，才跟到最新一条
    var shown by remember(conversation.id) { mutableIntStateOf(0) }
    LaunchedEffect(messages.size) {
        val newest = messages.lastOrNull() ?: return@LaunchedEffect
        val bottom = listState.layoutInfo.visibleItemsInfo.lastOrNull()?.index ?: 0
        if (shown == 0) listState.scrollToItem(messages.lastIndex)
        else if (newest.owned || bottom >= shown - 2) listState.animateScrollToItem(messages.lastIndex)
        shown = messages.size
    }

    BackHandler(onBack = social::closeChat)

    Column(Modifier.fillMaxSize()) {
        ChatHeader(social, state, conversation)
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
                    MessageBubble(social, message) { quoted ->
                        // 太早的还没读进来，找不到就不动
                        val index = messages.indexOfFirst { it.id == quoted }
                        if (index >= 0) scope.launch { listState.animateScrollToItem(index) }
                    }
                }
            }
        }
        ChatInput(social, state, conversation, current, playlists)
    }
}

@Composable
private fun ChatHeader(social: SocialViewModel, state: SocialUiState, conversation: SocialConversation) {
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
}

/** 输入框和上面的引用、图片，左边的「+」能发图片、歌单和正在放的歌。 */
@Composable
private fun ChatInput(
    social: SocialViewModel,
    state: SocialUiState,
    conversation: SocialConversation,
    current: Song?,
    playlists: List<Playlist>
) {
    var text by rememberSaveable(conversation.id) { mutableStateOf("") }
    var sending by remember(conversation.id) { mutableStateOf(false) }
    var adding by remember { mutableStateOf(false) }
    var choosingPlaylist by remember { mutableStateOf(false) }
    val pick = rememberPicturePicker(social.chatPictures::add)
    val pictures = state.chatPictures
    Column(Modifier.fillMaxWidth().imePadding()) {
        state.quoting?.let { quoted ->
            val quote = SocialQuote.of(quoted)
            ReplyingBar(
                tr("引用 {name}", "name" to quote.name.ifBlank { tr("用户") }), quote.summary(), tr("不引用了")
            ) { social.quote(null) }
        }
        PictureStrip(pictures, social.chatPictures, Modifier.padding(start = NekoSpace.md, end = NekoSpace.md, top = NekoSpace.sm), !sending)
        Row(
            Modifier.fillMaxWidth().padding(horizontal = NekoSpace.sm, vertical = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box {
                IconButton(onClick = { adding = true }) { Icon(Icons.Filled.Add, contentDescription = tr("发图片、歌单或歌曲")) }
                NekoDropdownMenu(adding, { adding = false }) {
                    MenuLine(tr("发图片"), Icons.Outlined.Image) { adding = false; pick() }
                    MenuLine(tr("发歌单"), Icons.AutoMirrored.Filled.QueueMusic) { adding = false; choosingPlaylist = true }
                    MenuLine(tr("分享当前歌曲"), Icons.Filled.MusicNote) { adding = false; social.openShareComposer(current) }
                }
            }
            OutlinedTextField(
                value = text,
                onValueChange = { text = it.take(2000) },
                modifier = Modifier.weight(1f),
                placeholder = { Text(if (pictures.isEmpty()) tr("输入消息…") else tr("给图片配句话（可选）")) },
                maxLines = 4,
                shape = RoundedCornerShape(NekoRadius.card)
            )
            Spacer(Modifier.width(NekoSpace.xs))
            FilledIconButton(enabled = !sending && (text.isNotBlank() || pictures.isNotEmpty()), onClick = {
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
    if (choosingPlaylist) PlaylistChooser(playlists, { choosingPlaylist = false }) {
        choosingPlaylist = false
        social.sendPlaylist(it)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PlaylistChooser(playlists: List<Playlist>, onDismiss: () -> Unit, onChoose: (Playlist) -> Unit) {
    NekoBottomSheet(onDismissRequest = onDismiss) {
        Text(
            tr("发哪个歌单？"),
            style = MaterialTheme.typography.titleLarge,
            modifier = Modifier.padding(horizontal = NekoSpace.xl).padding(bottom = NekoSpace.sm)
        )
        if (playlists.isEmpty()) return@NekoBottomSheet EmptyState(Icons.AutoMirrored.Filled.QueueMusic, tr("还没有歌单"))
        LazyColumn(Modifier.fillMaxWidth(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
            items(playlists, key = { it.id }) { playlist ->
                Row(
                    Modifier.fillMaxWidth().clickable { onChoose(playlist) }
                        .padding(horizontal = NekoSpace.xl, vertical = NekoSpace.sm),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Artwork(
                        playlist.songs.firstNotNullOfOrNull { song -> song.pc?.takeIf { it.isNotBlank() } },
                        size = 44.dp, thumbnail = 120, placeholder = Icons.AutoMirrored.Filled.QueueMusic
                    )
                    Spacer(Modifier.width(NekoSpace.md))
                    Column {
                        Text(playlist.name, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        Text(
                            tr("{count} 首歌曲", "count" to playlist.songs.size + playlist.foreignSongs.size),
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    }
                }
            }
        }
    }
}

/** 一条消息，长按能引用、复制、撤回或举报。[onQuote] 是点了引用的那条。 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun MessageBubble(social: SocialViewModel, message: SocialMessage, onQuote: (id: String) -> Unit = {}) {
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
    var menu by remember { mutableStateOf(false) }
    val openMenu = { menu = true }
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth(), horizontalAlignment = if (message.owned) Alignment.End else Alignment.Start) {
        Box {
            CompositionLocalProvider(LocalContentColor provides if (message.owned) colors.onPrimary else colors.onSurface) {
                Column(
                    Modifier.widthIn(max = 300.dp).clip(RoundedCornerShape(14.dp))
                        .background(if (message.owned) colors.primary.copy(alpha = 0.92f) else colors.surfaceContainerHigh)
                        .combinedClickable(onLongClickLabel = tr("更多"), onLongClick = openMenu, onClick = {})
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)
                ) {
                    message.quote?.let { QuoteLine(it, openMenu) { onQuote(it.id) } }
                    MessageBody(social, message, openMenu)
                }
            }
            MessageMenu(social, message, menu) { menu = false }
        }
        Text(
            shortTime(message.createdAt),
            style = MaterialTheme.typography.labelSmall,
            color = colors.onSurfaceVariant
        )
    }
}

@Composable
private fun MessageMenu(social: SocialViewModel, message: SocialMessage, expanded: Boolean, onDismiss: () -> Unit) {
    val copy = rememberCopy()
    val text = message.words()
    NekoDropdownMenu(expanded, onDismiss) {
        MenuLine(tr("引用"), Icons.AutoMirrored.Outlined.Reply) { onDismiss(); social.quote(message) }
        if (text.isNotBlank()) MenuLine(tr("复制"), Icons.Outlined.ContentCopy) { onDismiss(); copy(text) }
        if (message.owned) MenuLine(tr("撤回"), Icons.AutoMirrored.Outlined.Undo) { onDismiss(); social.deleteMessage(message.id) }
        else MenuLine(tr("举报"), Icons.Outlined.Flag) { onDismiss(); social.community.openReport("m" + message.id) }
    }
}

/** 对方亲手写的字，不含给旧版看的替代文字。 */
private fun SocialMessage.words(): String = if (attachment != null) attachment.caption else text

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun QuoteLine(quote: SocialQuote, onLongClick: () -> Unit, onClick: () -> Unit) {
    val color = LocalContentColor.current
    Column(
        Modifier.clip(RoundedCornerShape(NekoRadius.cover)).background(color.copy(alpha = 0.12f))
            .combinedClickable(onClickLabel = tr("看引用的消息"), onLongClick = onLongClick, onClick = onClick)
            .padding(horizontal = NekoSpace.sm, vertical = NekoSpace.xs)
    ) {
        if (quote.name.isNotBlank()) {
            Text(quote.name, style = MaterialTheme.typography.labelMedium, maxLines = 1, overflow = TextOverflow.Ellipsis)
        }
        Text(
            quote.summary(),
            style = MaterialTheme.typography.bodySmall,
            color = color.copy(alpha = 0.8f),
            maxLines = 2,
            overflow = TextOverflow.Ellipsis
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun MessageBody(social: SocialViewModel, message: SocialMessage, onLongClick: () -> Unit) {
    val attachment = message.attachment
    val song = message.song.takeIf { message.kind == "song" }
    val playlist = attachment?.playlist
    if (song != null) SongInMessage(social, message, song)
    if (attachment != null) SocialPictureGrid(attachment.images, onLongClick)
    if (playlist != null) {
        PlaylistLine(
            playlist, detail = tr("{count} 首歌曲", "count" to playlist.count),
            detailColor = LocalContentColor.current.copy(alpha = 0.8f), onLongClick = onLongClick
        ) { social.openPlaylist(message) }
    }
    val words = message.words()
    // 认不出的附件（以后的新种类）至少显示服务器给旧版准备的那句话
    val shown = if (attachment != null && words.isBlank() && attachment.images.isEmpty() && playlist == null) message.text else words
    if (shown.isNotBlank() || (song == null && attachment == null)) {
        Text(shown.ifBlank { " " }, style = MaterialTheme.typography.bodyMedium)
    }
}

@Composable
private fun SongInMessage(social: SocialViewModel, message: SocialMessage, song: SocialSong) {
    val context = LocalContext.current
    val action = if (message.owned) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.primary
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
            Text(song.ar, style = MaterialTheme.typography.labelSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Row {
                TextButton(
                    onClick = { social.play(song) },
                    colors = ButtonDefaults.textButtonColors(contentColor = action)
                ) { Text(tr("播放")) }
                message.shareToken?.takeIf { it.isNotBlank() }?.let { token ->
                    TextButton(
                        onClick = { openSharePage(context, token) },
                        colors = ButtonDefaults.textButtonColors(contentColor = action)
                    ) { Text(tr("查看")) }
                }
            }
        }
    }
}
