package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.text.BasicTextField
import androidx.compose.ui.graphics.SolidColor

import android.content.Context
import android.content.ContextWrapper
import android.content.pm.ActivityInfo
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.*
import androidx.compose.material.icons.outlined.*
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.foundation.selection.selectable
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import top.nekoh2o.player.data.bilibili.BiliAccount
import top.nekoh2o.player.data.bilibili.BiliClient
import top.nekoh2o.player.data.bilibili.BiliHttpException
import top.nekoh2o.player.data.bilibili.VideoRelation
import top.nekoh2o.player.data.bilibili.CommentItem
import top.nekoh2o.player.data.bilibili.DanmakuFilter
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.bilibili.PlaySource
import top.nekoh2o.player.data.bilibili.VideoDetail
import top.nekoh2o.player.data.bilibili.VideoItem
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.store.VideoHistoryStore
import top.nekoh2o.player.data.store.WatchEntry
import top.nekoh2o.player.data.store.VideoSettings
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.Immersive
import top.nekoh2o.player.ui.theme.NekoSolid
import top.nekoh2o.player.ui.theme.NekoSpace

/** 默认清晰度逐级降档：播放失败一次降一档（直链失效、本机解不了 4K 等）。 */
internal fun qualityFor(base: Int, step: Int): Int {
    val order = intArrayOf(120, 112, 80, 64, 32, 16)
    val start = order.indexOfFirst { it <= base }.let { if (it < 0) order.size - 1 else it }
    return order[(start + step).coerceAtMost(order.size - 1)]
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
    onProgress: (Long, Long) -> Unit,
    onSendDanmakuClick: () -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var detail by remember { mutableStateOf<VideoDetail?>(null) }
    var source by remember { mutableStateOf<PlaySource?>(null) }
    var danmaku by remember { mutableStateOf<List<DanmakuItem>>(emptyList()) }
    var related by remember { mutableStateOf<List<VideoItem>>(emptyList()) }
    var comments by remember { mutableStateOf<List<CommentItem>>(emptyList()) }
    var commentCount by remember { mutableIntStateOf(0) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var fullscreen by remember { mutableStateOf(false) }
    var positionMs by remember { mutableLongStateOf(startMs) }
    var tab by remember { mutableIntStateOf(0) }
    var retryKey by remember { mutableIntStateOf(0) }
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
        comments = emptyList()
        danmaku = emptyList()
        commentCount = 0
        tab = 0
        qualityStep = 0
        retryKey = 0
        positionMs = startMs
        runCatching { repo.detail(bvid) }
            .onSuccess { d ->
                detail = d
                runCatching { repo.related(bvid) }.onSuccess { related = it }
                runCatching { repo.play(bvid, d.cid, qualityFor(settings.player.defaultQuality, qualityStep)) }
                    .onSuccess { source = it }
                    .onFailure { error = tr("无法获取播放地址：{reason}", "reason" to (it.message ?: "")) }
                runCatching { repo.danmaku(d.cid, d.item.aid, d.item.durationSec) }
                    .onSuccess { danmaku = DanmakuFilter.apply(it, settings.danmaku) }
                runCatching { repo.comments(d.item.aid) }
                    .onSuccess { r -> comments = r.first; commentCount = r.second }
            }
            .onFailure { error = it.message ?: tr("加载失败") }
        loading = false
    }

    // 已点赞/已投币/已收藏：登录后才有意义，切换视频或登录态变化时重新取
    val relationAid = detail?.item?.aid
    LaunchedEffect(relationAid, account.isLogin) {
        relation = if (relationAid != null && account.isLogin) {
            runCatching { repo.relation(relationAid) }.getOrDefault(VideoRelation())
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

    // 播放失败时换一次新直链，再失败就逐级降清晰度
    LaunchedEffect(retryKey) {
        if (retryKey == 0) return@LaunchedEffect
        val d = detail ?: return@LaunchedEffect
        if (retryKey % 2 == 1) source = null
        runCatching { repo.play(bvid, d.cid, qualityFor(settings.player.defaultQuality, qualityStep)) }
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

    val activity = remember(context) { context.activity() }
    LaunchedEffect(fullscreen) { Immersive.active = fullscreen }
    DisposableEffect(Unit) { onDispose { Immersive.active = false } }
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
        if (loading) {
            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                CircularProgressIndicator(color = MaterialTheme.colorScheme.primary)
            }
        } else if (detail == null) {
            VideoEmptyState(
                icon = Icons.Outlined.ErrorOutline,
                title = tr("视频加载失败"),
                message = error,
                action = tr("返回"),
                onAction = onBack,
                modifier = Modifier.align(Alignment.Center)
            )
        } else {
            val d = detail!!
            val listState = rememberLazyListState()
            BoxWithConstraints(Modifier.fillMaxSize()) {
            val viewportHeight = maxHeight
            LazyColumn(
                state = listState,
                modifier = Modifier
                    .fillMaxSize()
                    .then(if (fullscreen) Modifier else Modifier.imePadding()),
                contentPadding = if (fullscreen) PaddingValues(0.dp)
                else PaddingValues(bottom = 148.dp)
            ) {
                item {
                    Box(
                        Modifier
                            .fillMaxWidth()
                            .then(if (fullscreen) Modifier.height(viewportHeight) else Modifier.aspectRatio(16f / 9f))
                    ) {
                        VideoPlayerBox(
                            source = source,
                            title = d.item.title,
                            danmaku = danmaku,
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
                                        .onFailure { Toast.makeText(context, it.message ?: tr("切换清晰度失败"), Toast.LENGTH_SHORT).show() }
                                }
                            },
                            onProgress = { pos, _ -> positionMs = pos; onProgress(pos, d.item.durationSec * 1000L) },
                            onFatalError = {
                                if (qualityStep < 3) {
                                    qualityStep += 1
                                    retryKey += 1
                                }
                            },
                            onOpenDanmakuSettings = onOpenDanmakuSettings,
                            onOpenPlayerSettings = onOpenPlayerSettings,
                            modifier = Modifier.fillMaxSize()
                        )
                    }
                }
                if (!fullscreen) {
                    item { DetailHeader(d, account, scope, repo, onLogin) }
                    item {
                        DetailActions(
                            d = d,
                            relation = relation,
                            loggedIn = account.isLogin,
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
                                val cm = context.getSystemService(android.content.Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                                cm.setPrimaryClip(android.content.ClipData.newPlainText("NekoPlayer", url))
                                android.widget.Toast.makeText(context, tr("已复制链接"), android.widget.Toast.LENGTH_SHORT).show()
                            },
                            onDanmakuSettings = onOpenDanmakuSettings
                        )
                    }
                    item { UpRow(d, account, repo, scope, onLogin) }
                    item {
                        DetailTabs(tab, commentCount) { tab = it }
                    }
                    when (tab) {
                        0 -> item { DescriptionBlock(d) }
                        1 -> {
                            if (comments.isEmpty()) {
                                item {
                                    Text(
                                        tr("还没有评论，或评论加载失败"),
                                        style = MaterialTheme.typography.bodySmall,
                                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                                        modifier = Modifier.padding(NekoSpace.lg)
                                    )
                                }
                            } else {
                                items(comments, key = { it.rpid }) { CommentRow(it) }
                            }
                        }
                        else -> items(related, key = { it.bvid }) { item ->
                            VideoListRow(
                                item,
                                onClick = { onOpenVideo(item.bvid) },
                                modifier = Modifier.padding(horizontal = NekoSpace.lg)
                            )
                        }
                    }
                }
            }

            if (!fullscreen) {
                DanmakuInputBar(
                    onSend = { text ->
                        if (sendingDanmaku) return@DanmakuInputBar
                        val cid = d.cid
                        val mode = if (settings.danmaku.showScroll) 1 else 5
                        val atMs = positionMs
                        sendingDanmaku = true
                        scope.launch {
                            val result = runCatching {
                                repo.postDanmaku(
                                    cid = cid,
                                    aid = d.item.aid,
                                    content = text,
                                    progressMs = atMs,
                                    mode = mode,
                                    fontSize = 25,
                                    color = 0xFFFFFF
                                )
                            }
                            sendingDanmaku = false
                            val ok = result.getOrDefault(false)
                            if (ok) {
                                danmaku = danmaku + DanmakuItem(
                                    id = System.currentTimeMillis(),
                                    progressMs = atMs,
                                    mode = mode,
                                    fontSize = 25,
                                    color = 0xFFFFFF,
                                    content = text,
                                    weight = 10
                                )
                                android.widget.Toast.makeText(context, tr("弹幕已发送"), android.widget.Toast.LENGTH_SHORT).show()
                            } else {
                                val reason = if (!account.isLogin) tr("请先登录") else (result.exceptionOrNull()?.message ?: tr("发送失败"))
                                android.widget.Toast.makeText(context, reason, android.widget.Toast.LENGTH_SHORT).show()
                            }
                        }
                    },
                    onOpenSettings = onOpenDanmakuSettings,
                    modifier = Modifier.align(Alignment.BottomCenter)
                )
            }
            }
        }
    }
}

private fun Context.activity(): ComponentActivity? {
    var ctx: android.content.Context? = this
    while (ctx is ContextWrapper) {
        if (ctx is ComponentActivity) return ctx
        ctx = ctx.baseContext
    }
    return null
}

private fun showToast(context: android.content.Context, message: String) {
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

@Composable
private fun DetailHeader(
    d: VideoDetail,
    account: BiliAccount,
    scope: kotlinx.coroutines.CoroutineScope,
    repo: VideoRepository,
    onLogin: () -> Unit
) {
    Column(Modifier.padding(horizontal = NekoSpace.lg)) {
        Spacer(Modifier.height(NekoSpace.md))
        Text(
            d.item.title,
            style = MaterialTheme.typography.titleLarge,
            fontWeight = FontWeight.SemiBold,
            color = MaterialTheme.colorScheme.onSurface
        )
        Spacer(Modifier.height(6.dp))
        Text(
            buildString {
                if (d.item.views > 0) append(tr("{count} 播放", "count" to formatCount(d.item.views)) + " · ")
                append(tr("{count} 弹幕", "count" to formatCount(d.item.danmakuCount)))
                if (d.item.pubdate > 0) append(" · ${formatDate(d.item.pubdate)}")
                append(" · bilibili")
            },
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

@Composable
private fun DetailActions(
    d: VideoDetail,
    relation: VideoRelation,
    loggedIn: Boolean,
    onLike: () -> Unit,
    onCoin: () -> Unit,
    onFavorite: () -> Unit,
    onShare: () -> Unit,
    onDanmakuSettings: () -> Unit
) {
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.md),
        horizontalArrangement = Arrangement.SpaceEvenly
    ) {
        ActionItem(
            if (relation.liked) Icons.Filled.Favorite else Icons.Outlined.FavoriteBorder,
            formatCount(d.stat.like), tr("点赞"), relation.liked, onLike
        )
        ActionItem(
            if (relation.coins > 0) Icons.Filled.MonetizationOn else Icons.Outlined.MonetizationOn,
            formatCount(d.stat.coin), tr("投币"), relation.coins > 0, onCoin
        )
        ActionItem(
            if (relation.favorited) Icons.Filled.Star else Icons.Outlined.StarBorder,
            formatCount(d.stat.favorite), tr("收藏"), relation.favorited, onFavorite
        )
        ActionItem(Icons.Outlined.Share, tr("分享"), tr("分享"), false, onShare)
        ActionItem(Icons.Outlined.Subtitles, tr("弹幕设置"), tr("弹幕设置"), false, onDanmakuSettings)
    }
    if (!loggedIn) {
        Text(
            tr("登录后即可点赞、投币、收藏与发送弹幕"),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            modifier = Modifier.padding(horizontal = NekoSpace.lg)
        )
    }
}

@Composable
private fun ActionItem(
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    label: String,
    description: String,
    active: Boolean,
    onClick: () -> Unit
) {
    val colors = MaterialTheme.colorScheme
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier
            .clip(RoundedCornerShape(NekoRadius.card))
            .clickable(onClickLabel = description, role = Role.Button, onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 6.dp)
    ) {
        // 数字只是计数，读屏要念的是动作名；已点赞/已收藏用主色实心图标区分
        Icon(
            icon,
            contentDescription = description,
            tint = if (active) colors.primary else colors.onSurface,
            modifier = Modifier.size(22.dp)
        )
        Spacer(Modifier.height(4.dp))
        Text(
            label,
            style = MaterialTheme.typography.labelSmall,
            color = if (active) colors.primary else colors.onSurfaceVariant
        )
    }
}

@Composable
private fun UpRow(
    d: VideoDetail,
    account: BiliAccount,
    repo: VideoRepository,
    scope: CoroutineScope,
    onLogin: () -> Unit
) {
    val context = LocalContext.current
    var following by remember(d.owner.mid) { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    LaunchedEffect(d.owner.mid, account.isLogin) {
        if (account.isLogin) following = runCatching { repo.isFollowing(d.owner.mid) }.getOrDefault(false)
    }
    Row(
        Modifier
            .fillMaxWidth()
            .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)
            .clip(RoundedCornerShape(NekoRadius.card))
            .background(MaterialTheme.colorScheme.surfaceContainerLow)
            .padding(NekoSpace.md),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Avatar(d.owner.face, 40.dp)
        Spacer(Modifier.width(NekoSpace.md))
        Column(Modifier.weight(1f)) {
            Text(
                d.owner.name,
                style = MaterialTheme.typography.titleSmall,
                color = MaterialTheme.colorScheme.onSurface
            )
            Text(
                tr("UP 主 · 关注收取更新"),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        Box(
            contentAlignment = Alignment.Center,
            modifier = Modifier
                .defaultMinSize(minWidth = 72.dp, minHeight = 36.dp)
                .alpha(if (busy) 0.6f else 1f)
                .clip(RoundedCornerShape(50))
                .background(
                    if (following) MaterialTheme.colorScheme.surfaceContainerHighest
                    else MaterialTheme.colorScheme.primary
                )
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
                .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)
        ) {
            Text(
                when {
                    !account.isLogin -> tr("登录")
                    following -> tr("已关注")
                    else -> tr("关注")
                },
                style = MaterialTheme.typography.labelLarge,
                color = if (following) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onPrimary
            )
        }
    }
}

@Composable
private fun DetailTabs(tab: Int, commentCount: Int, onSelect: (Int) -> Unit) {
    val labels = listOf(tr("简介"), tr("评论 {count}", "count" to formatCount(commentCount.toLong())), tr("相关推荐"))
    val colors = MaterialTheme.colorScheme
    Column(Modifier.fillMaxWidth()) {
        Row(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.sm)) {
            labels.forEachIndexed { i, label ->
                val selected = tab == i
                // 三个标签等分整行，每个都有 48dp 高的可点区域，单手更容易点中
                Column(
                    Modifier
                        .weight(1f)
                        .heightIn(min = 48.dp)
                        .clip(RoundedCornerShape(NekoRadius.control))
                        .selectable(selected = selected, role = Role.Tab, onClick = { onSelect(i) }),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.Center
                ) {
                    Text(
                        label,
                        style = MaterialTheme.typography.titleSmall,
                        color = if (selected) colors.onSurface else colors.onSurfaceVariant,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis
                    )
                    Spacer(Modifier.height(NekoSpace.xs))
                    Box(
                        Modifier
                            .width(24.dp)
                            .height(3.dp)
                            .clip(RoundedCornerShape(50))
                            .background(if (selected) colors.primary else Color.Transparent)
                    )
                }
            }
        }
        HorizontalDivider(color = colors.outlineVariant.copy(alpha = 0.5f))
    }
}

@Composable
private fun DescriptionBlock(d: VideoDetail) {
    var expanded by remember { mutableStateOf(false) }
    Column(Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)) {
        Text(
            d.desc.ifBlank { tr("暂无简介") },
            style = MaterialTheme.typography.bodyMedium,
            color = MaterialTheme.colorScheme.onSurfaceVariant,
            maxLines = if (expanded) Int.MAX_VALUE else 3,
            overflow = TextOverflow.Ellipsis
        )
        if (d.desc.length > 80) {
            Text(
                if (expanded) tr("收起") else tr("展开全部简介"),
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier
                    .clip(RoundedCornerShape(NekoRadius.control))
                    .clickable(role = Role.Button) { expanded = !expanded }
                    .padding(vertical = NekoSpace.sm)
            )
        }
        Spacer(Modifier.height(NekoSpace.sm))
        Text(
            tr("分区：{name}", "name" to d.tname.ifBlank { tr("视频") }) + if (d.copyright == 2) tr(" · 转载") else "",
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
    }
}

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

@Composable
private fun DanmakuInputBar(onSend: (String) -> Unit, onOpenSettings: () -> Unit, modifier: Modifier = Modifier) {
    var text by remember { mutableStateOf("") }
    val colors = MaterialTheme.colorScheme
    Surface(color = NekoSolid.sheet, tonalElevation = 0.dp, modifier = modifier.fillMaxWidth()) {
        Row(
            Modifier.fillMaxWidth().padding(horizontal = NekoSpace.md, vertical = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Surface(
                shape = RoundedCornerShape(50),
                color = colors.surfaceContainerHigh,
                modifier = Modifier.weight(1f).heightIn(min = 40.dp)
            ) {
                Box(Modifier.padding(horizontal = 14.dp, vertical = 10.dp), contentAlignment = Alignment.CenterStart) {
                    if (text.isEmpty()) {
                        Text(tr("发个友善的弹幕见证当下"), style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    }
                    BasicTextField(
                        value = text,
                        onValueChange = { text = it },
                        textStyle = MaterialTheme.typography.bodySmall.copy(color = colors.onSurface),
                        singleLine = true,
                        cursorBrush = SolidColor(colors.primary),
                        keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                        keyboardActions = KeyboardActions(onSend = { if (text.isNotBlank()) { onSend(text.trim()); text = "" } }),
                        modifier = Modifier.fillMaxWidth()
                    )
                }
            }
            IconButton(onClick = onOpenSettings) {
                Icon(Icons.Outlined.Settings, tr("弹幕设置"), tint = colors.onSurfaceVariant)
            }
            TextButton(onClick = { if (text.isNotBlank()) { onSend(text.trim()); text = "" } }) { Text(tr("发送")) }
        }
    }
}
