package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowBack
import androidx.compose.material.icons.filled.ArrowOutward
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.SearchOff
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.FoundArticle
import top.nekoh2o.player.data.bilibili.FoundSeason
import top.nekoh2o.player.data.bilibili.FoundUser
import top.nekoh2o.player.data.bilibili.LiveCard
import top.nekoh2o.player.data.bilibili.SearchKind
import top.nekoh2o.player.data.bilibili.SearchSuggestion
import top.nekoh2o.player.data.bilibili.VideoItem
import top.nekoh2o.player.data.bilibili.searchArticles
import top.nekoh2o.player.data.bilibili.searchLive
import top.nekoh2o.player.data.bilibili.searchSeasons
import top.nekoh2o.player.data.bilibili.searchUsers
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.ui.theme.NekoSpace
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 搜索页的输入和结果；由 VideoScreen 保管，看完视频回来结果还在。 */
@Stable
class SearchPageState(initialQuery: String, private val repo: VideoRepository, private val scope: CoroutineScope) {
    var query by mutableStateOf(initialQuery)
        private set
    var submitted by mutableStateOf("")
        private set
    /** 正在看哪一类结果。每一类的内容、排序和滚动位置各管各的，换过去才加载。 */
    var kind by mutableStateOf(SearchKind.VIDEO)
        private set
    private val orders = mutableStateMapOf<SearchKind, String>()
    val order: String get() = orderOf(kind)
    private fun orderOf(kind: SearchKind) = orders[kind] ?: kind.orders.firstOrNull()?.second.orEmpty()
    var duration by mutableStateOf(0)
        private set
    var suggestions by mutableStateOf<List<SearchSuggestion>>(emptyList())
        private set
    var hotWords by mutableStateOf<List<String>>(emptyList())
        private set
    /** 正在改关键词：有推荐时盖住旧结果。 */
    var editing by mutableStateOf(true)
        private set
    val results = Paged<VideoItem>(scope, { it.bvid }) { page ->
        repo.search(submitted, page, orderOf(SearchKind.VIDEO), duration).let { it.items to (it.hasMore && it.items.isNotEmpty()) }
    }
    val rooms = Paged<LiveCard>(scope, { it.roomId }) { page -> repo.api.searchLive(submitted, page, orderOf(SearchKind.LIVE)) }
    val users = Paged<FoundUser>(scope, { it.mid }) { page -> repo.api.searchUsers(submitted, page, orderOf(SearchKind.USER)) }
    val articles = Paged<FoundArticle>(scope, { it.id }) { page -> repo.api.searchArticles(submitted, page, orderOf(SearchKind.ARTICLE)) }
    val bangumi = Paged<FoundSeason>(scope, { it.id }) { page -> repo.api.searchSeasons(SearchKind.BANGUMI, submitted, page) }
    val films = Paged<FoundSeason>(scope, { it.id }) { page -> repo.api.searchSeasons(SearchKind.FILM, submitted, page) }
    private val all get() = listOf(results, rooms, users, articles, bangumi, films)
    val current: Paged<*> get() = all[kind.ordinal]
    private var suggestJob: Job? = null

    init {
        if (initialQuery.isNotBlank()) submit(initialQuery)
        else scope.launch { attempt { repo.searchSquare() }.onSuccess { hotWords = it } }
    }

    fun type(text: String) {
        query = text
        editing = true
        // 换了输入就不要旧请求的结果，慢的那次回来晚了也不会盖掉新的
        suggestJob?.cancel()
        val term = text.trim()
        if (term.isEmpty()) {
            suggestions = emptyList()
            submitted = ""
            return
        }
        suggestJob = scope.launch {
            delay(150)
            // 推荐取不到不影响搜索，不提示
            suggestions = attempt { repo.suggest(term) }.getOrDefault(emptyList())
        }
    }

    fun submit(text: String) {
        val term = text.trim()
        if (term.isEmpty()) return
        suggestJob?.cancel()
        suggestions = emptyList()
        editing = false
        query = term
        submitted = term
        all.forEach { it.reset(); it.scroll.requestScrollToItem(0) }
        current.loadMore()
    }

    fun show(next: SearchKind) {
        kind = next
        if (submitted.isNotBlank()) current.start()
    }

    fun sortBy(next: String) {
        if (next == order) return
        orders[kind] = next
        current.reload()
    }

    fun limitDuration(next: Int) {
        if (next == duration) return
        duration = next
        results.reload()
    }
}

@OptIn(androidx.compose.foundation.layout.ExperimentalLayoutApi::class)
@Composable
fun VideoSearchScreen(
    state: SearchPageState,
    onBack: () -> Unit,
    onOpenVideo: (String) -> Unit,
    onOpenUp: (Long) -> Unit,
    onOpenRoom: (Long) -> Unit = {},
    onOpenArticle: (Long) -> Unit = {}
) {
    val keyboard = LocalSoftwareKeyboardController.current
    val focus = remember { FocusRequester() }
    val query = state.query
    val results = state.current
    val open = SearchOpen(onOpenVideo, onOpenUp, onOpenRoom, onOpenArticle)
    val submit = { text: String -> state.submit(text); keyboard?.hide(); Unit }
    LaunchedEffect(Unit) { if (state.submitted.isBlank()) runCatching { focus.requestFocus() } }
    LoadMoreNearEnd(results.scroll) { if (results.loaded && results.error == null) results.loadMore() }

    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier
                .fillMaxWidth()
                .padding(horizontal = NekoSpace.sm, vertical = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            IconButton(onClick = onBack) {
                Icon(Icons.Filled.ArrowBack, tr("返回"), tint = MaterialTheme.colorScheme.onSurface)
            }
            TextField(
                value = query,
                onValueChange = state::type,
                placeholder = { Text(tr("搜索视频、直播、用户和专栏"), style = MaterialTheme.typography.bodySmall) },
                leadingIcon = { Icon(Icons.Filled.Search, null, tint = MaterialTheme.colorScheme.onSurfaceVariant) },
                trailingIcon = {
                    if (query.isNotEmpty()) {
                        IconButton(onClick = { state.type("") }) {
                            Icon(Icons.Filled.Close, tr("清除"), tint = MaterialTheme.colorScheme.onSurfaceVariant)
                        }
                    }
                },
                singleLine = true,
                shape = RoundedCornerShape(50),
                colors = TextFieldDefaults.colors(
                    focusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                    unfocusedContainerColor = MaterialTheme.colorScheme.surfaceContainerHigh,
                    focusedIndicatorColor = androidx.compose.ui.graphics.Color.Transparent,
                    unfocusedIndicatorColor = androidx.compose.ui.graphics.Color.Transparent
                ),
                keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
                keyboardActions = KeyboardActions(onSearch = { submit(query) }),
                modifier = Modifier.weight(1f).focusRequester(focus)
            )
        }

        if (state.editing && state.suggestions.isNotEmpty()) {
            LazyColumn(Modifier.fillMaxSize()) {
                items(state.suggestions, key = { it.value }) { word ->
                    SuggestionRow(word, onSearch = { submit(word.value) }, onFill = { state.type(word.value) })
                }
            }
            return@Column
        }
        // 分类和排序不跟着滚走，换类时也不会跳
        if (state.submitted.isNotBlank()) SearchFilters(state)
        LazyColumn(Modifier.fillMaxSize(), state = results.scroll) {
            if (state.submitted.isBlank()) {
                val hotWords = state.hotWords
                if (hotWords.isNotEmpty()) {
                    item {
                        Column(Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)) {
                            SectionHeader(tr("B 站热搜"))
                            FlowRow(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                hotWords.forEach { word ->
                                    Text(
                                        word,
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(50))
                                            .background(MaterialTheme.colorScheme.surfaceContainerHigh)
                                            .clickable { submit(word) }
                                            .padding(horizontal = 12.dp, vertical = 8.dp)
                                    )
                                }
                            }
                        }
                    }
                }
                item {
                    VideoEmptyState(
                        icon = Icons.Outlined.SearchOff,
                        title = tr("搜点什么"),
                        message = tr("支持关键词、UP 主名，也可以直接粘贴 BV 号")
                    )
                }
            } else {
                searchResults(state, open)
            }
        }
    }
}

/** 一行推荐词：点一下就搜，点右边的箭头先填进输入框接着改。 */
@Composable
private fun SuggestionRow(word: SearchSuggestion, onSearch: () -> Unit, onFill: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    Row(
        Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clickable(role = Role.Button, onClick = onSearch)
            .padding(start = NekoSpace.lg, end = NekoSpace.xs),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(Icons.Filled.Search, null, Modifier.size(18.dp), tint = colors.onSurfaceVariant)
        Spacer(Modifier.width(NekoSpace.md))
        Text(
            buildAnnotatedString {
                for ((part, hit) in word.parts) {
                    if (hit) withStyle(SpanStyle(color = colors.primary)) { append(part) } else append(part)
                }
            },
            style = MaterialTheme.typography.bodyLarge,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f)
        )
        IconButton(onClick = onFill) {
            Icon(
                Icons.Filled.ArrowOutward, tr("填入输入框"),
                Modifier.size(18.dp).graphicsLayer { scaleX = -1f }, tint = colors.onSurfaceVariant
            )
        }
    }
}
