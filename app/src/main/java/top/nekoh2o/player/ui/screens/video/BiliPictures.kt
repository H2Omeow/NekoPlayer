package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import top.nekoh2o.player.data.bilibili.BiliPicture
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.theme.NekoRadius

/** B 站图床的缩略图，别的域名原样返回。动图只要第一帧（`1s`），不用把整个文件拉下来。 */
internal fun biliThumbnail(url: String, width: Int): String =
    if (url.startsWith("https://") && url.substringAfter("//").substringBefore('/').endsWith(".hdslb.com") && '@' !in url) {
        if (isGif(url)) "$url@${width}w_1s.webp" else "$url@${width}w.webp"
    } else url

internal fun isGif(url: String): Boolean = url.substringBefore('?').endsWith(".gif", ignoreCase = true)

/** 动图的缩略图不动，右下角标出来，点开大图才放。 */
@Composable
private fun Thumbnail(picture: BiliPicture, width: Int, modifier: Modifier) {
    Box(modifier) {
        biliImage(biliThumbnail(picture.url, width), Modifier.fillMaxSize())
        if (isGif(picture.url)) DurationBadge(tr("动图"), Modifier.align(Alignment.BottomEnd).padding(4.dp))
    }
}

/** 评论和动态里的图片：一张按原比例，多张排成方格。 */
@Composable
internal fun PictureGrid(pictures: List<BiliPicture>, onOpen: (Int) -> Unit) {
    val shape = RoundedCornerShape(NekoRadius.control)
    val tone = MaterialTheme.colorScheme.surfaceContainerHigh
    if (pictures.size == 1) {
        val only = pictures[0]
        val ratio = if (only.width > 0 && only.height > 0) (only.width / only.height).coerceIn(0.6f, 2.2f) else 4f / 3f
        Thumbnail(
            only, 480,
            Modifier
                .widthIn(max = 220.dp)
                .fillMaxWidth()
                .aspectRatio(ratio)
                .clip(shape)
                .background(tone)
                .clickable(onClickLabel = tr("查看图片"), role = Role.Image) { onOpen(0) }
        )
        return
    }
    Column(Modifier.widthIn(max = 330.dp), verticalArrangement = Arrangement.spacedBy(4.dp)) {
        pictures.take(9).chunked(3).forEachIndexed { row, line ->
            Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                line.forEachIndexed { column, picture ->
                    Thumbnail(
                        picture, 320,
                        Modifier
                            .weight(1f)
                            .aspectRatio(1f)
                            .clip(shape)
                            .background(tone)
                            .clickable(onClickLabel = tr("查看图片"), role = Role.Image) { onOpen(row * 3 + column) }
                    )
                }
                repeat(3 - line.size) { Spacer(Modifier.weight(1f)) }
            }
        }
    }
}

/** 全屏看图：左右滑切换，点一下关闭。 */
@Composable
internal fun PictureViewer(pictures: List<BiliPicture>, start: Int, onDismiss: () -> Unit) {
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        val pager = rememberPagerState(start.coerceIn(0, pictures.size - 1)) { pictures.size }
        Box(
            Modifier.fillMaxSize().background(Color.Black).pointerInput(Unit) { detectTapGestures { onDismiss() } }
        ) {
            HorizontalPager(pager, Modifier.fillMaxSize()) { page ->
                // 只有正在看的这一张会动
                AnimatedPicture(pictures[page].url, playing = page == pager.settledPage, Modifier.fillMaxSize())
            }
            if (pictures.size > 1) {
                Text(
                    "${pager.currentPage + 1} / ${pictures.size}",
                    color = Color.White,
                    style = MaterialTheme.typography.labelLarge,
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .navigationBarsPadding()
                        .padding(bottom = 20.dp)
                        .clip(RoundedCornerShape(50))
                        .background(Color.Black.copy(alpha = 0.6f))
                        .padding(horizontal = 12.dp, vertical = 4.dp)
                )
            }
        }
    }
}
