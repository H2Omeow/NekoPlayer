package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.InlineTextContent
import androidx.compose.foundation.text.appendInlineContent
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Comment
import androidx.compose.material.icons.filled.ThumbUp
import androidx.compose.material.icons.outlined.ThumbUp
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.Placeholder
import androidx.compose.ui.text.PlaceholderVerticalAlign
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.em
import androidx.compose.ui.unit.sp
import top.nekoh2o.player.data.bilibili.BiliPicture
import top.nekoh2o.player.data.bilibili.CommentItem
import top.nekoh2o.player.data.bilibili.CommentSort
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 评论区里能做的事，由视频页提供。 */
class CommentActions(
    val onLike: (CommentItem) -> Unit,
    /** 写评论；回复时给出被回复的那条和它所在楼的楼主。 */
    val onCompose: (root: CommentItem?, target: CommentItem?) -> Unit,
    val onOpenUp: (Long) -> Unit,
    /** 点评论里的时间点。 */
    val onSeek: (Long) -> Unit,
    val onOpenPictures: (List<BiliPicture>, Int) -> Unit,
    val onReport: (CommentItem) -> Unit = {},
    /** 在本机不看这条。 */
    val onHide: (CommentItem) -> Unit = {},
    /** 本机不看的评论。 */
    val hidden: Set<Long> = emptySet()
)

// ==================== 正文 ====================

internal sealed interface CommentToken {
    data class Plain(val text: String) : CommentToken
    data class Emote(val name: String, val url: String) : CommentToken
    data class Time(val text: String, val ms: Long) : CommentToken
}

private val TokenPattern = Regex("""\[[^\[\]\s]{1,30}]|(?<!\d)(?<!\d[:：])(?:\d{1,2}[:：])?\d{1,2}[:：][0-5]\d(?![\d:：])""")

/** 把正文拆成文字、表情和时间点。认不出的方括号原样当文字。 */
internal fun commentTokens(text: String, emotes: Map<String, String>): List<CommentToken> {
    val out = mutableListOf<CommentToken>()
    var last = 0
    for (match in TokenPattern.findAll(text)) {
        val token = if (match.value.startsWith("[")) {
            CommentToken.Emote(match.value, emotes[match.value] ?: continue)
        } else {
            val parts = match.value.split(':', '：').map { it.toLong() }
            // 「1:75:20」这种不是时间
            if (parts.size == 3 && parts[1] > 59) continue
            CommentToken.Time(match.value, parts.fold(0L) { sum, part -> sum * 60 + part } * 1000)
        }
        if (match.range.first > last) out += CommentToken.Plain(text.substring(last, match.range.first))
        out += token
        last = match.range.last + 1
    }
    if (last < text.length) out += CommentToken.Plain(text.substring(last))
    return out
}

@Composable
private fun CommentText(
    comment: CommentItem, onSeek: (Long) -> Unit, prefix: AnnotatedString? = null, preview: Boolean = false,
    /** 点了有动图版的表情。 */
    onOpenEmote: ((String) -> Unit)? = null
) {
    val colors = MaterialTheme.colorScheme
    val tokens = remember(comment.content, comment.emotes) { commentTokens(comment.content, comment.emotes) }
    val seek by rememberUpdatedState(onSeek)
    val text = remember(tokens, prefix, colors.primary) {
        buildAnnotatedString {
            prefix?.let { append(it) }
            for (token in tokens) when (token) {
                is CommentToken.Plain -> append(token.text)
                is CommentToken.Emote -> appendInlineContent(token.name, token.name)
                is CommentToken.Time -> withLink(
                    LinkAnnotation.Clickable("seek", TextLinkStyles(SpanStyle(color = colors.primary))) { seek(token.ms) }
                ) { append(token.text) }
            }
        }
    }
    val openEmote by rememberUpdatedState(onOpenEmote)
    val inline = remember(tokens, onOpenEmote == null) {
        tokens.filterIsInstance<CommentToken.Emote>().associate { emote ->
            // 正文里的表情不动，点开才放动图：一页评论几十个表情一起动又晃眼又费电
            val animated = comment.animatedEmotes[emote.name].takeIf { onOpenEmote != null }
            emote.name to InlineTextContent(Placeholder(1.5.em, 1.5.em, PlaceholderVerticalAlign.TextCenter)) {
                biliImage(emote.url, Modifier.fillMaxSize().then(
                    if (animated == null) Modifier
                    else Modifier.clickable(onClickLabel = tr("查看动图"), role = Role.Image) { openEmote?.invoke(animated) }
                ))
            }
        }
    }
    if (preview) {
        Text(
            text, inlineContent = inline, style = MaterialTheme.typography.bodySmall, color = colors.onSurface,
            maxLines = 2, overflow = TextOverflow.Ellipsis
        )
        return
    }
    var expanded by rememberSaveable(comment.rpid) { mutableStateOf(false) }
    var overflows by remember(comment.rpid) { mutableStateOf(false) }
    Text(
        text, inlineContent = inline, style = MaterialTheme.typography.bodyMedium, color = colors.onSurface,
        maxLines = if (expanded) Int.MAX_VALUE else FOLDED_LINES, overflow = TextOverflow.Ellipsis,
        onTextLayout = { if (!expanded) overflows = it.hasVisualOverflow }
    )
    if (overflows) {
        Text(
            if (expanded) tr("收起") else tr("展开"),
            style = MaterialTheme.typography.bodySmall,
            color = colors.primary,
            modifier = Modifier
                .clip(RoundedCornerShape(NekoRadius.control))
                .clickable(role = Role.Button) { expanded = !expanded }
                .padding(vertical = 4.dp)
        )
    }
}

private const val FOLDED_LINES = 6

// ==================== 标识 ====================

/** 和官方一致的 0–6 级颜色。 */
internal fun levelColor(level: Int): Color = when (level) {
    2 -> Color(0xFF95DDB2)
    3 -> Color(0xFF92D1E5)
    4 -> Color(0xFFFFB37C)
    5 -> Color(0xFFFF6C00)
    in 6..Int.MAX_VALUE -> Color(0xFFFF3B3B)
    else -> Color(0xFFA9A9A9)
}

@Composable
internal fun LevelBadge(level: Int) {
    val label = tr("{level} 级", "level" to level)
    Text(
        "LV$level",
        color = Color.White,
        fontSize = 9.sp,
        lineHeight = 11.sp,
        fontWeight = FontWeight.Bold,
        maxLines = 1,
        modifier = Modifier
            .clearAndSetSemantics { contentDescription = label }
            .clip(RoundedCornerShape(3.dp))
            .background(levelColor(level))
            .padding(horizontal = 3.dp, vertical = 1.dp)
    )
}

@Composable
private fun Tag(text: String, background: Color, content: Color) {
    Text(
        text,
        color = content,
        fontSize = 10.sp,
        lineHeight = 13.sp,
        fontWeight = FontWeight.SemiBold,
        maxLines = 1,
        modifier = Modifier
            .clip(RoundedCornerShape(3.dp))
            .background(background)
            .padding(horizontal = 4.dp, vertical = 1.dp)
    )
}

// ==================== 一条评论 ====================

@Composable
internal fun CommentRow(
    comment: CommentItem,
    actions: CommentActions,
    onReply: () -> Unit,
    /** 打开完整回复列表，给了哪条就从哪条开始；为空时不显示楼中楼预览。 */
    onOpenThread: ((from: CommentItem?) -> Unit)? = null,
    modifier: Modifier = Modifier
) {
    val colors = MaterialTheme.colorScheme
    Row(modifier.fillMaxWidth().padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)) {
        Box(
            Modifier.clip(CircleShape).clickable(
                enabled = comment.mid != 0L, onClickLabel = tr("打开主页"), role = Role.Button
            ) { actions.onOpenUp(comment.mid) }
        ) { Avatar(comment.face, 34.dp) }
        Spacer(Modifier.width(NekoSpace.md))
        Column(Modifier.weight(1f)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                Text(
                    comment.uname,
                    style = MaterialTheme.typography.labelLarge,
                    color = if (comment.isUp) colors.primary else colors.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false)
                )
                LevelBadge(comment.level)
                if (comment.isUp) Tag("UP", colors.primary, colors.onPrimary)
                if (comment.pinned) Tag(tr("置顶"), colors.primary.copy(alpha = 0.18f), colors.primary)
            }
            Text(
                listOf(formatDate(comment.ctime), comment.location.removePrefix("IP属地："))
                    .filter { it.isNotBlank() }.joinToString(" · "),
                style = MaterialTheme.typography.labelSmall,
                color = colors.onSurfaceVariant
            )
            Spacer(Modifier.height(4.dp))
            CommentText(comment, actions.onSeek, onOpenEmote = { actions.onOpenPictures(listOf(BiliPicture(it)), 0) })
            if (comment.pictures.isNotEmpty()) {
                Spacer(Modifier.height(NekoSpace.sm))
                PictureGrid(comment.pictures) { actions.onOpenPictures(comment.pictures, it) }
            }
            Row(
                Modifier.padding(start = 0.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                val tint = if (comment.liked) colors.primary else colors.onSurfaceVariant
                RowAction(
                    label = tr("点赞"), selected = comment.liked, onClick = { actions.onLike(comment) }
                ) {
                    Icon(
                        if (comment.liked) Icons.Filled.ThumbUp else Icons.Outlined.ThumbUp,
                        null, tint = tint, modifier = Modifier.size(16.dp)
                    )
                    if (comment.like > 0) {
                        Spacer(Modifier.width(4.dp))
                        Text(formatCount(comment.like), style = MaterialTheme.typography.labelMedium, color = tint)
                    }
                }
                RowAction(label = tr("回复"), onClick = onReply) {
                    Icon(
                        Icons.AutoMirrored.Outlined.Comment, null,
                        tint = colors.onSurfaceVariant, modifier = Modifier.size(16.dp)
                    )
                }
                val note = when {
                    comment.upLiked && comment.upReplied -> tr("UP 主觉得很赞，并回复了")
                    comment.upLiked -> tr("UP 主觉得很赞")
                    comment.upReplied -> tr("UP 主回复了")
                    else -> null
                }
                if (note != null) {
                    Spacer(Modifier.width(NekoSpace.sm))
                    Text(note, style = MaterialTheme.typography.labelSmall, color = colors.primary, maxLines = 1,
                        overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
                } else {
                    Spacer(Modifier.weight(1f))
                }
                CommentMenu(comment, actions)
            }
            if (onOpenThread != null && comment.replyCount > 0) ReplyPreview(comment, actions, onOpenThread)
        }
    }
}

@Composable
private fun RowAction(label: String, selected: Boolean = false, onClick: () -> Unit, content: @Composable RowScope.() -> Unit) {
    Row(
        Modifier
            .heightIn(min = 40.dp)
            .clip(RoundedCornerShape(NekoRadius.control))
            .clickable(role = Role.Button, onClickLabel = label, onClick = onClick)
            .semantics { this.selected = selected; contentDescription = label }
            .padding(end = NekoSpace.lg),
        verticalAlignment = Alignment.CenterVertically,
        content = content
    )
}

/** 楼中楼：最多三条预览。点某一条从那条开始看，点别处从头看。 */
@Composable
private fun ReplyPreview(comment: CommentItem, actions: CommentActions, onOpen: (from: CommentItem?) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val shown = comment.replies.filter { it.rpid !in actions.hidden }.take(3)
    Column(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(NekoRadius.control))
            .background(colors.onSurface.copy(alpha = 0.06f))
            .clickable(role = Role.Button) { onOpen(null) }
            .padding(vertical = NekoSpace.sm)
    ) {
        for (reply in shown) {
            val name = buildAnnotatedString {
                withStyle(SpanStyle(color = colors.primary, fontWeight = FontWeight.Medium)) {
                    append(reply.uname)
                    if (reply.isUp) append(" [UP]")
                }
                append("：")
            }
            Box(
                Modifier
                    .fillMaxWidth()
                    .clickable(role = Role.Button, onClickLabel = tr("从这条开始看")) { onOpen(reply) }
                    .padding(horizontal = NekoSpace.md, vertical = 3.dp)
            ) { CommentText(reply, actions.onSeek, prefix = name, preview = true) }
        }
        if (comment.replyCount > shown.size) {
            Text(
                tr("共 {count} 条回复", "count" to formatCount(comment.replyCount.toLong())) + " ›",
                style = MaterialTheme.typography.bodySmall,
                color = colors.primary,
                modifier = Modifier.padding(horizontal = NekoSpace.md, vertical = 3.dp)
            )
        }
    }
}

// ==================== 列表 ====================

/** 评论标签页的内容：平时是主评论，点开某条的回复后换成那一楼。 */
internal fun LazyListScope.commentItems(state: CommentsState, actions: CommentActions) {
    val thread = state.thread
    val replies = state.replies
    if (thread != null && replies != null) {
        item(key = "thread-back") {
            Row(
                Modifier
                    .fillMaxWidth()
                    .clickable(role = Role.Button) { state.closeThread() }
                    .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.md),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Icon(Icons.AutoMirrored.Filled.ArrowBack, null, Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurface)
                Spacer(Modifier.width(NekoSpace.sm))
                Text(tr("返回全部评论"), style = MaterialTheme.typography.titleSmall)
            }
        }
        item(key = "thread-root") { CommentRow(thread, actions, onReply = { actions.onCompose(thread, thread) }) }
        item(key = "thread-title") {
            HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f))
            Text(
                tr("共 {count} 条回复", "count" to formatCount(maxOf(replies.total, thread.replyCount).toLong())),
                style = MaterialTheme.typography.titleSmall,
                modifier = Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.md)
            )
        }
        state.threadNote?.let { note ->
            item(key = "thread-note") {
                Text(
                    note, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                    modifier = Modifier.padding(horizontal = NekoSpace.lg).padding(bottom = NekoSpace.sm)
                )
            }
        }
        if (replies.hasEarlier) item(key = "thread-earlier") { EarlierReplies(replies) }
        items(replies.items.filter { it.rpid !in actions.hidden }, key = { "r${it.rpid}" }) { reply ->
            CommentRow(
                reply, actions, onReply = { actions.onCompose(thread, reply) },
                modifier = Modifier.briefHighlight(reply.rpid == state.focused) { state.focused = null }
            )
        }
        item(key = "thread-end") { ListEnd(replies, empty = tr("还没有回复")) }
        return
    }
    item(key = "comment-header") { CommentHeader(state, actions) }
    items(state.main.items.filter { it.rpid !in actions.hidden }, key = { it.rpid }) { comment ->
        CommentRow(
            comment, actions,
            onReply = { actions.onCompose(comment, comment) },
            onOpenThread = { from -> state.openThread(comment, from) }
        )
    }
    item(key = "comment-end") { ListEnd(state.main, empty = tr("还没有评论，来说两句吧")) }
}

@Composable
private fun CommentHeader(state: CommentsState, actions: CommentActions) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.padding(horizontal = NekoSpace.lg).padding(top = NekoSpace.sm)) {
        Box(
            Modifier
                .fillMaxWidth()
                .heightIn(min = 40.dp)
                .clip(RoundedCornerShape(20.dp))
                .background(colors.onSurface.copy(alpha = 0.08f))
                .clickable(role = Role.Button) { actions.onCompose(null, null) }
                .padding(horizontal = 14.dp),
            contentAlignment = Alignment.CenterStart
        ) {
            Text(tr("发一条友善的评论"), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
        }
        Row {
            for ((sort, label) in listOf(CommentSort.HOT to tr("热门"), CommentSort.NEW to tr("最新"))) {
                val selected = state.sort == sort
                Box(
                    Modifier
                        .heightIn(min = 40.dp)
                        .clip(RoundedCornerShape(NekoRadius.control))
                        .clickable(role = Role.Tab) { state.changeSort(sort) }
                        .semantics { this.selected = selected }
                        .padding(end = NekoSpace.lg),
                    contentAlignment = Alignment.Center
                ) {
                    Text(
                        label,
                        style = MaterialTheme.typography.labelLarge,
                        color = if (selected) colors.primary else colors.onSurfaceVariant
                    )
                }
            }
        }
    }
}

/** 列表末尾：加载中、出错重试、空、到底。 */
@Composable
private fun ListEnd(list: CommentList, empty: String) {
    Box(Modifier.fillMaxWidth().padding(NekoSpace.lg), contentAlignment = Alignment.Center) {
        val style = MaterialTheme.typography.bodySmall
        val color = MaterialTheme.colorScheme.onSurfaceVariant
        when {
            list.loading -> CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.5.dp)
            list.error != null -> TextButton(onClick = list::loadMore) {
                Text(tr("加载失败，点击重试：{reason}", "reason" to list.error.orEmpty()))
            }
            list.items.isEmpty() -> if (list.loaded) Text(empty, style = style, color = color)
            !list.hasMore -> Text(tr("— 已经到底啦 —"), style = style, color = color)
        }
    }
}
