package top.nekoh2o.player.ui.social

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.Explore
import androidx.compose.material3.*
import androidx.compose.material3.pulltorefresh.PullToRefreshBox
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import top.nekoh2o.player.data.social.SocialDiscoverResp
import top.nekoh2o.player.data.social.SocialHotSong
import top.nekoh2o.player.data.social.SocialPlaylist
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.SectionHeader
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 发现：上面搜人；没在搜的时候，下面是大家在听的歌、热门歌单和最近活跃的人。 */
@Composable
internal fun DiscoverTab(social: SocialViewModel, state: SocialUiState) {
    var query by rememberSaveable { mutableStateOf("") }
    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.fillMaxWidth().padding(NekoSpace.md),
            verticalAlignment = Alignment.CenterVertically
        ) {
            OutlinedTextField(
                value = query,
                onValueChange = {
                    query = it.take(64)
                    if (query.isBlank()) social.clearSearch()
                },
                modifier = Modifier.weight(1f),
                placeholder = { Text(tr("搜索用户名或昵称"), maxLines = 1, overflow = TextOverflow.Ellipsis) },
                leadingIcon = { Icon(Icons.Filled.Search, contentDescription = null) },
                trailingIcon = if (query.isEmpty()) null else {
                    {
                        IconButton(onClick = { query = ""; social.clearSearch() }) {
                            Icon(Icons.Filled.Close, contentDescription = tr("清空"))
                        }
                    }
                },
                singleLine = true,
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { social.search(query) }),
                shape = RoundedCornerShape(NekoRadius.card)
            )
            Spacer(Modifier.width(NekoSpace.sm))
            Button(onClick = { social.search(query) }, enabled = !state.searching) {
                Text(tr("搜索"))
            }
        }
        if (state.searching) LinearProgressIndicator(Modifier.fillMaxWidth())
        when {
            state.searchResults.isNotEmpty() -> LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
                items(state.searchResults, key = { it.id }) { PersonRow(social, state, it) }
            }
            query.isNotBlank() || state.searchNote != null -> EmptyState(
                Icons.Filled.Search,
                state.searchNote ?: tr("发现用户"),
                description = tr("输入至少 2 个字符，找到朋友后可以关注或私信。")
            )
            else -> Recommendations(social, state)
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Recommendations(social: SocialViewModel, state: SocialUiState) {
    val found = state.discover
    if (found == null) {
        val error = state.discoverError ?: return SocialLoading()
        return SocialFailure(error, social.community::loadDiscover)
    }
    PullToRefreshBox(
        isRefreshing = state.discoverLoading,
        onRefresh = social.community::loadDiscover,
        modifier = Modifier.fillMaxSize()
    ) {
        LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
            if (found.isEmpty) item(key = "empty") {
                EmptyState(
                    Icons.Outlined.Explore, tr("这里还没有内容"),
                    description = tr("等大家听歌、公开歌单、发动态以后，这里就会有推荐。你可以先在上面搜索认识的人。")
                )
            }
            blocks(social, state, found)
        }
    }
}

private fun LazyListScope.blocks(
    social: SocialViewModel,
    state: SocialUiState,
    found: SocialDiscoverResp
) {
    if (found.songs.isNotEmpty()) {
        item(key = "songs") { Title(tr("大家最近在听")) }
        itemsIndexed(found.songs, key = { index, _ -> "song$index" }) { _, entry -> HotSongRow(social, entry) }
    }
    if (found.playlists.isNotEmpty()) {
        item(key = "playlists") { Title(tr("热门歌单")) }
        items(found.playlists, key = { "p" + it.id }) { playlist ->
            Box(Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)) {
                PlaylistLine(playlist, detail = hotPlaylistDetail(playlist)) { social.openPlaylist(playlist.id) }
            }
        }
    }
    if (found.people.isNotEmpty()) {
        item(key = "people") { Title(tr("最近活跃的人")) }
        items(found.people, key = { "u" + it.id }) { person ->
            PersonRow(social, state, person, detail = person.recent?.nm?.takeIf { it.isNotBlank() }?.let { tr("最近在听 {title}", "title" to it) })
        }
    }
}

/** 几首歌、谁的、多少人赞。 */
private fun hotPlaylistDetail(playlist: SocialPlaylist): String = listOfNotNull(
    tr("{count} 首歌曲", "count" to playlist.count),
    playlist.owner?.displayName,
    playlist.likes.takeIf { it > 0 }?.let { tr("{count} 人赞过", "count" to it) }
).joinToString(" · ")

@Composable
private fun HotSongRow(social: SocialViewModel, entry: SocialHotSong) {
    val song = entry.song ?: return
    SongLine(
        song,
        Modifier.fillMaxWidth().clickable(onClickLabel = tr("播放")) { social.play(song) }
            .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
        detail = entry.listeners.takeIf { it > 0 }?.let { tr("{count} 人听过", "count" to it) }
    )
}

@Composable
private fun Title(text: String) =
    SectionHeader(text, Modifier.padding(start = NekoSpace.lg, end = NekoSpace.lg, top = NekoSpace.md, bottom = NekoSpace.xs))
