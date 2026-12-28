package top.nekoh2o.player.ui.social

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.FavoriteBorder
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.social.SocialFeedItem
import top.nekoh2o.player.data.social.SocialVisibility
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoDropdownMenu
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

private const val SHARE_PAGE = "https://player.nekoh2o.top/s/"

/** 打开一首歌的分享网页。 */
internal fun openSharePage(context: Context, token: String) {
    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(SHARE_PAGE + token))) }
        .onFailure { Toast.makeText(context, tr("没有能打开网页的软件"), Toast.LENGTH_SHORT).show() }
}

/** 一条动态：文字动态、分享、收藏、评论、公开歌单都用它。[full] 是在详情里，内容全部显示，也不再点开。 */
@Composable
internal fun ItemCard(social: SocialViewModel, state: SocialUiState, item: SocialFeedItem, full: Boolean = false) {
    val context = LocalContext.current
    val community = social.community
    val reaction = state.reaction(item)
    val open = { community.openItem(item.id, item) }
    val text = item.text.ifBlank { item.share?.message.orEmpty() }
    Surface(
        Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(NekoRadius.card),
        color = if (full) Color.Transparent else MaterialTheme.colorScheme.surfaceContainerLow
    ) {
        Column(
            // 旧服务器没有详情可看
            Modifier.clickable(enabled = !full && reaction != null, onClick = open)
                .padding(start = NekoSpace.md, end = NekoSpace.md, top = NekoSpace.md, bottom = NekoSpace.xs),
            verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)
        ) {
            ItemHead(social, item, text, canReport = reaction != null)
            if (item.hidden) HiddenNote(tr("这条动态被人举报了，管理员看过之前只有你自己看得到。"))
            if (text.isNotBlank()) {
                Text(
                    text,
                    style = MaterialTheme.typography.bodyMedium,
                    maxLines = if (full) Int.MAX_VALUE else 8,
                    overflow = TextOverflow.Ellipsis
                )
            }
            SocialPictureGrid(item.images)
            ItemMusic(social, item)
            item.share?.let { share ->
                if (share.lyricSnippet.isNotBlank()) {
                    Text(
                        share.lyricSnippet,
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
                if (share.token.isNotBlank()) {
                    TextButton(onClick = { openSharePage(context, share.token) }) { Text(tr("查看分享")) }
                }
            }
            if (reaction != null) {
                Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    CountButton(
                        if (reaction.liked) Icons.Filled.Favorite else Icons.Outlined.FavoriteBorder,
                        if (reaction.liked) tr("取消点赞") else tr("点赞"),
                        reaction.likes, reaction.liked
                    ) { community.toggleLike(item) }
                    if (!full) CountButton(Icons.Outlined.ChatBubbleOutline, tr("回复"), reaction.replies, onClick = open)
                }
            } else Spacer(Modifier.height(NekoSpace.xs))
        }
    }
}

@Composable
private fun ItemHead(social: SocialViewModel, item: SocialFeedItem, text: String, canReport: Boolean) {
    val user = item.user ?: item.share?.sharer
    val verb = if (item.type == "post") "" else " " + activityVerb(item.type)
    val details = listOfNotNull(
        shortTime(item.createdAt),
        item.share?.platform?.takeIf { it.isNotBlank() }?.let { tr(it) },
        audienceNote(item.audience).takeIf { item.owned && item.type == "post" }
    )
    Row(verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier.weight(1f).clickable(enabled = user != null) { user?.id?.let(social::openProfile) },
            verticalAlignment = Alignment.CenterVertically
        ) {
            SocialAvatar(user, 36.dp)
            Spacer(Modifier.width(NekoSpace.sm))
            Column {
                Text((user?.displayName ?: tr("用户")) + verb, style = MaterialTheme.typography.labelLarge)
                Text(
                    details.joinToString(" · "),
                    style = MaterialTheme.typography.labelSmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant
                )
            }
        }
        ContentMenu(
            copy = text,
            deleteTitle = tr("删除这条动态？"),
            onDelete = { social.community.deletePost(item) }.takeIf { item.owned && item.type == "post" },
            onReport = { social.community.openReport(item.id) }.takeIf { canReport && !item.owned && user?.isSelf != true }
        )
    }
}

@Composable
internal fun HiddenNote(text: String) =
    Text(text, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.error)

/** 自己的动态给谁看；所有人都能看时不用提。 */
private fun audienceNote(audience: String): String? = when (audience) {
    SocialVisibility.FOLLOWERS -> tr("关注我的人可见")
    SocialVisibility.MUTUAL -> tr("互相关注的人可见")
    else -> null
}

/** 动态带的歌或歌单。 */
@Composable
private fun ItemMusic(social: SocialViewModel, item: SocialFeedItem) {
    val playlist = item.playlist
    val song = item.song ?: item.share?.song
    if (playlist != null) PlaylistLine(playlist) { social.openPlaylist(playlist.id) }
    else if (song != null) Row(verticalAlignment = Alignment.CenterVertically) {
        SongLine(song, Modifier.weight(1f))
        TextButton(onClick = { social.play(song, item.share?.progress?.positionMs ?: 0) }) { Text(tr("播放")) }
    }
}

/** 点赞、回复按钮，数目是 0 时不显示。 */
@Composable
private fun CountButton(icon: ImageVector, label: String, count: Int, active: Boolean = false, onClick: () -> Unit) {
    val color = if (active) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurfaceVariant
    TextButton(
        onClick = onClick,
        contentPadding = PaddingValues(horizontal = NekoSpace.sm),
        colors = ButtonDefaults.textButtonColors(contentColor = color)
    ) {
        Icon(icon, contentDescription = label, modifier = Modifier.size(20.dp))
        if (count > 0) {
            Spacer(Modifier.width(NekoSpace.xs))
            Text(count.toString())
        }
    }
}

/** 动态和回复右边的「更多」；删除要先确认。什么都不能做时不显示。 */
@Composable
internal fun ContentMenu(
    copy: String,
    deleteTitle: String,
    onDelete: (() -> Unit)?,
    onReport: (() -> Unit)?
) {
    if (copy.isBlank() && onDelete == null && onReport == null) return
    val copyText = rememberCopy()
    var expanded by remember { mutableStateOf(false) }
    var confirming by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { expanded = true }) {
            Icon(
                Icons.Filled.MoreVert, contentDescription = tr("更多"),
                modifier = Modifier.size(20.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        NekoDropdownMenu(expanded, { expanded = false }) {
            if (copy.isNotBlank()) MenuLine(tr("复制文字"), Icons.Outlined.ContentCopy) { expanded = false; copyText(copy) }
            if (onDelete != null) MenuLine(tr("删除"), Icons.Outlined.Delete) { expanded = false; confirming = true }
            if (onReport != null) MenuLine(tr("举报"), Icons.Outlined.Flag) { expanded = false; onReport() }
        }
    }
    if (confirming && onDelete != null) {
        NekoAlertDialog(
            onDismissRequest = { confirming = false },
            title = { Text(deleteTitle) },
            text = { Text(tr("删掉以后找不回来。")) },
            confirmButton = {
                TextButton(
                    onClick = { confirming = false; onDelete() },
                    colors = ButtonDefaults.textButtonColors(contentColor = MaterialTheme.colorScheme.error)
                ) { Text(tr("删除")) }
            },
            dismissButton = {
                TextButton(onClick = { confirming = false }, colors = NekoDefaults.textButtonColors()) { Text(tr("取消")) }
            }
        )
    }
}

@Composable
internal fun MenuLine(label: String, icon: ImageVector, enabled: Boolean = true, onClick: () -> Unit) = DropdownMenuItem(
    text = { Text(label) }, leadingIcon = { Icon(icon, contentDescription = null) }, enabled = enabled, onClick = onClick
)

@Composable
internal fun rememberCopy(): (String) -> Unit {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    return { text ->
        clipboard.setText(AnnotatedString(text))
        // 弹窗会盖住软件自己的提示条，这里用系统的
        Toast.makeText(context, tr("已复制"), Toast.LENGTH_SHORT).show()
    }
}

/** 输入框上方的一条：正在回复谁、正在引用哪条，右边能取消。 */
@Composable
internal fun ReplyingBar(title: String, text: String, cancelLabel: String, onCancel: () -> Unit) {
    Surface(
        Modifier.fillMaxWidth().padding(horizontal = NekoSpace.sm).padding(top = NekoSpace.xs),
        shape = RoundedCornerShape(NekoRadius.control),
        color = MaterialTheme.colorScheme.surfaceContainerHigh
    ) {
        Row(Modifier.padding(start = NekoSpace.md), verticalAlignment = Alignment.CenterVertically) {
            Column(Modifier.weight(1f)) {
                Text(
                    title,
                    style = MaterialTheme.typography.labelMedium,
                    color = MaterialTheme.colorScheme.primary,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Text(
                    text,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            IconButton(onClick = onCancel) {
                Icon(Icons.Filled.Close, contentDescription = cancelLabel, modifier = Modifier.size(18.dp))
            }
        }
    }
}
