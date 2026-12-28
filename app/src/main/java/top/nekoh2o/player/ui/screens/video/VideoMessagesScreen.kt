package top.nekoh2o.player.ui.screens.video

import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.PushPin
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.NotificationsOff
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.repeatOnLifecycle
import top.nekoh2o.player.data.bilibili.BiliPicture
import top.nekoh2o.player.data.bilibili.BiliSession
import top.nekoh2o.player.data.bilibili.ChatContent
import top.nekoh2o.player.data.bilibili.ChatMessage
import top.nekoh2o.player.data.bilibili.MessageSession
import top.nekoh2o.player.data.bilibili.messageWebPage
import top.nekoh2o.player.data.bilibili.summary
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoDropdownMenu
import top.nekoh2o.player.ui.components.readablePage
import top.nekoh2o.player.ui.social.shortTime
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 页面看得见时先做一次，再每隔 [every] 毫秒做一次。 */
@Composable
internal fun WhileVisible(key: Any, every: Long, first: suspend () -> Unit, action: suspend () -> Unit) {
    val owner = LocalLifecycleOwner.current
    LaunchedEffect(key, owner) {
        owner.repeatOnLifecycle(Lifecycle.State.RESUMED) {
            first()
            pollEvery(every, action)
        }
    }
}

// ==================== 会话列表 ====================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun VideoMessagesScreen(state: MessageListState, loggedIn: Boolean, onBack: () -> Unit, onLogin: () -> Unit, onOpen: (MessageSession) -> Unit) {
    val context = LocalContext.current
    val complain = { error: Throwable -> Toast.makeText(context, biliError(error), Toast.LENGTH_SHORT).show() }
    if (loggedIn) WhileVisible(state, SESSIONS_POLL_MS, { state.refresh() }, { state.refresh() })
    Column(Modifier.readablePage()) {
        DetailTopBar(tr("B 站私信"), onBack)
        if (!loggedIn) {
            VideoEmptyState(
                icon = Icons.Outlined.ChatBubbleOutline, title = tr("登录后查看私信"), message = tr("私信在你的 B 站账号里"),
                action = tr("去登录"), onAction = onLogin
            )
            return
        }
        val list = rememberLazyListState()
        LoadMoreNearEnd(list, onLoad = state::loadMore)
        PullToRefreshBox(isRefreshing = state.loading && state.loaded, onRefresh = state::refresh, modifier = Modifier.fillMaxSize()) {
            LazyColumn(Modifier.fillMaxSize(), list, contentPadding = PaddingValues(bottom = 120.dp)) {
                items(state.sessions, key = { "${it.type}-${it.peer}" }) { session ->
                    SessionRow(
                        session,
                        onClick = {
                            // 粉丝团的群聊玩法多，在网页上看
                            if (session.group) openWeb(context, messageWebPage(session)) else { state.opened(session); onOpen(session) }
                        },
                        onPin = { state.pin(session, complain) },
                        onMute = { state.mute(session, complain) }
                    )
                }
                item(key = "end") {
                    Box(Modifier.fillMaxWidth().padding(NekoSpace.xl), contentAlignment = Alignment.Center) {
                        val error = state.error
                        when {
                            error != null -> TextButton(onClick = state::retry) { Text(tr("加载失败，点击重试：{reason}", "reason" to error)) }
                            state.loading && !state.loaded || state.hasMore -> CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.5.dp)
                            state.loaded && state.sessions.isEmpty() -> Text(
                                tr("还没有私信"), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant
                            )
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SessionRow(session: MessageSession, onClick: () -> Unit, onPin: () -> Unit, onMute: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    var menu by remember { mutableStateOf(false) }
    Box {
        Row(
            Modifier.fillMaxWidth()
                .combinedClickable(onLongClickLabel = tr("更多"), onLongClick = { menu = true }, onClick = onClick)
                .background(if (session.pinned) colors.onSurface.copy(alpha = 0.04f) else androidx.compose.ui.graphics.Color.Transparent)
                .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Avatar(session.face, 48.dp)
            Spacer(Modifier.width(NekoSpace.md))
            Column(Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        session.name.ifBlank { tr("B 站用户") }, style = MaterialTheme.typography.titleSmall,
                        maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f)
                    )
                    if (session.pinned) Icon(Icons.Filled.PushPin, tr("置顶"), Modifier.padding(horizontal = 4.dp).size(13.dp), tint = colors.onSurfaceVariant)
                    Text(shortTime(session.time / 1000), style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant)
                }
                Spacer(Modifier.height(3.dp))
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        session.last?.summary().orEmpty().replace('\n', ' '), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant,
                        maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f)
                    )
                    if (session.muted) Icon(Icons.Outlined.NotificationsOff, tr("免打扰"), Modifier.padding(start = 6.dp).size(14.dp), tint = colors.onSurfaceVariant)
                    if (session.unread > 0) {
                        Spacer(Modifier.width(NekoSpace.sm))
                        UnreadBadge(session.unread, quiet = session.muted)
                    }
                }
            }
        }
        NekoDropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            DropdownMenuItem(text = { Text(if (session.pinned) tr("取消置顶") else tr("置顶")) }, onClick = { menu = false; onPin() })
            if (!session.group) DropdownMenuItem(text = { Text(if (session.muted) tr("取消免打扰") else tr("免打扰")) }, onClick = { menu = false; onMute() })
        }
    }
}

@Composable
internal fun UnreadBadge(count: Int, quiet: Boolean = false) = Badge(
    containerColor = if (quiet) MaterialTheme.colorScheme.outline else MaterialTheme.colorScheme.error
) { Text(if (count > 99) "99+" else count.toString()) }

// ==================== 聊天 ====================

@Composable
fun VideoChatScreen(state: ChatState, onBack: () -> Unit, onOpenUp: (Long) -> Unit, onOpenVideo: (String) -> Unit) {
    val context = LocalContext.current
    val account by BiliSession.account.collectAsState()
    val complain = { error: Throwable -> Toast.makeText(context, biliError(error), Toast.LENGTH_SHORT).show() }
    var viewing by remember { mutableStateOf<BiliPicture?>(null) }
    var recalling by remember { mutableStateOf<ChatMessage?>(null) }
    var menu by remember { mutableStateOf(false) }
    val list = rememberLazyListState()
    WhileVisible(state, CHAT_POLL_MS, { if (state.loaded) state.poll() else state.open() }, state::poll)
    // 列表是倒着排的：新消息在底部，停在底部时自动跟着，往上翻看以前的不会被拽下来
    LoadMoreNearEnd(list, enabled = state.loaded && state.error == null, onLoad = state::loadOlder)
    val newest = state.messages.lastOrNull()
    LaunchedEffect(newest?.key) {
        if (newest != null && (newest.sender == account.mid || list.firstVisibleItemIndex <= 1)) list.scrollToItem(0)
    }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        if (uri != null) state.sendPicture(uri, complain)
    }

    Column(Modifier.readablePage()) {
        DetailTopBar(state.session.name.ifBlank { tr("B 站用户") }, onBack) {
            Box {
                IconButton(onClick = { menu = true }) { Icon(Icons.Outlined.MoreVert, tr("更多")) }
                NekoDropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                    DropdownMenuItem(text = { Text(tr("查看主页")) }, onClick = { menu = false; onOpenUp(state.session.peer) })
                    DropdownMenuItem(text = { Text(tr("在网页里看")) }, onClick = { menu = false; openWeb(context, messageWebPage(state.session)) })
                }
            }
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
        Box(Modifier.weight(1f).fillMaxWidth()) {
            val error = state.error
            when {
                state.messages.isNotEmpty() -> LazyColumn(
                    Modifier.fillMaxSize(), list, contentPadding = PaddingValues(NekoSpace.md), reverseLayout = true,
                    verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)
                ) {
                    val shown = state.messages.asReversed()
                    itemsIndexed(shown, key = { _, message -> message.key.ifEmpty { "s${message.seq}" } }) { index, message ->
                        Column {
                            val earlier = shown.getOrNull(index + 1)
                            // 隔了五分钟以上才再写一次时间
                            if (earlier == null || message.time - earlier.time > 300) TimeLine(message.time)
                            Bubble(
                                message, mine = message.sender == account.mid, emotes = state.emotes,
                                onPicture = { viewing = it },
                                onCard = { card -> if (card.bvid.isNotEmpty()) onOpenVideo(card.bvid) else if (card.url.isNotEmpty()) openWeb(context, card.url) },
                                onWeb = { openWeb(context, messageWebPage(state.session)) },
                                onRecall = if (state.canRecall(message, account.mid)) { { recalling = message } } else null
                            )
                        }
                    }
                    if (state.hasMore || error != null) item(key = "older") {
                        Box(Modifier.fillMaxWidth().padding(NekoSpace.sm), contentAlignment = Alignment.Center) {
                            if (error != null) TextButton(onClick = state::loadOlder) { Text(tr("加载失败，点击重试")) }
                            else CircularProgressIndicator(Modifier.size(20.dp), strokeWidth = 2.dp)
                        }
                    }
                }
                error != null -> TextButton(onClick = state::open, modifier = Modifier.align(Alignment.Center)) {
                    Text(tr("加载失败，点击重试：{reason}", "reason" to error))
                }
                !state.loaded -> CircularProgressIndicator(Modifier.align(Alignment.Center))
                else -> Text(
                    tr("还没聊过，打个招呼吧"), Modifier.align(Alignment.Center),
                    style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
        Row(
            Modifier.fillMaxWidth().imePadding().padding(horizontal = NekoSpace.sm, vertical = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(
                enabled = !state.sending && state.loaded,
                onClick = { runCatching { picker.launch(arrayOf("image/*")) }.onFailure { complain(PictureProblem(tr("这台设备上没有能选图片的软件"))) } }
            ) { Icon(Icons.Outlined.Image, tr("发图片")) }
            OutlinedTextField(
                state.draft, { state.draft = it.take(2000) }, Modifier.weight(1f),
                placeholder = { Text(tr("输入消息…")) }, maxLines = 4, shape = RoundedCornerShape(NekoRadius.card)
            )
            Spacer(Modifier.width(NekoSpace.xs))
            FilledIconButton(enabled = !state.sending && state.loaded && state.draft.isNotBlank(), onClick = { state.sendText(complain) }) {
                if (state.sending) CircularProgressIndicator(Modifier.size(18.dp), strokeWidth = 2.dp)
                else Icon(Icons.AutoMirrored.Filled.Send, tr("发送"))
            }
        }
    }
    viewing?.let { PictureViewer(listOf(it), 0) { viewing = null } }
    recalling?.let { message ->
        NekoAlertDialog(
            onDismissRequest = { recalling = null },
            title = { Text(tr("撤回这条消息？")) },
            text = { Text(tr("对方会看到你撤回了一条消息。")) },
            confirmButton = { TextButton(onClick = { recalling = null; state.recall(message, complain) }) { Text(tr("撤回")) } },
            dismissButton = { TextButton(onClick = { recalling = null }) { Text(tr("取消")) } }
        )
    }
}

@Composable
private fun TimeLine(seconds: Long) = Text(
    shortTime(seconds * 1000), Modifier.fillMaxWidth().padding(vertical = NekoSpace.sm), textAlign = TextAlign.Center,
    style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant
)

@Composable
private fun TipLine(text: String) = Text(
    text, Modifier.fillMaxWidth().padding(horizontal = NekoSpace.xl), textAlign = TextAlign.Center,
    style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant
)

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun Bubble(
    message: ChatMessage, mine: Boolean, emotes: Map<String, String>,
    onPicture: (BiliPicture) -> Unit, onCard: (ChatContent.Card) -> Unit, onWeb: () -> Unit, onRecall: (() -> Unit)?
) {
    val content = message.content
    if (message.recalled) return TipLine(if (mine) tr("你撤回了一条消息") else tr("对方撤回了一条消息"))
    if (content is ChatContent.Tip) return TipLine(content.text)
    val colors = MaterialTheme.colorScheme
    val clipboard = LocalClipboardManager.current
    var menu by remember { mutableStateOf(false) }
    val copy = (content as? ChatContent.Text)?.text
    Column(Modifier.fillMaxWidth(), horizontalAlignment = if (mine) Alignment.End else Alignment.Start) {
        Box {
            val shape = RoundedCornerShape(14.dp)
            val tap: () -> Unit = when (content) {
                is ChatContent.Picture -> { { onPicture(content.picture) } }
                is ChatContent.Card -> { { onCard(content) } }
                ChatContent.Unknown -> onWeb
                else -> { {} }
            }
            Box(
                Modifier.widthIn(max = 300.dp).clip(shape)
                    .background(if (mine) colors.primary.copy(alpha = 0.92f) else colors.surfaceContainerHigh)
                    .combinedClickable(
                        role = Role.Button, onLongClickLabel = tr("更多"),
                        onLongClick = { if (copy != null || onRecall != null) menu = true }, onClick = tap
                    )
            ) {
                CompositionLocalProvider(LocalContentColor provides if (mine) colors.onPrimary else colors.onSurface) {
                    when (content) {
                        is ChatContent.Text -> EmoteText(content.text, emotes, Modifier.padding(horizontal = 12.dp, vertical = 9.dp))
                        is ChatContent.Picture -> ChatPicture(content.picture)
                        is ChatContent.Card -> ChatCard(content)
                        else -> Text(
                            tr("暂不支持的消息，点这里去网页看"), Modifier.padding(horizontal = 12.dp, vertical = 9.dp),
                            style = MaterialTheme.typography.bodyMedium
                        )
                    }
                }
            }
            NekoDropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
                if (copy != null) DropdownMenuItem(text = { Text(tr("复制")) }, onClick = { menu = false; clipboard.setText(AnnotatedString(copy)) })
                if (onRecall != null) DropdownMenuItem(text = { Text(tr("撤回")) }, onClick = { menu = false; onRecall() })
            }
        }
        if (message.auto) Text(tr("自动回复"), style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant, modifier = Modifier.padding(top = 2.dp))
    }
}

@Composable
private fun ChatPicture(picture: BiliPicture) {
    val ratio = if (picture.width > 0 && picture.height > 0) (picture.width / picture.height).coerceIn(0.5f, 2.2f) else 1f
    Box(Modifier.widthIn(max = if (ratio < 1f) 150.dp else 220.dp).fillMaxWidth().aspectRatio(ratio)) {
        biliImage(biliThumbnail(picture.url, 480), Modifier.fillMaxSize())
        if (isGif(picture.url)) DurationBadge(tr("动图"), Modifier.align(Alignment.BottomEnd).padding(4.dp))
    }
}

@Composable
private fun ChatCard(card: ChatContent.Card) = Column(Modifier.width(260.dp)) {
    if (card.cover.isNotEmpty()) biliImage(
        biliThumbnail(card.cover, 480), Modifier.fillMaxWidth().aspectRatio(16f / 9f).background(MaterialTheme.colorScheme.surfaceContainerHighest)
    )
    Column(Modifier.padding(horizontal = 12.dp, vertical = 9.dp), verticalArrangement = Arrangement.spacedBy(3.dp)) {
        if (card.title.isNotBlank()) Text(card.title, style = MaterialTheme.typography.titleSmall, maxLines = 3, overflow = TextOverflow.Ellipsis)
        if (card.text.isNotBlank()) Text(card.text, style = MaterialTheme.typography.bodySmall, maxLines = 12, overflow = TextOverflow.Ellipsis)
        val action = when {
            card.bvid.isNotEmpty() -> tr("看视频")
            card.url.isNotEmpty() -> card.action.ifBlank { tr("在网页里看") }
            else -> null
        }
        if (action != null) Text("$action ›", style = MaterialTheme.typography.labelMedium)
    }
}

/** 带表情的文字。 */
@Composable
private fun EmoteText(text: String, emotes: Map<String, String>, modifier: Modifier) {
    val tokens = remember(text, emotes) { commentTokens(text, emotes) }
    val inline = remember(tokens) {
        tokens.filterIsInstance<CommentToken.Emote>().associate { emote ->
            emote.name to InlineTextContent(Placeholder(1.6.em, 1.6.em, PlaceholderVerticalAlign.TextCenter)) { biliImage(emote.url, Modifier.fillMaxSize()) }
        }
    }
    Text(
        buildAnnotatedString {
            for (token in tokens) when (token) {
                is CommentToken.Plain -> append(token.text)
                is CommentToken.Time -> append(token.text)
                is CommentToken.Emote -> appendInlineContent(token.name, token.name)
            }
        },
        modifier, inlineContent = inline, style = MaterialTheme.typography.bodyMedium
    )
}
