package top.nekoh2o.player.ui.social

import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import coil.compose.AsyncImagePainter
import top.nekoh2o.player.data.social.SocialImage
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 打开系统的选图界面，可以一次选几张。返回的函数在点按钮时调用。 */
@Composable
internal fun rememberPicturePicker(onPicked: (List<Uri>) -> Unit): () -> Unit {
    val context = LocalContext.current
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.OpenMultipleDocuments()) { uris ->
        if (uris.isNotEmpty()) onPicked(uris)
    }
    return {
        runCatching { picker.launch(arrayOf("image/*")) }.onFailure {
            Toast.makeText(context, tr("这台设备上没有能选图片的软件"), Toast.LENGTH_SHORT).show()
        }
    }
}

/** 动态和私信里的图片：一张按原比例，几张排成方格。点开看大图，返回键关掉大图。 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun SocialPictureGrid(images: List<SocialImage>, onLongClick: (() -> Unit)? = null) {
    if (images.isEmpty()) return
    var viewing by remember { mutableStateOf<Int?>(null) }

    @Composable
    fun Thumbnail(index: Int, modifier: Modifier) = AsyncImage(
        model = images[index].url,
        contentDescription = tr("图片"),
        contentScale = ContentScale.Crop,
        modifier = modifier.clip(RoundedCornerShape(NekoRadius.control))
            .background(MaterialTheme.colorScheme.surfaceContainerHighest)
            .combinedClickable(
                onClickLabel = tr("查看图片"), role = Role.Image,
                onLongClick = onLongClick, onClick = { viewing = index }
            )
    )

    if (images.size == 1) {
        val only = images[0]
        val ratio = if (only.width > 0 && only.height > 0) only.width / only.height.toFloat() else 4f / 3f
        Thumbnail(0, Modifier.widthIn(max = 240.dp).fillMaxWidth().aspectRatio(ratio.coerceIn(0.6f, 2.2f)))
    } else {
        // 四张排成两行两列，不然第二行只有孤零零一张
        val columns = if (images.size == 2 || images.size == 4) 2 else 3
        Column(Modifier.widthIn(max = if (columns == 2) 240.dp else 330.dp), verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
            images.indices.chunked(columns).forEach { line ->
                Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
                    line.forEach { Thumbnail(it, Modifier.weight(1f).aspectRatio(1f)) }
                    repeat(columns - line.size) { Spacer(Modifier.weight(1f)) }
                }
            }
        }
    }
    viewing?.let { start -> SocialPictureViewer(images, start) { viewing = null } }
}

/** 全屏看图：左右滑切换，点一下关闭。 */
@Composable
internal fun SocialPictureViewer(images: List<SocialImage>, start: Int, onDismiss: () -> Unit) {
    Dialog(onDismissRequest = onDismiss, properties = DialogProperties(usePlatformDefaultWidth = false)) {
        val pager = rememberPagerState(start.coerceIn(images.indices)) { images.size }
        Box(Modifier.fillMaxSize().background(Color.Black).pointerInput(Unit) { detectTapGestures { onDismiss() } }) {
            HorizontalPager(pager, Modifier.fillMaxSize()) { page -> LargePicture(images[page]) }
            if (images.size > 1) {
                Text(
                    "${pager.currentPage + 1} / ${images.size}",
                    color = Color.White,
                    style = MaterialTheme.typography.labelLarge,
                    modifier = Modifier.align(Alignment.BottomCenter).navigationBarsPadding()
                        .padding(bottom = NekoSpace.xl).clip(CircleShape)
                        .background(Color.Black.copy(alpha = 0.6f))
                        .padding(horizontal = NekoSpace.md, vertical = NekoSpace.xs)
                )
            }
        }
    }
}

@Composable
private fun LargePicture(image: SocialImage) = Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
    var loading by remember(image.url) { mutableStateOf(true) }
    var failed by remember(image.url) { mutableStateOf(false) }
    AsyncImage(
        model = image.url,
        contentDescription = tr("图片"),
        contentScale = ContentScale.Fit,
        onState = {
            loading = it is AsyncImagePainter.State.Loading
            failed = it is AsyncImagePainter.State.Error
        },
        modifier = Modifier.fillMaxSize()
    )
    if (loading) CircularProgressIndicator(color = Color.White)
    if (failed) Text(tr("图片没加载出来"), color = Color.White)
}

/** 挑好等着发的图片：看得出哪张还在传、哪张没传成，能去掉，没传成的点一下重试。 */
@Composable
internal fun PictureStrip(pictures: List<PickedImage>, tray: PictureTray, modifier: Modifier = Modifier, enabled: Boolean = true) {
    if (pictures.isEmpty()) return
    val failure = pictures.firstNotNullOfOrNull { it.error }
    Column(modifier) {
        LazyRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            items(pictures, key = { it.id }) { PickedTile(it, tray, enabled) }
        }
        if (failure != null) {
            Text(
                failure,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.error,
                modifier = Modifier.padding(top = NekoSpace.xs)
            )
        }
    }
}

@Composable
private fun PickedTile(picture: PickedImage, tray: PictureTray, enabled: Boolean) {
    val shape = RoundedCornerShape(NekoRadius.control)
    Box(Modifier.size(76.dp).clip(shape).background(MaterialTheme.colorScheme.surfaceContainerHighest)) {
        AsyncImage(picture.uri, contentDescription = tr("图片"), contentScale = ContentScale.Crop, modifier = Modifier.fillMaxSize())
        if (picture.image == null) {
            Box(
                Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.5f))
                    .clickable(enabled && picture.error != null, onClickLabel = tr("重试")) { tray.retry(picture.id) },
                contentAlignment = Alignment.Center
            ) {
                if (picture.uploading) CircularProgressIndicator(Modifier.size(26.dp), color = Color.White, strokeWidth = 2.dp)
                else Icon(Icons.Filled.Refresh, contentDescription = tr("重试"), tint = Color.White)
            }
        }
        // 点得到的范围比看到的圆圈大
        if (enabled) Box(
            Modifier.align(Alignment.TopEnd).size(36.dp).clickable { tray.remove(picture.id) },
            contentAlignment = Alignment.Center
        ) {
            Icon(
                Icons.Filled.Close, contentDescription = tr("去掉这张图片"), tint = Color.White,
                modifier = Modifier.size(20.dp).clip(CircleShape).background(Color.Black.copy(alpha = 0.6f)).padding(3.dp)
            )
        }
    }
}
