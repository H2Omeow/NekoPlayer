package top.nekoh2o.player.ui.components

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.Favorite
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.OndemandVideo
import androidx.compose.material.icons.filled.Share
import androidx.compose.material.icons.outlined.CloudDownload
import androidx.compose.material.icons.outlined.CloudUpload
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.OndemandVideo
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.local.isLocal
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.AnimemusicRepository
import top.nekoh2o.player.data.repo.CitSource
import top.nekoh2o.player.ui.a11y.clickableRow
import top.nekoh2o.player.ui.a11y.toggleSemantics
import top.nekoh2o.player.ui.local.LocalSongAction
import top.nekoh2o.player.ui.theme.NekoSpace

/**
 * 歌曲行：封面、标题、歌手 · 来源；右侧收藏和「更多」菜单（加入队列 / 加入歌单）。
 * 封面和标题合并成一个「播放」按钮节点，收藏与菜单各自独立可聚焦。
 */
@Composable
fun SongRow(
    song: Song,
    onPlay: () -> Unit,
    modifier: Modifier = Modifier,
    isFav: Boolean = false,
    playing: Boolean = false,
    subtitle: String = songSubtitle(song),
    /** 读屏时说点了会做什么。 */
    action: String = tr("播放"),
    onFav: (() -> Unit)? = null,
    onAdd: (() -> Unit)? = null,
    onAddToPlaylist: (() -> Unit)? = null,
    trailing: (@Composable () -> Unit)? = null
) {
    // 本地文件只在自己的设备上，分享给别人也放不了
    val share = LocalSongShareHandler.current.takeUnless { song.isLocal }
    val local = if (song.isLocal) LocalSongExtras.current else null
    val label = "${song.nm}，${songArtist(song)}" + if (local?.isMissing(song) == true) "，" + tr("不在这台手机上") else ""
    Row(
        modifier
            .fillMaxWidth()
            .padding(start = NekoSpace.lg, end = NekoSpace.xs),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Row(
            Modifier
                .weight(1f)
                .clickableRow(rowLabel = label, actionLabel = action, onClick = onPlay)
                .padding(vertical = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Artwork(
                song.pc, size = 48.dp,
                placeholder = if (song.local?.isVideo == true) Icons.Filled.OndemandVideo else Icons.Filled.MusicNote
            )
            Spacer(Modifier.width(NekoSpace.md))
            Column(Modifier.weight(1f)) {
                Text(
                    song.nm,
                    style = MaterialTheme.typography.bodyLarge,
                    color = if (playing) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.onSurface,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
                Text(
                    subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
        }
        if (onFav != null) FavoriteButton(isFav, onFav)
        trailing?.invoke()
        if (onAdd != null || onAddToPlaylist != null || share != null || local != null) {
            SongMenu(onAdd, onAddToPlaylist, share?.let { handler -> { handler(song) } }, local?.let { { it.actions(song) } })
        }
    }
}

/** 带弹跳动画的收藏按钮。 */
@Composable
fun FavoriteButton(
    isFav: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    idleTint: Color = MaterialTheme.colorScheme.onSurfaceVariant
) {
    var scale by remember { mutableFloatStateOf(1f) }
    val animated by animateFloatAsState(
        targetValue = scale,
        animationSpec = spring(dampingRatio = Spring.DampingRatioMediumBouncy, stiffness = Spring.StiffnessLow),
        label = "favorite_scale"
    )
    LaunchedEffect(isFav) {
        if (isFav) {
            scale = 1.3f
            delay(150)
            scale = 1f
        }
    }
    IconButton(
        onClick = onClick,
        modifier = modifier.toggleSemantics(tr("收藏"), if (isFav) tr("已收藏") else tr("未收藏"))
    ) {
        Icon(
            if (isFav) Icons.Filled.Favorite else Icons.Filled.FavoriteBorder,
            contentDescription = null,
            tint = if (isFav) MaterialTheme.colorScheme.primary else idleTint,
            modifier = Modifier.graphicsLayer {
                scaleX = animated
                scaleY = animated
            }
        )
    }
}

@Composable
private fun SongMenu(
    onAdd: (() -> Unit)?,
    onAddToPlaylist: (() -> Unit)?,
    onShare: (() -> Unit)?,
    /** 本地文件才有的操作，打开菜单时再去问。 */
    extras: (() -> List<LocalSongAction>)?
) {
    var open by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { open = true }) {
            Icon(
                Icons.Filled.MoreVert,
                contentDescription = tr("歌曲操作"),
                tint = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        NekoDropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            if (onAdd != null) {
                DropdownMenuItem(
                    text = { Text(tr("加入播放队列")) },
                    leadingIcon = { Icon(Icons.AutoMirrored.Filled.QueueMusic, null) },
                    onClick = { open = false; onAdd() }
                )
            }
            if (onAddToPlaylist != null) {
                DropdownMenuItem(
                    text = { Text(tr("加入歌单…")) },
                    leadingIcon = { Icon(Icons.AutoMirrored.Filled.PlaylistAdd, null) },
                    onClick = { open = false; onAddToPlaylist() }
                )
            }
            if (onShare != null) {
                DropdownMenuItem(
                    text = { Text(tr("分享…")) },
                    leadingIcon = { Icon(Icons.Filled.Share, null) },
                    onClick = { open = false; onShare() }
                )
            }
            if (open) extras?.invoke()?.forEach { extra ->
                DropdownMenuItem(
                    text = { Text(extra.label) },
                    leadingIcon = { Icon(extra.kind.icon, null) },
                    enabled = extra.enabled,
                    onClick = { open = false; extra.run() }
                )
            }
        }
    }
}

fun songKey(song: Song): String = song.source + ":" + song.hash.ifBlank { song.id.toString() }

/** 歌手；本地文件可能没写。 */
fun songArtist(song: Song): String = song.ar.ifBlank { tr("未知歌手") }

/** 歌手和来源；找不到文件的本地歌曲写明不在这台手机上。 */
@Composable
private fun songSubtitle(song: Song): String {
    val missing = LocalSongExtras.current?.isMissing(song) == true
    return "${songArtist(song)} · ${if (missing) tr("不在这台手机上") else songSourceLabel(song)}"
}

private val LocalSongAction.Kind.icon: ImageVector
    get() = when (this) {
        LocalSongAction.Kind.WATCH -> Icons.Outlined.OndemandVideo
        LocalSongAction.Kind.INFO -> Icons.Outlined.Info
        LocalSongAction.Kind.SEND -> Icons.Outlined.CloudUpload
        LocalSongAction.Kind.FETCH -> Icons.Outlined.CloudDownload
    }

fun songSourceLabel(song: Song): String = when {
    CitSource.ownSong(song) -> "Cit · " + AnimemusicRepository.label(song.providerSource)
    CitSource.handles(song) -> "Cit · " + songSourceLabel(song.copy(via = null))
    song.isLocal -> tr("本地文件")
    song.source == "netease" -> tr("网易云")
    song.source == "kugou" -> tr("酷狗")
    song.source == BiliMusic.SOURCE -> tr("B站")
    song.source.startsWith("animemusic-") -> tr("内置插件·{source}", "source" to AnimemusicRepository.label(song.providerSource))
    else -> song.source
}
