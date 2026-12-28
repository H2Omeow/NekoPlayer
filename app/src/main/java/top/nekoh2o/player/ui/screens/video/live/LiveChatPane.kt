package top.nekoh2o.player.ui.screens.video.live

import androidx.compose.foundation.background
import androidx.compose.foundation.interaction.collectIsDraggedAsState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.KeyboardArrowDown
import androidx.compose.material.icons.outlined.ThumbUp
import androidx.compose.material.icons.outlined.Visibility
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.FilledTonalButton
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.LiveEvent
import top.nekoh2o.player.data.bilibili.LiveStatus
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.screens.video.Avatar
import top.nekoh2o.player.ui.screens.video.biliImage
import top.nekoh2o.player.ui.screens.video.formatCount
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 聊天：置顶的醒目留言、消息列表、输入框。 */
@Composable
internal fun LiveChatPane(
    session: LiveSession, loggedIn: Boolean, onLogin: () -> Unit, modifier: Modifier = Modifier
) {
    val log = session.chat
    val scope = rememberCoroutineScope()
    val list = rememberLazyListState()
    val showActivity = LivePrefs.showActivity
    val lines = remember(log.lines, showActivity) {
        if (showActivity) log.lines else log.lines.filter { it.event !is LiveEvent.Gift && it.event !is LiveEvent.Guard }
    }
    // 手指往上翻就停住，翻回底部再跟着走
    val dragged by list.interactionSource.collectIsDraggedAsState()
    LaunchedEffect(dragged, list.isScrollInProgress) {
        if (dragged) log.following = false
        else if (!list.isScrollInProgress && !list.canScrollForward) log.following = true
    }
    LaunchedEffect(lines, log.following) {
        if (log.following && lines.isNotEmpty()) list.scrollToItem(lines.lastIndex)
    }
    LaunchedEffect(log) { while (true) { log.unpinExpired(System.currentTimeMillis() / 1000); delay(5_000) } }

    Column(modifier.fillMaxWidth().imePadding()) {
        if (log.pinned.isNotEmpty()) LazyRow(
            contentPadding = PaddingValues(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
            horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)
        ) { items(log.pinned, key = { it.id }) { SuperChatCard(it, Modifier.widthIn(max = 260.dp), brief = true) } }
        Box(Modifier.weight(1f).fillMaxWidth()) {
            LazyColumn(
                Modifier.fillMaxSize(), list,
                contentPadding = PaddingValues(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
                verticalArrangement = Arrangement.spacedBy(6.dp)
            ) { items(lines, key = { it.id }, contentType = { it.event::class }) { ChatLine(it.event) } }
            if (lines.isEmpty()) Text(
                when {
                    session.status == LiveStatus.OFFLINE -> tr("开播后可以在这里聊天")
                    session.chatConnected -> tr("还没有人说话")
                    else -> tr("正在进入聊天…")
                },
                style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.align(Alignment.Center)
            )
            if (!log.following && lines.isNotEmpty()) FilledTonalButton(
                onClick = { log.following = true }, modifier = Modifier.align(Alignment.BottomCenter).padding(bottom = NekoSpace.sm)
            ) {
                Icon(Icons.Filled.KeyboardArrowDown, null, Modifier.size(18.dp))
                Spacer(Modifier.width(NekoSpace.xs))
                Text(tr("看最新消息"))
            }
        }
        if (showActivity && log.entered.isNotEmpty()) Text(
            tr("{name} 进来了", "name" to log.entered), style = MaterialTheme.typography.labelSmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.padding(horizontal = NekoSpace.lg, vertical = 2.dp)
        )
        InputBar(session, loggedIn, onLogin) { text, done ->
            scope.launch { done(attempt { session.send(text) }.exceptionOrNull()) }
        }
    }
}

@Composable
private fun ChatLine(event: LiveEvent) {
    val colors = MaterialTheme.colorScheme
    val small = MaterialTheme.typography.bodySmall
    when (event) {
        is LiveEvent.Danmaku -> {
            val name = buildAnnotatedString {
                withStyle(SpanStyle(color = if (event.admin) colors.primary else colors.onSurfaceVariant)) {
                    if (event.admin) append(tr("房管") + " ")
                    if (event.guardLevel in 1..3) append(guardName(event.guardLevel) + " ")
                    append(event.name)
                    append("：")
                }
                if (event.emote.isEmpty()) append(event.text)
            }
            if (event.emote.isEmpty()) Text(name, style = MaterialTheme.typography.bodyMedium, color = colors.onSurface)
            else Row(verticalAlignment = Alignment.CenterVertically) {
                Text(name, style = MaterialTheme.typography.bodyMedium)
                biliImage(event.emote, Modifier.size(44.dp), ContentScale.Fit)
            }
        }
        is LiveEvent.SuperChat -> SuperChatCard(event, Modifier.fillMaxWidth())
        is LiveEvent.Gift -> Text(
            tr("{name} 送出 {gift} × {count}", "name" to event.name, "gift" to event.gift, "count" to event.count), style = small, color = colors.onSurfaceVariant
        )
        is LiveEvent.Guard -> Text(tr("{name} 开通了 {gift}", "name" to event.name, "gift" to event.gift), style = small, color = colors.primary)
        is LiveEvent.Notice -> Text(event.text, style = small, color = colors.error)
        else -> Unit
    }
}

@Composable
private fun SuperChatCard(chat: LiveEvent.SuperChat, modifier: Modifier, brief: Boolean = false) {
    val colors = MaterialTheme.colorScheme
    Column(
        modifier.clip(RoundedCornerShape(NekoRadius.control)).background(colors.primaryContainer).padding(horizontal = NekoSpace.md, vertical = NekoSpace.sm)
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Avatar(chat.face, 20.dp)
            Spacer(Modifier.width(NekoSpace.sm))
            Text(
                chat.name, style = MaterialTheme.typography.labelMedium, color = colors.onPrimaryContainer, maxLines = 1,
                overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f, fill = false)
            )
            Spacer(Modifier.width(NekoSpace.sm))
            Text("¥${chat.price}", style = MaterialTheme.typography.labelMedium, fontWeight = FontWeight.SemiBold, color = colors.onPrimaryContainer)
        }
        Text(
            chat.text, style = MaterialTheme.typography.bodySmall, color = colors.onPrimaryContainer,
            maxLines = if (brief) 1 else 6, overflow = TextOverflow.Ellipsis
        )
    }
}

@Composable
private fun InputBar(session: LiveSession, loggedIn: Boolean, onLogin: () -> Unit, onSend: (String, (Throwable?) -> Unit) -> Unit) {
    val context = LocalContext.current
    val colors = MaterialTheme.colorScheme
    var text by rememberSaveable { mutableStateOf("") }
    var sending by remember { mutableStateOf(false) }
    val limit = session.danmakuLength
    fun send() {
        val content = text.trim()
        if (content.isEmpty() || sending) return
        if (!loggedIn) { onLogin(); return }
        sending = true
        onSend(content) { failure ->
            sending = false
            // 没发出去就把内容留着，不用重打
            if (failure == null) text = "" else toast(context, liveActionError(tr("发送"), failure))
        }
    }
    Row(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.sm, vertical = NekoSpace.xs), verticalAlignment = Alignment.CenterVertically) {
        IconButton(onClick = { LivePrefs.setActivity(!LivePrefs.showActivity) }) {
            Icon(
                if (LivePrefs.showActivity) Icons.Outlined.Visibility else Icons.Outlined.VisibilityOff,
                if (LivePrefs.showActivity) tr("隐藏进场和礼物") else tr("显示进场和礼物"), tint = colors.onSurfaceVariant
            )
        }
        Row(
            Modifier.weight(1f).heightIn(min = 40.dp).clip(RoundedCornerShape(20.dp)).background(colors.surfaceContainerHighest)
                .padding(horizontal = 14.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(Modifier.weight(1f)) {
                if (text.isEmpty()) Text(
                    if (loggedIn) tr("发条弹幕") else tr("登录后可以发弹幕"), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant
                )
                BasicTextField(
                    value = text,
                    onValueChange = { next -> text = next.replace('\n', ' ').take(limit) },
                    textStyle = MaterialTheme.typography.bodySmall.copy(color = colors.onSurface),
                    singleLine = true,
                    cursorBrush = SolidColor(colors.primary),
                    keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                    keyboardActions = KeyboardActions(onSend = { send() }),
                    modifier = Modifier.fillMaxWidth()
                )
            }
            if (text.length >= limit - 5) Text(
                "${text.length}/$limit", style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant
            )
        }
        IconButton(onClick = ::send, enabled = text.isNotBlank() && !sending) { Icon(Icons.AutoMirrored.Filled.Send, tr("发送")) }
        Row(verticalAlignment = Alignment.CenterVertically) {
            IconButton(onClick = {
                if (!loggedIn) onLogin() else session.like { toast(context, liveActionError(tr("点赞"), it)) }
            }) { Icon(Icons.Outlined.ThumbUp, tr("点赞"), tint = colors.onSurfaceVariant) }
            if (session.likes > 0) Text(
                formatCount(session.likes), style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant, modifier = Modifier.padding(end = NekoSpace.xs)
            )
        }
    }
}
