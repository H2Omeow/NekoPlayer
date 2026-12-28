package top.nekoh2o.player.ui.screens.video.live

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.outlined.Person
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.bilibili.BiliClient
import top.nekoh2o.player.data.bilibili.BiliHttpException
import top.nekoh2o.player.data.bilibili.LiveCard
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoDropdownMenu
import top.nekoh2o.player.ui.screens.video.DurationBadge
import top.nekoh2o.player.ui.screens.video.biliError
import top.nekoh2o.player.ui.screens.video.biliImage
import top.nekoh2o.player.ui.screens.video.biliThumbnail
import top.nekoh2o.player.ui.screens.video.formatCount
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

internal fun liveLink(roomId: Long) = "https://live.bilibili.com/$roomId"

internal fun toast(context: Context, text: String) = Toast.makeText(context, text, Toast.LENGTH_SHORT).show()

/** 交给系统的分享面板。 */
internal fun shareLink(context: Context, title: String, link: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain")
        .putExtra(Intent.EXTRA_SUBJECT, title)
        .putExtra(Intent.EXTRA_TEXT, if (title.isEmpty()) link else "$title\n$link")
    runCatching { context.startActivity(Intent.createChooser(send, tr("分享链接"))) }
}

internal fun openInBrowser(context: Context, link: String) {
    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(link))) }
        .onFailure { toast(context, tr("没有能打开网页的应用")) }
}

/** 互动没成功时给用户看的话。 */
internal fun liveActionError(action: String, error: Throwable): String = when {
    error is BiliHttpException && error.code == BiliClient.CODE_NO_CSRF ->
        tr("当前登录信息缺少 bili_jct，无法{action}。请改用扫码登录，或重新导入完整 Cookie", "action" to action)
    error is BiliHttpException && error.code in listOf(-101, -111) -> tr("登录状态已失效，请重新登录 B 站账号")
    error is BiliHttpException -> tr("{action}失败：{reason}", "action" to action, "reason" to biliError(error))
    else -> tr("{action}失败，请检查网络后重试", "action" to action)
}

/** 「2.7万人看过」，没有时用人气。 */
internal fun audienceText(watched: String, online: Long): String = when {
    watched.isNotEmpty() -> watched
    online > 0 -> tr("{count} 人气", "count" to formatCount(online))
    else -> ""
}

/** 封面左上角的「直播中」。 */
@Composable
internal fun LiveBadge(modifier: Modifier = Modifier, text: String = tr("直播中")) {
    Text(
        text,
        style = MaterialTheme.typography.labelSmall,
        fontWeight = FontWeight.SemiBold,
        color = MaterialTheme.colorScheme.onPrimary,
        modifier = modifier
            .clip(RoundedCornerShape(6.dp))
            .background(MaterialTheme.colorScheme.primary)
            .padding(horizontal = 6.dp, vertical = 2.dp)
    )
}

@Composable
internal fun LiveCover(room: LiveCard, modifier: Modifier = Modifier) {
    Box(
        modifier
            .aspectRatio(16f / 9f)
            .clip(RoundedCornerShape(NekoRadius.cover))
            .background(MaterialTheme.colorScheme.surfaceContainerHigh)
    ) {
        biliImage(biliThumbnail(room.cover, 480), Modifier.fillMaxSize())
        Box(
            Modifier.fillMaxSize().background(
                Brush.verticalGradient(0.6f to Color.Transparent, 1f to Color.Black.copy(alpha = 0.55f))
            )
        )
        if (room.live) LiveBadge(Modifier.align(Alignment.TopStart).padding(6.dp))
        else DurationBadge(tr("未开播"), Modifier.align(Alignment.TopStart).padding(6.dp))
        val audience = audienceText(room.watched, room.online)
        if (audience.isNotEmpty()) DurationBadge(audience, Modifier.align(Alignment.BottomEnd).padding(6.dp))
    }
}

/** 直播卡片，和视频卡片一样大。长按有更多操作；给了 [onHide] 才有「不感兴趣」。 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun LiveGridCard(
    room: LiveCard,
    onClick: () -> Unit,
    onOpenUp: (Long) -> Unit,
    modifier: Modifier = Modifier,
    onHide: (() -> Unit)? = null
) {
    val context = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    Column(
        modifier
            .clip(RoundedCornerShape(NekoRadius.card))
            .combinedClickable(onLongClickLabel = tr("更多"), onLongClick = { menu = true }, onClick = onClick)
            .padding(bottom = 2.dp)
    ) {
        Box {
            LiveCover(room, Modifier.fillMaxWidth())
            NekoDropdownMenu(menu, { menu = false }) {
                DropdownMenuItem(
                    text = { Text(tr("打开主页")) }, leadingIcon = { Icon(Icons.Outlined.Person, null) },
                    onClick = { menu = false; onOpenUp(room.uid) }
                )
                DropdownMenuItem(
                    text = { Text(tr("分享")) }, leadingIcon = { Icon(Icons.Outlined.Share, null) },
                    onClick = { menu = false; shareLink(context, room.title, liveLink(room.roomId)) }
                )
                if (onHide != null) DropdownMenuItem(
                    text = { Text(tr("不感兴趣")) }, leadingIcon = { Icon(Icons.Outlined.VisibilityOff, null) },
                    onClick = { menu = false; onHide() }
                )
            }
        }
        Spacer(Modifier.height(NekoSpace.sm))
        Text(
            room.title,
            style = MaterialTheme.typography.bodyLarge,
            fontWeight = FontWeight.Medium,
            color = MaterialTheme.colorScheme.onSurface,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis
        )
        Spacer(Modifier.height(2.dp))
        Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
            val style = MaterialTheme.typography.bodySmall
            val color = MaterialTheme.colorScheme.onSurfaceVariant
            Text(room.uname, style = style, color = color, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            if (room.area.isNotEmpty()) Text(room.area, style = style, color = color, maxLines = 1)
        }
    }
}

/** UP 主主页上的「正在直播」，点了进直播间。 */
@Composable
internal fun LiveNowRow(room: LiveCard, onClick: () -> Unit) = Row(
    Modifier
        .fillMaxWidth()
        .padding(horizontal = NekoSpace.lg).padding(top = NekoSpace.md)
        .clip(RoundedCornerShape(NekoRadius.card))
        .background(MaterialTheme.colorScheme.surfaceContainerHigh)
        .clickable(role = Role.Button, onClickLabel = tr("进入直播间"), onClick = onClick)
        .padding(NekoSpace.md),
    verticalAlignment = Alignment.CenterVertically
) {
    LiveBadge()
    Text(
        room.title, style = MaterialTheme.typography.bodyMedium, maxLines = 1, overflow = TextOverflow.Ellipsis,
        modifier = Modifier.weight(1f).padding(horizontal = NekoSpace.md)
    )
    Icon(Icons.AutoMirrored.Filled.KeyboardArrowRight, null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
}
