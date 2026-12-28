package top.nekoh2o.player.ui.screens.video

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material.icons.outlined.PersonOff
import androidx.compose.material.icons.outlined.VisibilityOff
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.BiliSession
import top.nekoh2o.player.data.bilibili.VideoItem
import top.nekoh2o.player.data.bilibili.videoReportPage
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.store.VideoLocalStore
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.theme.NekoSpace

/** 「不感兴趣」和「举报」。只有推荐类列表和播放页提供，收藏、历史里没有意义。 */
class VideoFeedback(
    private val context: Context,
    private val scope: CoroutineScope,
    private val dislike: suspend (VideoItem, wholeUp: Boolean) -> Boolean
) {
    constructor(context: Context, scope: CoroutineScope, repo: VideoRepository) : this(context, scope, repo::dislike)

    /** 先在本机记下，立刻就不显示；登录了再告诉 B 站，没成功也不影响。 */
    fun hide(item: VideoItem, wholeUp: Boolean) {
        val store = VideoLocalStore.get(context)
        if (wholeUp) store.hideUp(item.upMid) else store.hideVideo(item.bvid)
        val message = if (wholeUp) tr("以后不再显示 {name} 的视频", "name" to item.upName) else tr("以后不再显示这个视频")
        Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
        if (BiliSession.isLogin()) scope.launch { attempt { dislike(item, wholeUp) } }
    }

    fun report(item: VideoItem) = openWeb(context, videoReportPage(item))
}

/** 没提供时菜单里不显示。 */
val LocalVideoFeedback = staticCompositionLocalOf<VideoFeedback?> { null }

/** 菜单里的几项，视频卡片和播放页的「更多」共用。 */
@Composable
internal fun VideoFeedbackEntries(item: VideoItem, onDismiss: () -> Unit) {
    val feedback = LocalVideoFeedback.current ?: return
    DropdownMenuItem(
        text = { Text(tr("不感兴趣")) }, leadingIcon = { Icon(Icons.Outlined.VisibilityOff, null) },
        onClick = { onDismiss(); feedback.hide(item, wholeUp = false) }
    )
    if (item.upMid != 0L) DropdownMenuItem(
        text = { Text(tr("不看这个 UP 主")) }, leadingIcon = { Icon(Icons.Outlined.PersonOff, null) },
        onClick = { onDismiss(); feedback.hide(item, wholeUp = true) }
    )
    DropdownMenuItem(
        text = { Text(tr("举报")) }, leadingIcon = { Icon(Icons.Outlined.Flag, null) },
        onClick = { onDismiss(); feedback.report(item) }
    )
}

/** 去掉本机不想看的。 */
@Composable
internal fun List<VideoItem>.withoutHidden(): List<VideoItem> {
    val context = LocalContext.current
    val hidden by remember(context) { VideoLocalStore.get(context).hidden }.collectAsState()
    return remember(this, hidden) { if (hidden.count == 0) this else filterNot(hidden::hides) }
}

/** 视频设置里的「清空不感兴趣记录」。 */
@Composable
internal fun HiddenVideosRow() {
    val context = LocalContext.current
    val store = remember(context) { VideoLocalStore.get(context) }
    val hidden by store.hidden.collectAsState()
    var confirming by remember { mutableStateOf(false) }
    Column(
        Modifier.fillMaxWidth().clickable(enabled = hidden.count > 0) { confirming = true }
            .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.md)
    ) {
        Text(
            tr("清空「不感兴趣」记录"), style = MaterialTheme.typography.bodyLarge,
            color = MaterialTheme.colorScheme.onSurface.copy(alpha = if (hidden.count > 0) 1f else 0.5f)
        )
        Text(
            if (hidden.count == 0) tr("还没有隐藏过视频、UP 主或评论")
            else tr("已隐藏 {videos} 个视频、{ups} 个 UP 主、{comments} 条评论",
                "videos" to hidden.videos.size, "ups" to hidden.ups.size, "comments" to hidden.comments.size),
            style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
    if (confirming) NekoAlertDialog(
        onDismissRequest = { confirming = false },
        title = { Text(tr("清空「不感兴趣」记录")) },
        text = { Text(tr("清空后，之前隐藏的视频、UP 主和评论会重新显示。")) },
        confirmButton = { TextButton(onClick = { confirming = false; store.clearHidden() }) { Text(tr("清空")) } },
        dismissButton = { TextButton(onClick = { confirming = false }) { Text(tr("取消")) } }
    )
}

/** 用浏览器打开；没装浏览器时说一声。 */
internal fun openWeb(context: Context, url: String) {
    runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)) }
        .onFailure { Toast.makeText(context, tr("没有能打开网页的软件"), Toast.LENGTH_SHORT).show() }
}
