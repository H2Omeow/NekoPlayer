package top.nekoh2o.player.ui.screens.cloud

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Article
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.automirrored.outlined.MenuBook
import androidx.compose.material.icons.outlined.Album
import androidx.compose.material.icons.outlined.Android
import androidx.compose.material.icons.outlined.Code
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.FolderZip
import androidx.compose.material.icons.outlined.Hub
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material.icons.outlined.PictureAsPdf
import androidx.compose.material.icons.outlined.Slideshow
import androidx.compose.material.icons.outlined.Subtitles
import androidx.compose.material.icons.outlined.TableChart
import androidx.compose.material.icons.outlined.Terminal
import androidx.compose.material.icons.outlined.TextFields
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.luminance
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import top.nekoh2o.player.data.cloud.FileKind
import top.nekoh2o.player.ui.theme.NekoRadius

/** 每一类的图标和颜色（色相），靠它们一眼分清。 */
private fun looks(kind: FileKind): Pair<ImageVector, Float?> = when (kind) {
    FileKind.AUDIO -> Icons.Outlined.MusicNote to 335f
    FileKind.VIDEO -> Icons.Outlined.Movie to 265f
    FileKind.IMAGE -> Icons.Outlined.Image to 190f
    FileKind.APK -> Icons.Outlined.Android to 135f
    FileKind.PROGRAM -> Icons.Outlined.Terminal to 210f
    FileKind.ARCHIVE -> Icons.Outlined.FolderZip to 40f
    FileKind.DISC -> Icons.Outlined.Album to 285f
    FileKind.DOCUMENT -> Icons.Outlined.Description to 215f
    FileKind.SHEET -> Icons.Outlined.TableChart to 150f
    FileKind.SLIDES -> Icons.Outlined.Slideshow to 20f
    FileKind.PDF -> Icons.Outlined.PictureAsPdf to 0f
    FileKind.BOOK -> Icons.AutoMirrored.Outlined.MenuBook to 30f
    FileKind.TEXT -> Icons.AutoMirrored.Outlined.Article to null
    FileKind.LYRICS -> Icons.Outlined.Subtitles to 315f
    FileKind.CODE -> Icons.Outlined.Code to 175f
    FileKind.FONT -> Icons.Outlined.TextFields to 245f
    FileKind.TORRENT -> Icons.Outlined.Hub to 100f
    FileKind.OTHER -> Icons.AutoMirrored.Outlined.InsertDriveFile to null
}

/** 文件的缩略图；没有、还没加载好、加载不出来时是类型图标。 */
@Composable
internal fun FileThumb(name: String, category: String, thumb: String, size: Dp = 44.dp) {
    val kind = remember(name, category) { FileKind.of(name, category) }
    val (icon, hue) = looks(kind)
    val dark = MaterialTheme.colorScheme.onSurface.luminance() > 0.5f
    val tint = if (hue == null) MaterialTheme.colorScheme.onSurfaceVariant else Color.hsl(hue, 0.55f, if (dark) 0.72f else 0.4f)
    var ready by remember(thumb) { mutableStateOf(false) }
    Box(
        Modifier.size(size).clip(RoundedCornerShape(NekoRadius.cover)).background(if (ready) Color.Transparent else tint.copy(alpha = 0.14f)),
        contentAlignment = Alignment.Center
    ) {
        if (!ready) Icon(icon, contentDescription = null, tint = tint, modifier = Modifier.size(size * 0.55f))
        if (thumb.isNotEmpty()) AsyncImage(
            model = thumb, contentDescription = null,
            // 照片和视频铺满；图标、文档要看全
            contentScale = if (kind == FileKind.IMAGE || kind == FileKind.VIDEO || kind == FileKind.AUDIO) ContentScale.Crop else ContentScale.Fit,
            onSuccess = { ready = true }, onError = { ready = false },
            modifier = Modifier.fillMaxSize()
        )
    }
}
