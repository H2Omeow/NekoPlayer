package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.serialization.SerializationException
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.BiliHttpException
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.theme.NekoSpace

/** B 站接口的错误给用户看的说法。 */
internal fun biliError(error: Throwable): String = when {
    error is BiliHttpException && error.code in listOf(-352, -412, 412, -799) -> tr("B 站暂时限制了访问，登录后再试")
    error is BiliHttpException && error.code == -101 -> tr("登录已过期，请重新登录 B 站账号")
    // 解析不了的内容，原来的说明是给写程序的人看的
    error is SerializationException -> tr("加载失败")
    else -> error.message?.ifBlank { null } ?: tr("加载失败")
}

/** 一页一页往下加载的列表。[fetch] 给出第几页（从 1 起）的内容和后面还有没有。 */
@Stable
class Paged<T>(
    private val scope: CoroutineScope,
    private val key: (T) -> Any,
    private val fetch: suspend (page: Int) -> Pair<List<T>, Boolean>
) {
    var items by mutableStateOf<List<T>>(emptyList())
        private set
    var loading by mutableStateOf(false)
        private set
    var loaded by mutableStateOf(false)
        private set
    var hasMore by mutableStateOf(true)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    /** 滚动位置跟着列表走，看完视频回来还在原处。 */
    val scroll = LazyListState()
    private var page = 0
    private var job: Job? = null

    /** 第一次显示时加载；已经有内容就不重复请求。 */
    fun start() {
        if (!loaded && error == null) loadMore()
    }

    fun reload() {
        reset()
        loadMore()
    }

    /** 清空，等下次显示时再加载。 */
    fun reset() {
        job?.cancel()
        loading = false
        loaded = false
        hasMore = true
        error = null
        items = emptyList()
        page = 0
    }

    fun loadMore() {
        if (loading || !hasMore) return
        loading = true
        error = null
        job = scope.launch {
            attempt { fetch(page + 1) }
                .onSuccess { (next, more) ->
                    val merged = (items + next).distinctBy(key)
                    // 翻页没带回新内容就当到底了，免得空转
                    hasMore = more && merged.size > items.size
                    items = merged
                    page++
                    loaded = true
                }
                .onFailure { error = biliError(it) }
            loading = false
        }
    }
}

/** 列表末尾：加载中、出错重试、空、到底。 */
@Composable
internal fun PagedEnd(list: Paged<*>, empty: String) {
    Box(
        Modifier.fillMaxWidth().heightIn(min = 64.dp).padding(NekoSpace.lg),
        contentAlignment = Alignment.Center
    ) {
        val style = MaterialTheme.typography.bodySmall
        val color = MaterialTheme.colorScheme.onSurfaceVariant
        when {
            list.loading -> CircularProgressIndicator(Modifier.size(24.dp), strokeWidth = 2.5.dp)
            list.error != null -> TextButton(onClick = list::loadMore) {
                Text(tr("加载失败，点击重试：{reason}", "reason" to list.error.orEmpty()))
            }
            list.items.isEmpty() -> if (list.loaded) Text(empty, style = style, color = color)
            !list.hasMore -> Text(tr("— 已经到底啦 —"), style = style, color = color)
        }
    }
}
