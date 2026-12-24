package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import java.util.Calendar
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.bilibili.FavoriteFolder
import top.nekoh2o.player.data.bilibili.FollowedUp
import top.nekoh2o.player.data.bilibili.HistoryCursor
import top.nekoh2o.player.data.bilibili.SavedVideo
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.components.readablePage
import top.nekoh2o.player.ui.theme.NekoSpace

/** 「我的 B 站」里的四个列表，全部只读。 */
enum class LibraryKind(private val rawLabel: String) {
    HISTORY("历史记录"), FAVORITES("收藏夹"), LATER("稍后再看"), FOLLOWING("关注的 UP 主");

    val label: String get() = tr(rawLabel)
}

@Stable
class LibraryState(val kind: LibraryKind, mid: Long, private val repo: VideoRepository, private val scope: CoroutineScope) {
    private var cursor = HistoryCursor()
    var folders by mutableStateOf<List<FavoriteFolder>>(emptyList())
        private set
    var folder by mutableStateOf<FavoriteFolder?>(null)
        private set

    val videos = Paged<SavedVideo>(scope, { it.item.bvid }) { page ->
        when (kind) {
            LibraryKind.HISTORY -> {
                val result = repo.watchHistory(if (page == 1) HistoryCursor() else cursor)
                cursor = result.cursor
                result.items to result.hasMore
            }
            LibraryKind.FAVORITES -> {
                if (folders.isEmpty()) {
                    folders = repo.favoriteFolders(mid)
                    folder = folders.firstOrNull()
                }
                folder?.let { repo.favoriteVideos(it.id, page) }?.let { it.items to it.hasMore }
                    ?: (emptyList<SavedVideo>() to false)
            }
            LibraryKind.LATER -> repo.watchLater() to false
            LibraryKind.FOLLOWING -> emptyList<SavedVideo>() to false
        }
    }
    val ups = Paged<FollowedUp>(scope, { it.mid }) { page -> repo.followedUps(mid, page) }

    val list: Paged<*> get() = if (kind == LibraryKind.FOLLOWING) ups else videos

    fun open(next: FavoriteFolder) {
        if (next.id == folder?.id) return
        folder = next
        videos.reload()
    }
}

internal enum class Day { TODAY, YESTERDAY, EARLIER }

/** 按本机时区分成今天、昨天、更早。安卓 7 没有 java.time，用了会闪退。 */
internal fun dayOf(epochSec: Long, nowMs: Long): Day {
    val midnight = Calendar.getInstance().apply {
        timeInMillis = nowMs
        for (field in intArrayOf(Calendar.HOUR_OF_DAY, Calendar.MINUTE, Calendar.SECOND, Calendar.MILLISECOND)) set(field, 0)
    }
    val at = epochSec * 1000
    if (at >= midnight.timeInMillis) return Day.TODAY
    midnight.add(Calendar.DAY_OF_MONTH, -1)
    return if (at >= midnight.timeInMillis) Day.YESTERDAY else Day.EARLIER
}

@Composable
fun VideoLibraryScreen(
    state: LibraryState,
    onBack: () -> Unit,
    onOpenVideo: (String, VideoStart) -> Unit,
    onOpenUp: (Long) -> Unit
) {
    val list = state.list
    LaunchedEffect(state) { list.start() }
    LoadMoreNearEnd(list.scroll) { if (list.loaded && list.error == null) list.loadMore() }
    val music = LocalVideoMusic.current
    val playable = state.videos.items.filterNot { it.invalid }

    Column(Modifier.readablePage()) {
        DetailTopBar(state.kind.label, onBack) {
            if (music != null && playable.isNotEmpty() && state.kind in listOf(LibraryKind.FAVORITES, LibraryKind.LATER)) {
                TextButton(onClick = { music.listen(playable.map { BiliMusic.of(it.item) }) }) {
                    Icon(Icons.Filled.Headphones, null, Modifier.size(18.dp))
                    Spacer(Modifier.width(6.dp))
                    Text(tr("全部当音乐播放"))
                }
            }
        }
        if (state.folders.size > 1) {
            LazyRow(
                contentPadding = PaddingValues(horizontal = NekoSpace.lg),
                horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm),
                modifier = Modifier.padding(bottom = NekoSpace.sm)
            ) {
                items(state.folders, key = { it.id }) { folder ->
                    NekoChip(
                        label = "${folder.title} ${folder.count}",
                        selected = folder.id == state.folder?.id,
                        onClick = { state.open(folder) }
                    )
                }
            }
        }
        LazyColumn(
            Modifier.fillMaxSize(),
            state = list.scroll,
            contentPadding = PaddingValues(start = NekoSpace.lg, end = NekoSpace.lg, bottom = NekoSpace.xl)
        ) {
            when (state.kind) {
                LibraryKind.FOLLOWING -> items(state.ups.items, key = { it.mid }) { up -> UpListRow(up) { onOpenUp(up.mid) } }
                LibraryKind.HISTORY -> {
                    val now = System.currentTimeMillis()
                    for ((day, videos) in state.videos.items.groupBy { dayOf(it.viewedAt, now) }) {
                        item(key = day) {
                            SectionHeader(
                                when (day) {
                                    Day.TODAY -> tr("今天")
                                    Day.YESTERDAY -> tr("昨天")
                                    Day.EARLIER -> tr("更早")
                                }
                            )
                        }
                        savedVideos(videos, onOpenVideo, onOpenUp)
                    }
                }
                else -> savedVideos(state.videos.items, onOpenVideo, onOpenUp)
            }
            item(key = "end") { PagedEnd(list, tr("这里还没有内容")) }
        }
    }
}

private fun LazyListScope.savedVideos(
    videos: List<SavedVideo>,
    onOpenVideo: (String, VideoStart) -> Unit,
    onOpenUp: (Long) -> Unit
) = items(videos, key = { it.item.bvid }) { saved ->
    val note = when {
        saved.invalid -> tr("视频已失效")
        saved.progressSec < 0 -> tr("已看完")
        saved.progressSec > 0 -> tr("看到 {time}", "time" to formatDuration(saved.progressSec))
        else -> null
    }
    VideoListRow(
        saved.item,
        onClick = {
            // 看完的从头放；其余从上次的分 P 和位置接着放
            val start = VideoStart(saved.progressSec.coerceAtLeast(0) * 1000L, saved.cid)
            if (!saved.invalid) onOpenVideo(saved.item.bvid, if (saved.progressSec > 0) start else VideoStart())
        },
        modifier = if (saved.invalid) Modifier.alpha(0.5f) else Modifier,
        progress = saved.progress,
        onOpenUp = onOpenUp,
        note = note
    )
}

@Composable
private fun UpListRow(up: FollowedUp, onClick: () -> Unit) {
    Row(
        Modifier.fillMaxWidth().clickable(onClick = onClick).padding(vertical = NekoSpace.md),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Avatar(up.face, 46.dp)
        Spacer(Modifier.width(NekoSpace.md))
        Column(Modifier.weight(1f)) {
            Text(up.name, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            if (up.sign.isNotBlank()) Text(
                up.sign, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1, overflow = TextOverflow.Ellipsis
            )
        }
    }
}
