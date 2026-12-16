package top.nekoh2o.player.ui.screens.video

import android.content.Context
import android.content.ContextWrapper
import android.content.pm.ActivityInfo
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Reply
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.toggleableState
import androidx.compose.ui.state.ToggleableState
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.bilibili.BiliAccount
import top.nekoh2o.player.data.bilibili.BiliClient
import top.nekoh2o.player.data.bilibili.BiliHttpException
import top.nekoh2o.player.data.bilibili.CommentItem
import top.nekoh2o.player.data.bilibili.DanmakuFilter
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.bilibili.PlaySource
import top.nekoh2o.player.data.bilibili.UpCard
import top.nekoh2o.player.data.bilibili.VideoDetail
import top.nekoh2o.player.data.bilibili.VideoItem
import top.nekoh2o.player.data.bilibili.VideoRelation
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.store.VideoHistoryStore
import top.nekoh2o.player.data.store.VideoSettings
import top.nekoh2o.player.data.store.WatchEntry
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.Immersive
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSolid
import top.nekoh2o.player.ui.theme.NekoSpace

/** B 站弹幕的长度上限。 */
private const val DANMAKU_MAX_LENGTH = 100

/** 默认清晰度逐级降档：播放失败一次降一档（直链失效、本机解不了 4K 等）。 */
internal fun qualityFor(base: Int, step: Int): Int {
    val order = intArrayOf(120, 112, 80, 64, 32, 16)
    val start = order.indexOfFirst { it <= base }.let { if (it < 0) order.size - 1 else it }
    return order[(start + step).coerceAtMost(order.size - 1)]
}

/** 和 runCatching 一样，但不吞掉协程取消：切到别的视频后，旧请求的结果不能再写进页面。 */
private suspend fun <T> attempt(block: suspend () -> T): Result<T> = try {
    Result.success(block())
} catch (e: CancellationException) {
    throw e
} catch (e: Exception) {
    Result.failure(e)
}

@Composable
fun VideoDetailScreen(
    bvid: String,
    startMs: Long,
    settings: VideoSettings,
    repo: VideoRepository,
    history: VideoHistoryStore,
    account: BiliAccount,
    onBack: () -> Unit,
    onOpenVideo: (String) -> Unit,
    onLogin: () -> Unit,
    onOpenDanmakuSettings: () -> Unit,
    onOpenPlayerSettings: () -> Unit,
    onToggleDanmaku: (Boolean) -> Unit,
    onProgress: (Long, Long) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val player = remember { VideoPlayerHandle() }
    var detail by remember { mutableStateOf<VideoDetail?>(null) }
    var source by remember { mutableStateOf<PlaySource?>(null) }
    var danmaku by remember { mutableStateOf<List<DanmakuItem>>(emptyList()) }
    var related by remember { mutableStateOf<List<VideoItem>>(emptyList()) }
    var upCard by remember { mutableStateOf<UpCard?>(null) }
    var comments by remember { mutableStateOf<List<CommentItem>>(emptyList()) }
    var commentCount by remember { mutableIntStateOf(0) }
    var commentsLoading by remember { mutableStateOf(true) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var fullscreen by remember { mutableStateOf(false) }
    var positionMs by remember { mutableLongStateOf(startMs) }
    var tab by remember { mutableIntStateOf(0) }
    var retryKey by remember { mutableIntStateOf(0) }
    var composing by remember { mutableStateOf(false) }
    var draft by rememberSaveable(bvid) { mutableStateOf("") }
    var sendingDanmaku by remember { mutableStateOf(false) }
    var qualityStep by remember { mutableIntStateOf(0) }
    var relation by remember { mutableStateOf(VideoRelation()) }
    var actionBusy by remember { mutableStateOf(false) }

    LaunchedEffect(bvid) {
        relation = VideoRelation()
        loading = true
        error = null
        detail = null
        source = null
        related = emptyList()
        upCard = null
        comments = emptyList()
        commentsLoading = true
        danmaku = emptyList()
        commentCount = 0
        tab = 0
        qualityStep = 0
        retryKey = 0
        composing = false
        positionMs = startMs
        attempt { repo.detail(bvid) }
            .onSuccess { d ->
                detail = d
                // 详情一到就先把页面显示出来，其余内容各自加载，谁也不等谁
                loading = false
                coroutineScope {
                    launch {
                        attempt { repo.play(bvid, d.cid, qualityFor(settings.player.defaultQuality, qualityStep)) }
                            .onSuccess { source = it }
                            .onFailure { error = tr("无法获取播放地址：{reason}", "reason" to (it.message ?: "")) }
                    }
                    launch { attempt { repo.related(bvid) }.onSuccess { list -> related = list.distinctBy { it.bvid } } }
                    launch { attempt { repo.upCard(d.owner.mid) }.onSuccess { upCard = it } }
                    launch {
                        attempt { repo.comments(d.item.aid) }
                            .onSuccess { r -> comments = r.first.distinctBy { it.rpid }; commentCount = r.second }
                        commentsLoading = false
                    }
                    launch {
                        attempt { repo.danmaku(d.cid, d.item.aid, d.item.durationSec) }
                            .onSuccess { danmaku = it }
                    }
                }
            }
            .onFailure { error = it.message ?: tr("加载失败") }
        loading = false
    }

    // 已点赞/已投币/已收藏：登录后才有意义，切换视频或登录态变化时重新取
    val relationAid = detail?.item?.aid
    LaunchedEffect(relationAid, account.isLogin) {
        relation = if (relationAid != null && account.isLogin) {
            attempt { repo.relation(relationAid) }.getOrDefault(VideoRelation())
        } else {
            VideoRelation()
        }
    }

    // 点赞/投币/收藏共用：未登录去登录，进行中不重复提交，失败时说出真实原因
    fun interact(action: String, block: suspend () -> Unit) {
        if (!account.isLogin) {
            onLogin()
            return
        }
        if (actionBusy) return
        actionBusy = true
        scope.launch {
            runCatching { block() }
                .onFailure { showToast(context, actionError(action, it)) }
            actionBusy = false
        }
    }

    fun sendDanmaku(d: VideoDetail) {
        val text = draft.trim()
        if (text.isEmpty() || sendingDanmaku) return
        val mode = if (settings.danmaku.showScroll) 1 else 5
        val atMs = player.currentPosition() ?: positionMs
        sendingDanmaku = true
        scope.launch {
            val result = runCatching {
                repo.postDanmaku(
                    cid = d.cid,
                    aid = d.item.aid,
                    content = text,
                    progressMs = atMs,
                    mode = mode,
                    fontSize = 25,
                    color = 0xFFFFFF
                )
            }
            sendingDanmaku = false
            if (result.getOrDefault(false)) {
                danmaku = danmaku + DanmakuItem(
                    id = System.currentTimeMillis(),
                    progressMs = atMs,
                    mode = mode,
                    fontSize = 25,
                    color = 0xFFFFFF,
                    content = text,
                    weight = 10
                )
                draft = ""
                composing = false
                showToast(context, tr("弹幕已发送"))
            } else {
                // 没发出去就把内容留在输入框里，不用重打
                showToast(context, result.exceptionOrNull()?.message ?: tr("发送失败"))
            }
        }
    }

    // 播放失败时换一次新直链，再失败就逐级降清晰度
    LaunchedEffect(retryKey) {
        if (retryKey == 0) return@LaunchedEffect
        val d = detail ?: return@LaunchedEffect
        if (retryKey % 2 == 1) source = null
        error = null
        attempt { repo.play(bvid, d.cid, qualityFor(settings.player.defaultQuality, qualityStep)) }
            .onSuccess { source = it }
            .onFailure { error = tr("无法获取播放地址：{reason}", "reason" to (it.message ?: "")) }
    }

    // 播放进度落盘
    LaunchedEffect(bvid, detail) {
        val d = detail ?: return@LaunchedEffect
        while (true) {
            kotlinx.coroutines.delay(3000)
            if (settings.player.rememberProgress && positionMs > 3000 && d.item.durationSec > 0) {
                history.upsert(
                    WatchEntry(
                        bvid = d.item.bvid,
                        aid = d.item.aid,
                        cid = d.cid,
                        title = d.item.title,
                        cover = d.item.cover,
                        upName = d.item.upName,
                        durationSec = d.item.durationSec,
                        positionMs = positionMs
                    )
                )
            }
        }
    }

    // 过滤结果跟着设置走：屏蔽词、弹幕开关在播放途中改了要立刻生效
    val shownDanmaku = remember(danmaku, settings.danmaku) { DanmakuFilter.apply(danmaku, settings.danmaku) }

    val activity = remember(context) { context.activity() }
    LaunchedEffect(fullscreen) { Immersive.active = fullscreen }
    // 播放页收起底部导航和迷你播放器，把空间留给内容
    DisposableEffect(Unit) {
        Immersive.videoPage = true
        onDispose {
            Immersive.videoPage = false
            Immersive.active = false
        }
    }
    DisposableEffect(fullscreen) {
        val window = activity?.window
        val controller = window?.let { WindowCompat.getInsetsController(it, it.decorView) }
        if (fullscreen) {
            activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            controller?.hide(WindowInsetsCompat.Type.systemBars())
            controller?.systemBarsBehavior =
                WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
        } else {
            activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            controller?.show(WindowInsetsCompat.Type.systemBars())
        }
        onDispose {
            activity?.requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            controller?.show(WindowInsetsCompat.Type.systemBars())
        }
    }

    BackHandler(enabled = fullscreen) { fullscreen = false }

    Box(Modifier.fillMaxSize().then(if (fullscreen) Modifier.background(Color.Black) else Modifier)) {
        val d = detail
        if (loading) {
            LoadingPlayer(onBack)
        } else if (d == null) {
            VideoEmptyState(
                icon = Icons.Outlined.ErrorOutline,
                title = tr("视频加载失败"),
                message = error,
                action = tr("返回"),
                onAction = onBack,
                modifier = Modifier.align(Alignment.Center)
            )
        } else {
            val infoList = rememberLazyListState()
            val relatedList = rememberLazyListState()
            val commentList = rememberLazyListState()
            val collapse = remember { PlayerCollapseState() }
            val collapsing by remember { derivedStateOf { collapse.fraction > 0.02f } }
            val showContinueBar by remember { derivedStateOf { collapse.fraction > 0.5f } }
            fun LazyListScope.infoItems() {
                item { UpRow(d, upCard, account, repo, scope, onLogin) }
                item { TitleBlock(d) }
                item {
                    DetailActions(
                        d = d,
                        relation = relation,
                        onLike = {
                            interact(tr("点赞")) {
                                val next = !relation.liked
                                repo.like(d.item.aid, next)
                                relation = relation.copy(liked = next)
                                detail = d.copy(stat = d.stat.copy(like = (d.stat.like + if (next) 1 else -1).coerceAtLeast(0)))
                            }
                        },
                        onCoin = {
                            if (relation.coins >= 2) {
                                showToast(context, tr("这个视频已经投满 2 个币了"))
                            } else {
                                interact(tr("投币")) {
                                    repo.coin(d.item.aid)
                                    // 投币接口带 select_like=1，会顺带点赞
                                    val newlyLiked = !relation.liked
                                    relation = relation.copy(coins = relation.coins + 1, liked = true)
                                    detail = d.copy(
                                        stat = d.stat.copy(
                                            coin = d.stat.coin + 1,
                                            like = d.stat.like + if (newlyLiked) 1 else 0
                                        )
                                    )
                                    showToast(context, tr("{action}成功", "action" to tr("投币")))
                                }
                            }
                        },
                        onFavorite = {
                            interact(tr("收藏")) {
                                val next = !relation.favorited
                                repo.favorite(d.item.aid, next)
                                relation = relation.copy(favorited = next)
                                detail = d.copy(stat = d.stat.copy(favorite = (d.stat.favorite + if (next) 1 else -1).coerceAtLeast(0)))
                                showToast(context, if (next) tr("已收藏到默认收藏夹") else tr("已取消收藏"))
                            }
                        },
                        onShare = {
                            val url = "https://www.bilibili.com/video/" + d.item.bvid
                            val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                            cm.setPrimaryClip(android.content.ClipData.newPlainText("NekoPlayer", url))
                            showToast(context, tr("已复制链接"))
                        }
                    )
                }
            }

            fun LazyListScope.relatedItems() {
                items(related, key = { it.bvid }) { item ->
                    VideoListRow(
                        item,
                        onClick = { onOpenVideo(item.bvid) },
                        modifier = Modifier.padding(horizontal = NekoSpace.lg)
                    )
                }
            }

            fun LazyListScope.commentItems() {
                if (comments.isEmpty()) {
                    item {
                        if (commentsLoading) {
                            Box(Modifier.fillMaxWidth().padding(NekoSpace.xl), contentAlignment = Alignment.Center) {
                                CircularProgressIndicator(Modifier.size(28.dp), strokeWidth = 3.dp)
                            }
                        } else {
                            Text(
                                tr("还没有评论，或评论加载失败"),
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                                modifier = Modifier.padding(NekoSpace.lg)
                            )
                        }
                    }
                } else {
                    items(comments, key = { it.rpid }) { CommentRow(it) }
                }
            }

            CollapsingPlayerLayout(
                state = collapse,
                collapsible = player.paused,
                fullscreen = fullscreen,
                player = {
                    VideoPlayerBox(
                        source = source,
                        title = d.item.title,
                        danmaku = shownDanmaku,
                        danmakuSettings = settings.danmaku,
                        playerSettings = settings.player,
                        startPositionMs = startMs,
                        fullscreen = fullscreen,
                        onToggleFullscreen = { fullscreen = !fullscreen },
                        onBack = { if (fullscreen) fullscreen = false else onBack() },
                        onEnded = {
                            if (settings.player.autoPlayNext && related.isNotEmpty()) {
                                onOpenVideo(related.first().bvid)
                            }
                        },
                        onSelectQuality = { qn ->
                            scope.launch {
                                runCatching { repo.play(bvid, d.cid, qn) }
                                    .onSuccess { source = it }
                                    .onFailure { showToast(context, it.message ?: tr("切换清晰度失败")) }
                            }
                        },
                        onProgress = { pos, _ -> positionMs = pos; onProgress(pos, d.item.durationSec * 1000L) },
                        onFatalError = {
                            if (qualityStep < 3) {
                                qualityStep += 1
                                retryKey += 1
                            }
                        },
                        loadError = error.takeIf { source == null },
                        onRetryLoad = { retryKey += 1 },
                        onToggleDanmaku = onToggleDanmaku,
                        onOpenDanmakuSettings = onOpenDanmakuSettings,
                        onOpenPlayerSettings = onOpenPlayerSettings,
                        handle = player,
                        collapsing = collapsing && !fullscreen,
                        modifier = Modifier.fillMaxSize()
                    )
                    if (showContinueBar && !fullscreen) {
                        ContinueBar(
                            ended = player.ended,
                            onBack = onBack,
                            onResume = player::resume,
                            modifier = Modifier
                                .fillMaxSize()
                                .graphicsLayer { alpha = ((collapse.fraction - 0.5f) / 0.4f).coerceIn(0f, 1f) }
                        )
                    }
                },
                details = {
                    LazyColumn(Modifier.fillMaxSize(), infoList, PaddingValues(bottom = NekoSpace.xl)) { infoItems() }
                },
                tabs = { twoPane ->
                    DetailTabs(
                        labels = listOf(
                            if (twoPane) tr("相关推荐") else tr("简介"),
                            tr("评论 {count}", "count" to formatCount(commentCount.toLong()))
                        ),
                        tab = tab,
                        danmakuOn = settings.danmaku.enabled,
                        onSelect = { tab = it },
                        onCompose = { if (account.isLogin) composing = true else onLogin() },
                        onToggleDanmaku = onToggleDanmaku,
                        onOpenDanmakuSettings = onOpenDanmakuSettings
                    )
                }
            ) { twoPane, padding ->
                LazyColumn(
                    state = when {
                        tab == 1 -> commentList
                        twoPane -> relatedList
                        else -> infoList
                    },
                    contentPadding = padding,
                    modifier = Modifier.fillMaxSize()
                ) {
                    when {
                        tab == 1 -> commentItems()
                        twoPane -> relatedItems()
                        else -> {
                            infoItems()
                            // 推荐直接接在操作栏下面，点进视频就能看到，不用再切标签
                            if (related.isNotEmpty()) {
                                item {
                                    HorizontalDivider(
                                        Modifier.padding(bottom = NekoSpace.sm),
                                        color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.5f)
                                    )
                                }
                                relatedItems()
                            }
                        }
                    }
                }
            }
            if (composing && !fullscreen) {
                DanmakuComposer(
                    text = draft,
                    onTextChange = { draft = it.take(DANMAKU_MAX_LENGTH) },
                    sending = sendingDanmaku,
                    onSend = { sendDanmaku(d) },
                    onOpenSettings = onOpenDanmakuSettings,
                    onDismiss = { composing = false }
                )
            }
        }
    }
}

private fun Context.activity(): ComponentActivity? {
    var ctx: Context? = this
    while (ctx is ContextWrapper) {
        if (ctx is ComponentActivity) return ctx
        ctx = ctx.baseContext
    }
    return null
}

private fun showToast(context: Context, message: String) {
    Toast.makeText(context, message, Toast.LENGTH_SHORT).show()
}

/** 把互动失败翻译成用户能据此行动的话，而不是一律「请先登录」。 */
private fun actionError(action: String, error: Throwable): String {
    val e = error as? BiliHttpException
    return when {
        e == null -> tr("{action}失败，请检查网络后重试", "action" to action)
        e.code == BiliClient.CODE_NO_CSRF ->
            tr("当前登录信息缺少 bili_jct，无法{action}。请改用扫码登录，或重新导入完整 Cookie", "action" to action)
        e.code == -101 || e.code == -111 -> tr("登录状态已失效，请重新登录 B 站账号")
        e.message.isNotBlank() -> tr("{action}失败：{reason}", "action" to action, "reason" to e.message)
        else -> tr("{action}失败，请检查网络后重试", "action" to action)
    }
}

/** 详情还没回来时先占住播放器的位置，返回键一直可用。 */
@Composable
private fun LoadingPlayer(onBack: () -> Unit) {
    BoxWithConstraints(Modifier.fillMaxSize()) {
        Box(Modifier.size(expandedPlayerSize(maxWidth, maxHeight)).background(Color.Black)) {
            IconButton(onClick = onBack, modifier = Modifier.padding(horizontal = 4.dp, vertical = 2.dp)) {
                Icon(Icons.Filled.ArrowBackIosNew, tr("返回"), tint = Color.White, modifier = Modifier.size(18.dp))
            }
            CircularProgressIndicator(
                strokeWidth = 3.dp,
                modifier = Modifier.align(Alignment.Center).size(36.dp)
            )
        }
    }
}

// ==================== 标签行与发弹幕 ====================

/** 左边是标签（两栏时是「相关推荐 / 评论」，平时是「简介 / 评论」），右边是发弹幕入口和弹幕开关（长按开关进弹幕设置）。 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun DetailTabs(
    labels: List<String>,
    tab: Int,
    danmakuOn: Boolean,
    onSelect: (Int) -> Unit,
    onCompose: () -> Unit,
    onToggleDanmaku: (Boolean) -> Unit,
    onOpenDanmakuSettings: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxSize()) {
        Row(
            Modifier.weight(1f).fillMaxWidth().padding(start = NekoSpace.xs, end = NekoSpace.md),
            verticalAlignment = Alignment.CenterVertically
        ) {
            labels.forEachIndexed { i, label ->
                val selected = tab == i
                Column(
                    Modifier
                        .fillMaxHeight()
                        .clip(RoundedCornerShape(NekoRadius.control))
                        .selectable(selected = selected, role = Role.Tab, onClick = { onSelect(i) })
                        .padding(horizontal = NekoSpace.md),
                    horizontalAlignment = Alignment.CenterHorizontally
                ) {
                    Spacer(Modifier.height(3.dp).weight(1f))
                    Text(
                        label,
                        style = MaterialTheme.typography.titleSmall,
                        color = if (selected) colors.primary else colors.onSurfaceVariant,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                        maxLines = 1
                    )
                    Box(Modifier.weight(1f), contentAlignment = Alignment.BottomCenter) {
                        Box(
                            Modifier
                                .width(28.dp)
                                .height(3.dp)
                                .clip(RoundedCornerShape(50))
                                .background(if (selected) colors.primary else Color.Transparent)
                        )
                    }
                }
            }
            Spacer(Modifier.width(NekoSpace.sm).weight(1f))
            Box(
                Modifier
                    .fillMaxHeight()
                    .clickable(role = Role.Button, onClick = onCompose)
                    .padding(vertical = 8.dp)
                    .clip(RoundedCornerShape(topStart = 16.dp, bottomStart = 16.dp))
                    .background(colors.onSurface.copy(alpha = 0.1f))
                    .padding(start = 14.dp, end = 12.dp),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    tr("点我发弹幕"),
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            Spacer(Modifier.width(1.dp))
            Box(
                Modifier
                    .fillMaxHeight()
                    .combinedClickable(
                        role = Role.Switch,
                        onLongClickLabel = tr("弹幕设置"),
                        onLongClick = onOpenDanmakuSettings,
                        onClick = { onToggleDanmaku(!danmakuOn) }
                    )
                    .semantics { toggleableState = ToggleableState(danmakuOn) }
                    .padding(vertical = 8.dp)
                    .clip(RoundedCornerShape(topEnd = 16.dp, bottomEnd = 16.dp))
                    .background(colors.onSurface.copy(alpha = 0.1f))
                    .padding(start = 10.dp, end = 12.dp),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    if (danmakuOn) Icons.Filled.Subtitles else Icons.Outlined.SubtitlesOff,
                    tr("显示弹幕"),
                    tint = if (danmakuOn) colors.primary else colors.onSurfaceVariant,
                    modifier = Modifier.size(20.dp)
                )
            }
        }
        HorizontalDivider(color = colors.outlineVariant.copy(alpha = 0.5f))
    }
}

/** 点「点我发弹幕」后贴着键盘弹出的输入栏。点别处、按返回或收起键盘都会关掉，写到一半的内容会留着。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DanmakuComposer(
    text: String,
    onTextChange: (String) -> Unit,
    sending: Boolean,
    onSend: () -> Unit,
    onOpenSettings: () -> Unit,
    onDismiss: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    val focus = remember { FocusRequester() }
    LaunchedEffect(Unit) { focus.requestFocus() }
    BackHandler(onBack = onDismiss)
    val imeVisible = WindowInsets.isImeVisible
    var imeShown by remember { mutableStateOf(false) }
    LaunchedEffect(imeVisible) { if (imeVisible) imeShown = true else if (imeShown) onDismiss() }

    Box(Modifier.fillMaxSize()) {
        Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { onDismiss() } })
        Surface(
            color = NekoSolid.sheet,
            modifier = Modifier.align(Alignment.BottomCenter).fillMaxWidth().imePadding()
        ) {
            Row(
                Modifier.padding(horizontal = NekoSpace.md, vertical = NekoSpace.sm),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Box(
                    Modifier
                        .weight(1f)
                        .heightIn(min = 40.dp)
                        .clip(RoundedCornerShape(20.dp))
                        .background(colors.surfaceContainerHighest)
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    contentAlignment = Alignment.CenterStart
                ) {
                    if (text.isEmpty()) {
                        Text(
                            tr("发个友善的弹幕见证当下"),
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.onSurfaceVariant,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis
                        )
                    }
                    BasicTextField(
                        value = text,
                        onValueChange = onTextChange,
                        textStyle = MaterialTheme.typography.bodySmall.copy(color = colors.onSurface),
                        singleLine = true,
                        cursorBrush = SolidColor(colors.primary),
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                        keyboardActions = KeyboardActions(onSend = { onSend() }),
                        modifier = Modifier.fillMaxWidth().focusRequester(focus)
                    )
                }
                IconButton(onClick = onOpenSettings) {
                    Icon(Icons.Outlined.Settings, tr("弹幕设置"), tint = colors.onSurfaceVariant)
                }
                TextButton(onClick = onSend, enabled = text.isNotBlank() && !sending) { Text(tr("发送")) }
            }
        }
    }
}

// ==================== 简介 ====================

@Composable
private fun UpRow(
    d: VideoDetail,
    card: UpCard?,
    account: BiliAccount,
    repo: VideoRepository,
    scope: CoroutineScope,
    onLogin: () -> Unit
) {
    val context = LocalContext.current
    val colors = MaterialTheme.colorScheme
    var following by remember(d.owner.mid) { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    LaunchedEffect(d.owner.mid, account.isLogin) {
        following = account.isLogin && attempt { repo.isFollowing(d.owner.mid) }.getOrDefault(false)
    }
    Row(
        Modifier.fillMaxWidth().padding(start = NekoSpace.lg, end = NekoSpace.lg, top = NekoSpace.md),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Avatar(d.owner.face, 38.dp)
        Spacer(Modifier.width(NekoSpace.md))
        Column(Modifier.weight(1f)) {
            Text(
                d.owner.name,
                style = MaterialTheme.typography.titleSmall,
                color = colors.onSurface,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                // 名片还没回来时留一行空位，免得下面的内容跳动
                if (card == null) " " else tr("{count} 粉丝", "count" to formatCount(card.followers)) +
                    "   " + tr("{count} 个视频", "count" to formatCount(card.videos)),
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
        Spacer(Modifier.width(NekoSpace.sm))
        val content = if (following) colors.onSurfaceVariant else colors.onPrimary
        Row(
            Modifier
                .minimumInteractiveComponentSize()
                .alpha(if (busy) 0.6f else 1f)
                .clip(RoundedCornerShape(50))
                .background(if (following) colors.surfaceContainerHighest else colors.primary)
                .clickable(enabled = !busy, role = Role.Button) {
                    if (!account.isLogin) {
                        onLogin()
                    } else {
                        busy = true
                        scope.launch {
                            val next = !following
                            runCatching { repo.follow(d.owner.mid, next) }
                                .onSuccess { following = next }
                                .onFailure { showToast(context, actionError(tr("关注"), it)) }
                            busy = false
                        }
                    }
                }
                .heightIn(min = 32.dp)
                .padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically
        ) {
            if (!following) {
                Icon(Icons.Filled.Add, null, tint = content, modifier = Modifier.size(16.dp))
                Spacer(Modifier.width(2.dp))
            }
            Text(
                if (following) tr("已关注") else tr("关注"),
                style = MaterialTheme.typography.labelLarge,
                color = content
            )
        }
    }
}

/** 标题默认一行，点开后显示全文和简介。 */
@Composable
private fun TitleBlock(d: VideoDetail) {
    val colors = MaterialTheme.colorScheme
    var expanded by rememberSaveable(d.item.bvid) { mutableStateOf(false) }
    val turn by animateFloatAsState(if (expanded) 180f else 0f, label = "title-arrow")
    Column(
        Modifier
            .fillMaxWidth()
            .clickable(
                onClickLabel = if (expanded) tr("收起") else tr("展开"),
                role = Role.Button
            ) { expanded = !expanded }
            .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)
    ) {
        Row(verticalAlignment = Alignment.Top) {
            Text(
                d.item.title,
                style = MaterialTheme.typography.titleMedium,
                fontWeight = FontWeight.SemiBold,
                color = colors.onSurface,
                maxLines = if (expanded) Int.MAX_VALUE else 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f)
            )
            Icon(
                Icons.Filled.ExpandMore,
                null,
                tint = colors.onSurfaceVariant,
                modifier = Modifier.padding(start = NekoSpace.sm).size(24.dp).rotate(turn)
            )
        }
        Spacer(Modifier.height(NekoSpace.xs))
        StatsRow(d)
        if (expanded) {
            if (d.desc.isNotBlank()) {
                Spacer(Modifier.height(NekoSpace.sm))
                Text(d.desc, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant)
            }
            Spacer(Modifier.height(NekoSpace.sm))
            Text(
                // 接口常常不返回分区名，没有就不写
                (if (d.tname.isNotBlank()) tr("分区：{name}", "name" to d.tname) + " · " else "") +
                    d.item.bvid + (if (d.copyright == 2) tr(" · 转载") else ""),
                style = MaterialTheme.typography.bodySmall,
                color = colors.onSurfaceVariant
            )
        }
    }
}

@Composable
private fun StatsRow(d: VideoDetail) {
    val tint = MaterialTheme.colorScheme.onSurfaceVariant
    val style = MaterialTheme.typography.bodySmall
    val views = formatCount(d.item.views)
    val danmaku = formatCount(d.item.danmakuCount)
    val date = formatDate(d.item.pubdate)
    val spoken = listOf(tr("{count} 播放", "count" to views), tr("{count} 弹幕", "count" to danmaku), date)
        .filter { it.isNotBlank() }.joinToString("，")
    Row(Modifier.clearAndSetSemantics { contentDescription = spoken }, verticalAlignment = Alignment.CenterVertically) {
        Icon(Icons.Outlined.SmartDisplay, null, tint = tint, modifier = Modifier.size(15.dp))
        Spacer(Modifier.width(3.dp))
        Text(views, style = style, color = tint)
        Spacer(Modifier.width(10.dp))
        Icon(Icons.Outlined.Subtitles, null, tint = tint, modifier = Modifier.size(15.dp))
        Spacer(Modifier.width(3.dp))
        Text(danmaku, style = style, color = tint)
        Spacer(Modifier.width(10.dp))
        Text(date, style = style, color = tint, maxLines = 1)
    }
}

@Composable
private fun DetailActions(
    d: VideoDetail,
    relation: VideoRelation,
    onLike: () -> Unit,
    onCoin: () -> Unit,
    onFavorite: () -> Unit,
    onShare: () -> Unit
) {
    Row(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.sm, vertical = NekoSpace.xs)) {
        ActionItem(Icons.Filled.ThumbUp, formatCount(d.stat.like), tr("点赞"), relation.liked, onLike)
        ActionItem(CoinIcon, formatCount(d.stat.coin), tr("投币"), relation.coins > 0, onCoin)
        ActionItem(Icons.Filled.Star, formatCount(d.stat.favorite), tr("收藏"), relation.favorited, onFavorite, iconSize = 28.dp)
        ActionItem(Icons.AutoMirrored.Filled.Reply, formatCount(d.stat.share), tr("分享"), false, onShare, iconSize = 28.dp, flip = true)
    }
}

@Composable
private fun RowScope.ActionItem(
    icon: ImageVector,
    label: String,
    description: String,
    active: Boolean,
    onClick: () -> Unit,
    iconSize: Dp = 24.dp,
    flip: Boolean = false
) {
    val colors = MaterialTheme.colorScheme
    val tint = if (active) colors.primary else colors.onSurfaceVariant
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier
            .weight(1f)
            .clip(RoundedCornerShape(NekoRadius.card))
            .clickable(onClickLabel = description, role = Role.Button, onClick = onClick)
            .semantics { selected = active }
            .padding(vertical = 6.dp)
    ) {
        // 数字只是计数，读屏要念的是动作名
        Box(Modifier.size(28.dp), contentAlignment = Alignment.Center) {
            Icon(
                icon,
                contentDescription = description,
                tint = tint,
                modifier = Modifier.size(iconSize).scale(scaleX = if (flip) -1f else 1f, scaleY = 1f)
            )
        }
        Spacer(Modifier.height(2.dp))
        Text(label, style = MaterialTheme.typography.labelSmall, color = tint, maxLines = 1)
    }
}

/** 硬币：实心圆里镂空一个「币」字。Material 图标里只有美元符号，放在投币上不合适。 */
private val CoinIcon: ImageVector by lazy {
    ImageVector.Builder("Coin", 24.dp, 24.dp, 24f, 24f).apply {
        path(fill = SolidColor(Color.Black), pathFillType = PathFillType.EvenOdd) {
            moveTo(12f, 2f)
            arcToRelative(10f, 10f, 0f, isMoreThanHalf = true, isPositiveArc = true, dx1 = 0f, dy1 = 20f)
            arcToRelative(10f, 10f, 0f, isMoreThanHalf = true, isPositiveArc = true, dx1 = 0f, dy1 = -20f)
            close()
            moveTo(7.25f, 6.5f)
            horizontalLineTo(16.75f)
            verticalLineTo(8f)
            horizontalLineTo(12.75f)
            verticalLineTo(10f)
            horizontalLineTo(16.5f)
            verticalLineTo(15f)
            horizontalLineTo(15f)
            verticalLineTo(11.5f)
            horizontalLineTo(12.75f)
            verticalLineTo(18f)
            horizontalLineTo(11.25f)
            verticalLineTo(11.5f)
            horizontalLineTo(9f)
            verticalLineTo(15f)
            horizontalLineTo(7.5f)
            verticalLineTo(10f)
            horizontalLineTo(11.25f)
            verticalLineTo(8f)
            horizontalLineTo(7.25f)
            close()
        }
    }.build()
}

// ==================== 评论 ====================

@Composable
private fun CommentRow(c: CommentItem) {
    Row(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)) {
        Avatar(c.face, 32.dp)
        Spacer(Modifier.width(NekoSpace.md))
        Column(Modifier.weight(1f)) {
            Text(c.uname, style = MaterialTheme.typography.labelMedium, color = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.height(2.dp))
            Text(c.content, style = MaterialTheme.typography.bodyMedium, color = MaterialTheme.colorScheme.onSurface)
            Spacer(Modifier.height(4.dp))
            Text(
                tr("{count} 赞", "count" to formatCount(c.like)) + if (c.ctime > 0) " · ${formatDate(c.ctime)}" else "",
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
    }
}
