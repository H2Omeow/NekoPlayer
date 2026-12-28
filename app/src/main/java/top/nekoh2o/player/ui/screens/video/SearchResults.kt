package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.RowScope
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDropDown
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.bilibili.FoundArticle
import top.nekoh2o.player.data.bilibili.FoundSeason
import top.nekoh2o.player.data.bilibili.FoundUser
import top.nekoh2o.player.data.bilibili.LiveCard
import top.nekoh2o.player.data.bilibili.SEARCH_DURATIONS
import top.nekoh2o.player.data.bilibili.SearchKind
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.NekoDropdownMenu
import top.nekoh2o.player.ui.screens.video.live.LiveBadge
import top.nekoh2o.player.ui.screens.video.live.LiveCover
import top.nekoh2o.player.ui.screens.video.live.openInBrowser
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 搜索结果点开去哪。 */
class SearchOpen(
    val video: (String) -> Unit,
    val up: (Long) -> Unit,
    val room: (Long) -> Unit,
    val article: (Long) -> Unit
)

/** 分类一行，排序和时长一行。 */
@Composable
internal fun SearchFilters(state: SearchPageState) {
    val colors = MaterialTheme.colorScheme
    Column {
        Row(
            Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = NekoSpace.lg, vertical = NekoSpace.xs),
            horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)
        ) { for (kind in SearchKind.entries) VideoChip(tr(kind.label), state.kind == kind) { state.show(kind) } }
        if (state.kind.orders.isNotEmpty()) Row(
            Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()).padding(horizontal = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            val order = state.order
            for ((label, value) in state.kind.orders) Text(
                tr(label),
                style = MaterialTheme.typography.labelLarge,
                color = if (order == value) colors.primary else colors.onSurfaceVariant,
                fontWeight = if (order == value) FontWeight.SemiBold else FontWeight.Normal,
                modifier = Modifier
                    .clip(RoundedCornerShape(NekoRadius.control))
                    .clickable(role = Role.Button) { state.sortBy(value) }
                    .padding(horizontal = 10.dp, vertical = 10.dp)
            )
            if (state.kind == SearchKind.VIDEO) DurationMenu(state)
        }
        HorizontalDivider(color = colors.outline.copy(alpha = 0.15f))
    }
}

@Composable
private fun DurationMenu(state: SearchPageState) {
    var open by remember { mutableStateOf(false) }
    val chosen = state.duration
    val color = if (chosen == 0) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.primary
    Box {
        Row(
            Modifier.clip(RoundedCornerShape(NekoRadius.control)).clickable(role = Role.Button) { open = true }
                .padding(start = 10.dp, top = 8.dp, bottom = 8.dp, end = 4.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Text(tr(SEARCH_DURATIONS.first { it.second == chosen }.first), style = MaterialTheme.typography.labelLarge, color = color)
            Icon(Icons.Filled.ArrowDropDown, null, tint = color)
        }
        NekoDropdownMenu(open, { open = false }) {
            for ((label, value) in SEARCH_DURATIONS) DropdownMenuItem(
                text = { Text(tr(label), color = if (value == chosen) MaterialTheme.colorScheme.primary else Color.Unspecified) },
                onClick = { open = false; state.limitDuration(value) }
            )
        }
    }
}

internal fun LazyListScope.searchResults(state: SearchPageState, open: SearchOpen) {
    val padded = Modifier.padding(horizontal = NekoSpace.lg)
    when (state.kind) {
        SearchKind.VIDEO -> items(state.results.items, key = { it.bvid }) {
            VideoListRow(it, onClick = { open.video(it.bvid) }, onOpenUp = open.up, modifier = padded)
        }
        SearchKind.LIVE -> items(state.rooms.items, key = { it.roomId }) { RoomRow(it, padded) { open.room(it.roomId) } }
        SearchKind.USER -> items(state.users.items, key = { it.mid }) { UserRow(it, open) }
        SearchKind.ARTICLE -> items(state.articles.items, key = { it.id }) { ArticleRow(it, padded) { open.article(it.id) } }
        SearchKind.BANGUMI -> items(state.bangumi.items, key = { it.id }) { SeasonRow(it, padded) }
        SearchKind.FILM -> items(state.films.items, key = { it.id }) { SeasonRow(it, padded) }
    }
    item {
        PagedEnd(
            state.current,
            when (state.kind) {
                SearchKind.VIDEO -> tr("没有找到相关视频")
                SearchKind.LIVE -> tr("没有找到相关直播")
                SearchKind.USER -> tr("没有找到相关用户")
                SearchKind.ARTICLE -> tr("没有找到相关专栏")
                SearchKind.BANGUMI -> tr("没有找到相关番剧")
                SearchKind.FILM -> tr("没有找到相关影视")
            }
        )
    }
}

@Composable
private fun CardRow(modifier: Modifier, onClick: () -> Unit, content: @Composable RowScope.() -> Unit) = Row(
    modifier.fillMaxWidth().clip(RoundedCornerShape(NekoRadius.card)).clickable(role = Role.Button, onClick = onClick).padding(vertical = NekoSpace.sm),
    content = content
)

@Composable
private fun Title(text: String, lines: Int = 2) = Text(
    text, style = MaterialTheme.typography.bodyLarge, fontWeight = FontWeight.Medium, maxLines = lines, overflow = TextOverflow.Ellipsis
)

@Composable
private fun Note(text: String, modifier: Modifier = Modifier, lines: Int = 1) {
    if (text.isNotEmpty()) Text(
        text, modifier, style = MaterialTheme.typography.bodySmall, color = MaterialTheme.colorScheme.onSurfaceVariant,
        maxLines = lines, overflow = TextOverflow.Ellipsis
    )
}

@Composable
private fun RoomRow(room: LiveCard, modifier: Modifier, onClick: () -> Unit) = CardRow(modifier, onClick) {
    LiveCover(room, Modifier.width(142.dp))
    Spacer(Modifier.width(NekoSpace.md))
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
        Title(room.title)
        Note(room.uname)
        Note(room.area)
    }
}

@Composable
private fun UserRow(user: FoundUser, open: SearchOpen) = Row(
    Modifier.fillMaxWidth().clickable(role = Role.Button, onClickLabel = tr("打开主页")) { open.up(user.mid) }
        .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.md),
    verticalAlignment = Alignment.CenterVertically
) {
    Avatar(user.face, 52.dp)
    Spacer(Modifier.width(NekoSpace.md))
    Column(Modifier.weight(1f)) {
        Title(user.name, 1)
        Note(
            listOf(
                tr("{count} 粉丝", "count" to formatCount(user.fans)), tr("{count} 个视频", "count" to user.videos)
            ).joinToString(" · ")
        )
        Note(user.official.ifEmpty { user.sign })
    }
    if (user.liveRoom != 0L) Box(
        Modifier.heightIn(min = 40.dp).clip(RoundedCornerShape(NekoRadius.control)).clickable(role = Role.Button) { open.room(user.liveRoom) }
            .padding(horizontal = NekoSpace.sm),
        contentAlignment = Alignment.Center
    ) { LiveBadge() }
}

@Composable
private fun ArticleRow(article: FoundArticle, modifier: Modifier, onClick: () -> Unit) = CardRow(modifier, onClick) {
    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
        Title(article.title)
        Note(article.summary, lines = 2)
        Note(
            listOf(
                article.author, tr("{count} 阅读", "count" to formatCount(article.views)), tr("{count} 点赞", "count" to formatCount(article.likes))
            ).filter { it.isNotEmpty() }.joinToString(" · ")
        )
    }
    if (article.cover.isNotEmpty()) {
        Spacer(Modifier.width(NekoSpace.md))
        Picture(article.cover, 110f, 4f / 3f)
    }
}

@Composable
private fun SeasonRow(season: FoundSeason, modifier: Modifier) {
    val context = LocalContext.current
    CardRow(modifier, { openInBrowser(context, season.link) }) {
        Picture(season.cover, 84f, 3f / 4f)
        Spacer(Modifier.width(NekoSpace.md))
        Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
            Title(season.title)
            Note(listOf(season.type, season.about).filter { it.isNotEmpty() }.joinToString(" · "))
            Note(listOf(if (season.score.isEmpty()) "" else tr("{score} 分", "score" to season.score), season.progress).filter { it.isNotEmpty() }.joinToString(" · "))
            Note(season.desc, lines = 2)
            Text(tr("到 B 站观看"), style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.primary)
        }
    }
}

@Composable
private fun Picture(url: String, width: Float, ratio: Float) = Box(
    Modifier.width(width.dp).aspectRatio(ratio).clip(RoundedCornerShape(NekoRadius.cover)).background(MaterialTheme.colorScheme.surfaceContainerHigh)
) { biliImage(biliThumbnail(url, 320), Modifier.fillMaxSize()) }
