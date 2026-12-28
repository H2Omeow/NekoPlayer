package top.nekoh2o.player.ui.screens.wallpaper

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.CloudDone
import androidx.compose.material.icons.outlined.People
import androidx.compose.material.icons.outlined.Wallpaper
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import java.io.File
import java.util.Locale
import top.nekoh2o.player.data.cloud.CloudTransfer
import top.nekoh2o.player.data.wallpaper.Wallpaper
import top.nekoh2o.player.data.wallpaper.WallpaperLibrary
import top.nekoh2o.player.data.wallpaper.WallpaperSide
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

internal fun wallpaperDuration(milliseconds: Long): String {
    val seconds = (milliseconds + 500) / 1000
    return "%d:%02d".format(Locale.ROOT, seconds / 60, seconds % 60)
}

/** 小图；没有时留一块底色。 */
@Composable
internal fun WallpaperThumb(
    library: WallpaperLibrary, wallpaper: Wallpaper, modifier: Modifier = Modifier, scale: ContentScale = ContentScale.Crop
) {
    val file by produceState<File?>(null, wallpaper.id) { value = library.thumb(wallpaper) }
    AsyncImage(
        model = file, contentDescription = null, contentScale = scale,
        modifier = modifier.background(MaterialTheme.colorScheme.surfaceContainerHigh)
    )
}

/** 图上的小标记，深色底，放在哪张图上都看得清。 */
@Composable
private fun Badge(icon: ImageVector, text: String? = null) {
    Surface(color = Color.Black.copy(alpha = 0.55f), contentColor = Color.White, shape = RoundedCornerShape(NekoRadius.cover)) {
        Row(
            Modifier.padding(horizontal = 6.dp, vertical = 3.dp),
            horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically
        ) {
            Icon(icon, contentDescription = null, modifier = Modifier.size(14.dp))
            if (text != null) Text(text, style = MaterialTheme.typography.labelSmall)
        }
    }
}

@Composable
internal fun WallpaperTile(
    library: WallpaperLibrary, wallpaper: Wallpaper, side: WallpaperSide, using: Boolean, tasks: List<CloudTransfer>, onOpen: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val uploading = library.uploading(wallpaper, tasks)
    Surface(
        onClick = onOpen,
        shape = RoundedCornerShape(NekoRadius.control),
        color = colors.surfaceContainerHigh,
        border = if (using) BorderStroke(2.dp, colors.primary) else null,
        modifier = Modifier
            .fillMaxWidth()
            .aspectRatio(if (side == WallpaperSide.WIDE) 1.6f else 0.625f)
            .semantics { contentDescription = wallpaper.title; selected = using }
    ) {
        Box {
            WallpaperThumb(library, wallpaper, Modifier.fillMaxSize())
            Row(
                Modifier.align(Alignment.BottomStart).padding(NekoSpace.sm),
                horizontalArrangement = Arrangement.spacedBy(NekoSpace.xs)
            ) {
                if (wallpaper.video) Badge(Icons.Filled.PlayArrow, wallpaperDuration(wallpaper.duration))
                if (wallpaper.fromShare) Badge(Icons.Outlined.People)
                else if (wallpaper.inCloud) Badge(Icons.Outlined.CloudDone)
            }
            if (using) {
                Box(
                    Modifier.align(Alignment.TopEnd).padding(NekoSpace.sm).size(22.dp).background(colors.primary, CircleShape),
                    contentAlignment = Alignment.Center
                ) {
                    Icon(Icons.Filled.Check, contentDescription = null, tint = colors.onPrimary, modifier = Modifier.size(15.dp))
                }
            }
            if (uploading != null) {
                LinearProgressIndicator(progress = { uploading }, modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth())
            }
        }
    }
}

/** 横屏或竖屏现在用的那张。 */
@Composable
internal fun CurrentWallpaper(library: WallpaperLibrary, side: WallpaperSide, wallpaper: Wallpaper?, active: Boolean, onOpen: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val width = if (side == WallpaperSide.WIDE) 192.dp else 72.dp
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        Surface(
            onClick = onOpen, enabled = wallpaper != null,
            shape = RoundedCornerShape(NekoRadius.control), color = colors.surfaceContainerHigh,
            modifier = Modifier.width(width).height(120.dp).semantics { contentDescription = side.label }
        ) {
            Box(contentAlignment = Alignment.Center) {
                if (wallpaper == null) {
                    Icon(Icons.Outlined.Wallpaper, contentDescription = null, tint = colors.onSurfaceVariant)
                } else {
                    WallpaperThumb(library, wallpaper, Modifier.fillMaxSize())
                    if (wallpaper.video) {
                        Box(Modifier.align(Alignment.BottomStart).padding(NekoSpace.sm)) {
                            Badge(Icons.Filled.PlayArrow, wallpaperDuration(wallpaper.duration))
                        }
                    }
                }
            }
        }
        Text(
            if (active) tr("{side}（现在）", "side" to side.label) else side.label,
            style = MaterialTheme.typography.bodySmall,
            color = if (active) colors.onSurface else colors.onSurfaceVariant
        )
    }
}
