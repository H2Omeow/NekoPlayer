package top.nekoh2o.player.ui.social

import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.PersonAdd
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.social.SocialListening
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.theme.NekoSpace

/** 动态：最上面能自己发，下面是关注的人在做什么。往下拉刷新，翻到底接着读更早的。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun FeedTab(social: SocialViewModel, state: SocialUiState) {
    val blank = state.feed.isEmpty() && state.listening.isEmpty()
    if (blank && state.feedLoading) return SocialLoading()
    PullToRefreshBox(
        isRefreshing = state.feedLoading,
        onRefresh = { social.loadFeed() },
        modifier = Modifier.fillMaxSize()
    ) {
        LazyColumn(
            Modifier.fillMaxSize(),
            contentPadding = PaddingValues(NekoSpace.md),
            verticalArrangement = Arrangement.spacedBy(NekoSpace.md)
        ) {
            item(key = "post") {
                FilledTonalButton(onClick = social.community::openPost, modifier = Modifier.fillMaxWidth()) {
                    Icon(Icons.Outlined.Edit, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(NekoSpace.sm))
                    Text(tr("发动态"))
                }
            }
            if (blank) item(key = "blank") {
                val error = state.feedError
                if (error != null) SocialFailure(error) { social.loadFeed() }
                else EmptyState(
                    Icons.Filled.PersonAdd, tr("还没有动态"),
                    description = tr("去「发现」关注喜欢的人。他们发的动态、正在听的歌、分享、收藏和评论都会出现在这里。")
                )
            }
            if (state.listening.isNotEmpty()) item(key = "listening") { ListeningStrip(social, state.listening) }
            items(state.feed, key = { it.id }) { ItemCard(social, state, it) }
            if (state.feedMore && state.feed.isNotEmpty()) item(key = "more") {
                Box(Modifier.fillMaxWidth().padding(NekoSpace.md), contentAlignment = Alignment.Center) {
                    if (state.feedMoreError != null) {
                        TextButton(onClick = social.community::loadMoreFeed) { Text(tr("没读出来，点这里重试")) }
                    } else {
                        // 露出来了就接着读下一页
                        LaunchedEffect(state.feed.last().id, state.feedLoading, state.feedLoadingMore) {
                            social.community.loadMoreFeed()
                        }
                        CircularProgressIndicator()
                    }
                }
            }
        }
    }
}

/** 关注的人正在听的歌，点一下一起听。 */
@Composable
private fun ListeningStrip(social: SocialViewModel, entries: List<SocialListening>) {
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        Text(tr("正在听"), style = MaterialTheme.typography.titleSmall)
        LazyRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            items(entries, key = { it.user?.id.orEmpty() }) { entry -> ListeningCard(social, entry, Modifier.width(220.dp)) }
        }
    }
}
