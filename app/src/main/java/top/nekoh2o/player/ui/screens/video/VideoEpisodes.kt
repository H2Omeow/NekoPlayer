package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ChevronRight
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoBottomSheet
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 一集：标题和时长。分 P 和合集都用它显示。 */
private data class Episode(val title: String, val durationSec: Int)

/** 简介里的「选集」和「合集」。互动视频的分段不给用户挑，不显示。 */
@Composable
internal fun EpisodeSections(
    session: VideoSession,
    autoPlay: Boolean,
    onToggleAutoPlay: (Boolean) -> Unit,
    onOpenVideo: (String) -> Unit
) {
    val detail = session.detail ?: return
    if (detail.interactive) return
    if (detail.pages.size > 1) {
        EpisodeSection(
            title = tr("选集"),
            sheetTitle = tr("选集"),
            episodes = detail.pages.map { Episode("P${it.page} ${it.part}".trim(), it.duration) },
            current = session.pageIndex,
            autoPlay = autoPlay,
            onToggleAutoPlay = onToggleAutoPlay,
            onSelect = session::selectPage
        )
    }
    val season = detail.season
    if (season != null && session.episodeIndex >= 0) {
        EpisodeSection(
            title = tr("合集 · {title}", "title" to season.title),
            sheetTitle = season.title,
            episodes = season.episodes.map { Episode(it.title, it.durationSec) },
            current = session.episodeIndex,
            // 两块都有时开关只放在选集上
            autoPlay = autoPlay.takeIf { detail.pages.size <= 1 },
            onToggleAutoPlay = onToggleAutoPlay,
            onSelect = { index -> if (index != session.episodeIndex) onOpenVideo(season.episodes[index].bvid) }
        )
    }
}

@Composable
private fun EpisodeSection(
    title: String,
    sheetTitle: String,
    episodes: List<Episode>,
    current: Int,
    autoPlay: Boolean?,
    onToggleAutoPlay: (Boolean) -> Unit,
    onSelect: (Int) -> Unit
) {
    val colors = MaterialTheme.colorScheme
    var open by remember { mutableStateOf(false) }
    Column(Modifier.padding(bottom = NekoSpace.md)) {
        Row(
            Modifier.fillMaxWidth().padding(start = NekoSpace.lg, end = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Row(
                Modifier
                    .weight(1f)
                    .heightIn(min = 44.dp)
                    .clip(RoundedCornerShape(NekoRadius.control))
                    .clickable(role = Role.Button, onClickLabel = tr("展开")) { open = true },
                verticalAlignment = Alignment.CenterVertically
            ) {
                Text(
                    title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false)
                )
                Spacer(Modifier.width(NekoSpace.sm))
                Text(
                    "${current + 1}/${episodes.size}", style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant
                )
                Icon(Icons.Filled.ChevronRight, null, Modifier.size(18.dp), tint = colors.onSurfaceVariant)
            }
            if (autoPlay != null) AutoPlaySwitch(autoPlay, onToggleAutoPlay)
        }
        val row = rememberLazyListState(initialFirstVisibleItemIndex = current)
        LaunchedEffect(current) { row.animateScrollToItem(current) }
        LazyRow(
            state = row,
            contentPadding = PaddingValues(horizontal = NekoSpace.lg),
            horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)
        ) {
            itemsIndexed(episodes) { index, episode ->
                val selected = index == current
                Box(
                    Modifier
                        .width(140.dp)
                        .height(56.dp)
                        .clip(RoundedCornerShape(NekoRadius.control))
                        .background(if (selected) colors.primary.copy(alpha = 0.14f) else colors.surfaceContainerHigh)
                        .border(1.dp, if (selected) colors.primary else Color.Transparent, RoundedCornerShape(NekoRadius.control))
                        .clickable(role = Role.Button) { onSelect(index) }
                        .semantics { this.selected = selected }
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                    contentAlignment = Alignment.CenterStart
                ) {
                    Text(
                        episode.title,
                        style = MaterialTheme.typography.bodySmall,
                        color = if (selected) colors.primary else colors.onSurface,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis
                    )
                }
            }
        }
    }
    if (open) {
        EpisodeSheet(sheetTitle, episodes, current, onSelect = { open = false; onSelect(it) }, onDismiss = { open = false })
    }
}

@Composable
private fun AutoPlaySwitch(on: Boolean, onChange: (Boolean) -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(
            tr("自动连播"), style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        Spacer(Modifier.width(NekoSpace.xs))
        Switch(checked = on, onCheckedChange = onChange)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun EpisodeSheet(title: String, episodes: List<Episode>, current: Int, onSelect: (Int) -> Unit, onDismiss: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    NekoBottomSheet(onDismissRequest = onDismiss) {
        Text(
            "$title（${episodes.size}）",
            style = MaterialTheme.typography.titleMedium,
            modifier = Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)
        )
        LazyColumn(state = rememberLazyListState(initialFirstVisibleItemIndex = (current - 2).coerceAtLeast(0))) {
            itemsIndexed(episodes) { index, episode ->
                val selected = index == current
                val tint = if (selected) colors.primary else colors.onSurface
                Row(
                    Modifier
                        .fillMaxWidth()
                        .clickable(role = Role.Button) { onSelect(index) }
                        .semantics { this.selected = selected }
                        .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.md),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Text(
                        episode.title, style = MaterialTheme.typography.bodyMedium, color = tint,
                        maxLines = 2, overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f)
                    )
                    Spacer(Modifier.width(NekoSpace.md))
                    Text(
                        formatDuration(episode.durationSec), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant
                    )
                }
            }
        }
    }
}
