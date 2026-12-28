package top.nekoh2o.player.ui.screens.video

import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.widget.Toast
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.Schedule
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextOverflow
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoBottomSheet
import top.nekoh2o.player.ui.theme.NekoSpace

/** 分享时要用的链接：[page] 是第几个分 P，[seconds] 大于 0 时打开就从那里开始放。 */
internal fun videoLink(link: String, page: Int, seconds: Long = 0): String {
    val query = listOfNotNull("p=$page".takeIf { page > 1 }, "t=$seconds".takeIf { seconds > 0 })
    return if (query.isEmpty()) link else link + "?" + query.joinToString("&")
}

/** 分享视频或直播间：复制链接，或者交给系统的分享面板。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ShareSheet(title: String, link: String, page: Int = 1, positionMs: Long = 0, onDismiss: () -> Unit) {
    val context = LocalContext.current
    val plain = videoLink(link, page)
    fun choose(action: () -> Unit): () -> Unit = { onDismiss(); action() }
    NekoBottomSheet(onDismissRequest = onDismiss) {
        Column(Modifier.fillMaxWidth().navigationBarsPadding().padding(bottom = NekoSpace.lg)) {
            if (title.isNotEmpty()) Text(
                title,
                style = MaterialTheme.typography.titleMedium,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)
            )
            ShareRow(Icons.Outlined.ContentCopy, tr("复制链接"), plain, choose { copyLink(context, plain) })
            // 刚开始看时和上面那个没有区别
            if (positionMs >= 10_000) {
                val at = videoLink(link, page, positionMs / 1000)
                ShareRow(
                    Icons.Outlined.Schedule, tr("复制从 {time} 开始看的链接", "time" to formatPosition(positionMs)), null,
                    choose { copyLink(context, at) }
                )
            }
            ShareRow(Icons.Outlined.Share, tr("发到其他应用"), null, choose { sendLink(context, title, plain) })
        }
    }
}

@Composable
private fun ShareRow(icon: ImageVector, label: String, detail: String?, onClick: () -> Unit) = ListItem(
    headlineContent = { Text(label) },
    supportingContent = detail?.let { { Text(it, maxLines = 1, overflow = TextOverflow.Ellipsis) } },
    leadingContent = { Icon(icon, null) },
    colors = ListItemDefaults.colors(containerColor = Color.Transparent),
    modifier = Modifier.clickable(role = Role.Button, onClick = onClick)
)

private fun copyLink(context: Context, link: String) {
    (context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("NekoPlayer", link))
    Toast.makeText(context, tr("已复制链接"), Toast.LENGTH_SHORT).show()
}

private fun sendLink(context: Context, title: String, link: String) {
    val send = Intent(Intent.ACTION_SEND).setType("text/plain")
        .putExtra(Intent.EXTRA_SUBJECT, title)
        .putExtra(Intent.EXTRA_TEXT, if (title.isEmpty()) link else "$title\n$link")
    try {
        context.startActivity(Intent.createChooser(send, null))
    } catch (_: ActivityNotFoundException) {
        copyLink(context, link)
    }
}
