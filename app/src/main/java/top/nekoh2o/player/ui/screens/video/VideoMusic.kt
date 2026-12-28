package top.nekoh2o.player.ui.screens.video

import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.bilibili.VideoItem
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoDropdownMenu

/** 把视频当音乐用的入口。这里的歌单和收藏是本软件的，和 B 站收藏夹无关。 */
interface VideoMusicActions {
    /** 用 [songs] 换掉播放队列，从 [index] 的 [positionMs] 开始放。 */
    fun listen(songs: List<Song>, index: Int = 0, positionMs: Long = 0)
    /** 「听视频」：和 [listen] 一样放，并打开全屏播放器。 */
    fun openAsMusic(songs: List<Song>, index: Int, positionMs: Long)
    fun enqueue(songs: List<Song>)
    fun addToPlaylist(song: Song)
    fun toggleFavorite(song: Song)
    fun isFavorite(song: Song): Boolean
}

/** 没有提供时（预览、测试）不显示相关入口。 */
val LocalVideoMusic = staticCompositionLocalOf<VideoMusicActions?> { null }

/** 视频卡片长按菜单。 */
@Composable
internal fun VideoCardMenu(item: VideoItem, expanded: Boolean, onDismiss: () -> Unit, onOpenUp: ((Long) -> Unit)?) {
    val music = LocalVideoMusic.current
    NekoDropdownMenu(expanded = expanded, onDismissRequest = onDismiss) {
        if (music != null) {
            DropdownMenuItem(
                text = { Text(tr("当音乐播放")) },
                leadingIcon = { Icon(Icons.Filled.Headphones, null) },
                onClick = { onDismiss(); music.listen(listOf(BiliMusic.of(item))) }
            )
            DropdownMenuItem(
                text = { Text(tr("加入播放列表")) },
                leadingIcon = { Icon(Icons.AutoMirrored.Filled.QueueMusic, null) },
                onClick = { onDismiss(); music.enqueue(listOf(BiliMusic.of(item))) }
            )
            DropdownMenuItem(
                text = { Text(tr("添加到歌单")) },
                leadingIcon = { Icon(Icons.AutoMirrored.Filled.PlaylistAdd, null) },
                onClick = { onDismiss(); music.addToPlaylist(BiliMusic.of(item)) }
            )
        }
        if (onOpenUp != null && item.upMid != 0L) {
            DropdownMenuItem(text = { Text(tr("查看 UP 主")) }, onClick = { onDismiss(); onOpenUp(item.upMid) })
        }
        VideoFeedbackEntries(item, onDismiss)
    }
}
