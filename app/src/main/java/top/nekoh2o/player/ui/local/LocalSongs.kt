package top.nekoh2o.player.ui.local

import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import top.nekoh2o.player.data.local.isLocal
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.InlineNotice
import top.nekoh2o.player.ui.theme.NekoSpace

/** 一个列表里要处理的本地歌曲：[missing] 不在这台手机上，[unsent] 还没传过云存储，传上去别的设备就能下载。 */
data class LocalSongs(val missing: List<Song>, val unsent: List<Song>)

fun LocalMediaState.within(songs: List<Song>): LocalSongs {
    if (!library.loaded) return LocalSongs(emptyList(), emptyList())
    val lost = missing.mapTo(HashSet()) { it.hash }
    val (away, here) = songs.filter { it.isLocal }.distinctBy { it.hash }.partition { it.hash in lost }
    return LocalSongs(away, here.filter { it.local?.cloudId?.isEmpty() == true && it.hash !in sending })
}

@Composable
fun MissingSongsNotice(songs: List<Song>, onFind: (List<Song>) -> Unit) = InlineNotice(
    tr("有 {count} 首本地歌曲不在这台手机上，播放时会跳过。", "count" to songs.size),
    Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.xs),
    action = { TextButton(onClick = { onFind(songs) }) { Text(tr("找回来")) } }
)
