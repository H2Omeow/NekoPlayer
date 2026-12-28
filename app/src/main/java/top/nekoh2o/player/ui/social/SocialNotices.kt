package top.nekoh2o.player.ui.social

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.social.SocialNotice
import top.nekoh2o.player.data.social.SocialNoticeAbout
import top.nekoh2o.player.data.social.socialTime
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.theme.NekoSpace

/** 标题栏上的铃铛，有没看过的通知时带数字。 */
@Composable
internal fun NoticeBell(unread: Int, onClick: () -> Unit) = IconButton(onClick = onClick) {
    BadgedBox(badge = { if (unread > 0) Badge { Text(if (unread > 99) "99+" else unread.toString()) } }) {
        Icon(
            Icons.Outlined.Notifications,
            contentDescription = if (unread > 0) tr("通知，{count} 条没看", "count" to unread) else tr("通知")
        )
    }
}

/** 通知列表，新的在前，翻到底接着读更早的。 */
@Composable
internal fun NoticesContent(social: SocialViewModel, panel: SocialPanel.Notices) {
    val community = social.community
    val error = panel.error
    val shown = panel.notices.filter { it.known }
    when {
        panel.notices.isEmpty() && error != null -> SocialFailure(error, social::retryPanel)
        shown.isEmpty() && !panel.more -> EmptyState(
            Icons.Outlined.Notifications, tr("还没有通知"),
            description = tr("有人赞了你、回复你或者关注你时，会显示在这里。")
        )
        else -> LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
            items(shown, key = { it.id }) { NoticeRow(social, it, community.noticeAction(it)) }
            if (panel.more) item(key = "more") {
                Box(Modifier.fillMaxWidth().padding(NekoSpace.lg), contentAlignment = Alignment.Center) {
                    if (error != null) {
                        TextButton(onClick = social::retryPanel) { Text(tr("没读出来，点这里重试")) }
                    } else {
                        LaunchedEffect(panel.notices.size, panel.loading) { if (!panel.loading) community.loadNotices(panel.key) }
                        CircularProgressIndicator()
                    }
                }
            }
        }
    }
}

@Composable
private fun NoticeRow(social: SocialViewModel, notice: SocialNotice, onClick: (() -> Unit)?) {
    val colors = MaterialTheme.colorScheme
    val actor = notice.actor
    val details = noticeDetails(notice)
    val unread = tr("没看过")
    Row(
        Modifier.fillMaxWidth().clickable(enabled = onClick != null) { onClick?.invoke() }
            .padding(horizontal = NekoSpace.xl, vertical = NekoSpace.md)
    ) {
        if (actor != null) {
            Box(Modifier.clickable { social.openProfile(actor.id) }) { SocialAvatar(actor, 40.dp) }
        } else {
            Box(
                Modifier.size(40.dp).clip(CircleShape).background(colors.surfaceContainerHighest),
                contentAlignment = Alignment.Center
            ) { Icon(Icons.Outlined.Info, contentDescription = null, tint = colors.onSurfaceVariant) }
        }
        Spacer(Modifier.width(NekoSpace.md))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
            Text(
                notice.title(),
                style = MaterialTheme.typography.bodyMedium,
                fontWeight = if (notice.read) null else FontWeight.SemiBold
            )
            if (details.isNotBlank()) Text(details, style = MaterialTheme.typography.bodyMedium)
            notice.about?.let { about ->
                aboutLine(about)?.let {
                    Text(
                        it,
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.onSurfaceVariant,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
            Text(shortTime(notice.createdAt), style = MaterialTheme.typography.labelSmall, color = colors.onSurfaceVariant)
        }
        notice.about?.image?.takeIf { it.isNotBlank() }?.let {
            Spacer(Modifier.width(NekoSpace.md))
            Artwork(it, size = 48.dp, thumbnail = null)
        }
        if (!notice.read) {
            Spacer(Modifier.width(NekoSpace.sm))
            Box(
                Modifier.padding(top = 6.dp).size(8.dp).clip(CircleShape).background(colors.primary)
                    .semantics { contentDescription = unread }
            )
        }
    }
}

/** 回复了什么、为什么删、禁言到什么时候。 */
internal fun noticeDetails(notice: SocialNotice): String = when (notice.kind) {
    SocialNotice.MUTED -> listOfNotNull(
        notice.text.takeIf { it.isNotBlank() }?.let { tr("原因：{reason}", "reason" to it) },
        notice.ref.toLongOrNull()?.let {
            if (it > 0) tr("到 {time} 解除", "time" to socialTime(it)) else tr("没有定解除的时间")
        }
    ).joinToString("\n")
    else -> notice.text
}

/** 说的是哪条内容：动态的开头，或者哪首歌。 */
private fun aboutLine(about: SocialNoticeAbout): String? = listOfNotNull(
    about.text.takeIf { it.isNotBlank() },
    about.song?.let { song -> listOf(song.nm, song.ar).filter { it.isNotBlank() }.joinToString(" - ") }?.takeIf { it.isNotBlank() }
).joinToString(" · ").ifBlank { tr("[图片]").takeIf { about.image.isNotBlank() } }
