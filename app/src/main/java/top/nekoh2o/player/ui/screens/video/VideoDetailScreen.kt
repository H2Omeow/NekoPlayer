package top.nekoh2o.player.ui.screens.video

import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.store.SettingsStore
import top.nekoh2o.player.data.repo.StorageAccess
import top.nekoh2o.player.data.repo.VideoDownloader
import top.nekoh2o.player.data.repo.VideoDownloadRequest
import top.nekoh2o.player.data.repo.VideoDownloadChoice
import androidx.compose.material.icons.outlined.Download
import android.content.Context
import android.content.ContextWrapper
import android.content.pm.ActivityInfo
import android.content.res.Configuration
import android.graphics.Rect
import android.widget.Toast
import androidx.activity.ComponentActivity
import androidx.activity.compose.BackHandler
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.automirrored.filled.QueueMusic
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
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalConfiguration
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
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.bilibili.BiliAccount
import top.nekoh2o.player.data.bilibili.BiliClient
import top.nekoh2o.player.data.bilibili.BiliHttpException
import top.nekoh2o.player.data.bilibili.BiliMusic
import top.nekoh2o.player.data.bilibili.BiliPicture
import top.nekoh2o.player.data.bilibili.BiliSubtitle
import top.nekoh2o.player.data.bilibili.COMMENT_MAX_LENGTH
import top.nekoh2o.player.data.bilibili.CommentItem
import top.nekoh2o.player.data.bilibili.DanmakuFilter
import top.nekoh2o.player.data.bilibili.DanmakuItem
import top.nekoh2o.player.data.bilibili.UpCard
import top.nekoh2o.player.data.bilibili.VideoDetail
import top.nekoh2o.player.data.bilibili.VideoRelation
import top.nekoh2o.player.data.model.Song
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.data.store.VideoSettings
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.Immersive
import top.nekoh2o.player.ui.components.NekoDropdownMenu
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSolid
import top.nekoh2o.player.ui.theme.NekoSpace

/** B 站弹幕的长度上限。 */
private const val DANMAKU_MAX_LENGTH = 100

@Composable
fun VideoDetailScreen(
    bvid: String,
    start: VideoStart,
    settings: VideoSettings,
    repo: VideoRepository,
    account: BiliAccount,
    onBack: () -> Unit,
    onOpenVideo: (String) -> Unit,
    onOpenUp: (Long) -> Unit,
    onLogin: () -> Unit,
    onOpenDanmakuSettings: () -> Unit,
    onOpenPlayerSettings: () -> Unit,
    onToggleDanmaku: (Boolean) -> Unit,
    onToggleAutoPlay: (Boolean) -> Unit,
    /** 记住选了哪种语言的字幕，null 是关掉。 */
    onSubtitle: (BiliSubtitle?) -> Unit
) {
    val context = LocalContext.current
    // 会话不跟页面走：从底部小播放器回来时接着用，不重新加载
    val opened = remember(bvid) { VideoNow.open(context, bvid, start, repo) }
    // 合集自动放到下一集时会话会换，页面跟着换
    val session = VideoNow.session ?: opened
    // 屏幕方向、系统栏、小窗不跟着单个视频走，换到下一集时不会闪一下
    val bounds = remember { mutableStateOf<Rect?>(null) }
    FullscreenEffects(session, settings.player.autoFullscreen)
    PictureInPictureEffect(session, settings.player.pictureInPicture, bounds)
    key(session) {
        VideoDetailContent(
            session, settings, repo, account, onBack, onOpenVideo, onOpenUp, onLogin,
            onOpenDanmakuSettings, onOpenPlayerSettings, onToggleDanmaku, onToggleAutoPlay, onSubtitle,
            onPlayerBounds = { bounds.value = it }
        )
    }
    DisposableEffect(Unit) {
        VideoNow.enterPage()
        // 播放页收起底部导航和迷你播放器，把空间留给内容
        Immersive.videoPage = true
        onDispose {
            VideoNow.leavePage()
            Immersive.videoPage = false
            Immersive.active = false
            Immersive.orientation = null
            Fullscreen.value = false
        }
    }
}

/** 全屏时独占屏幕、按画面选方向；手机横过来时自动进全屏，转回来再退出。 */
@Composable
private fun FullscreenEffects(session: VideoSession, autoFullscreen: Boolean) {
    val context = LocalContext.current
    val activity = remember(context) { context.activity() }
    val configuration = LocalConfiguration.current
    var fullscreen by Fullscreen
    val phone = configuration.smallestScreenWidthDp < 600
    // 系统小窗也是扁的，不能当成手机横过来了
    val landscape = configuration.orientation == Configuration.ORIENTATION_LANDSCAPE && configuration.screenWidthDp >= 480
    var wasLandscape by remember { mutableStateOf(landscape) }
    var byRotation by remember { mutableStateOf(false) }
    LaunchedEffect(landscape) {
        if (landscape == wasLandscape || Immersive.pip) return@LaunchedEffect
        wasLandscape = landscape
        if (!landscape) {
            if (byRotation) fullscreen = false
        } else if (autoFullscreen && phone && !fullscreen && session.source != null && !session.portrait) {
            byRotation = true
            fullscreen = true
        }
    }
    LaunchedEffect(fullscreen, byRotation, session.detail == null, session.portrait) {
        if (!fullscreen) byRotation = false
        // 下一集还没加载出来，不知道横竖，先保持原样
        if (fullscreen && session.detail == null) return@LaunchedEffect
        Immersive.orientation = when {
            // 跟着手机转进来的不锁方向，不然转回去时退不出来
            !fullscreen || byRotation -> null
            !session.portrait -> ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
            phone -> ActivityInfo.SCREEN_ORIENTATION_PORTRAIT
            else -> null
        }
    }
    val alone = fullscreen || Immersive.pip
    SideEffect { Immersive.active = alone }
    DisposableEffect(fullscreen) {
        val controller = activity?.window?.let { WindowCompat.getInsetsController(it, it.decorView) }
        if (fullscreen) {
            controller?.systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            controller?.hide(WindowInsetsCompat.Type.systemBars())
        }
        onDispose { if (fullscreen) controller?.show(WindowInsetsCompat.Type.systemBars()) }
    }
}

/** 正在写的评论：[root] 为空时是新的主评论。 */
private data class CommentDraftTarget(val root: CommentItem?, val target: CommentItem?)

@Composable
private fun VideoDetailContent(
    session: VideoSession,
    settings: VideoSettings,
    repo: VideoRepository,
    account: BiliAccount,
    onBack: () -> Unit,
    onOpenVideo: (String) -> Unit,
    onOpenUp: (Long) -> Unit,
    onLogin: () -> Unit,
    onOpenDanmakuSettings: () -> Unit,
    onOpenPlayerSettings: () -> Unit,
    onToggleDanmaku: (Boolean) -> Unit,
    onToggleAutoPlay: (Boolean) -> Unit,
    onSubtitle: (BiliSubtitle?) -> Unit,
    onPlayerBounds: (Rect) -> Unit
) {
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val core = session.core
    val detail = session.detail
    val related = session.related
    var fullscreen by Fullscreen
    val pip = Immersive.pip
    // 播放器占满整个窗口：全屏，或者缩在系统小窗里
    val filled = fullscreen || pip
    var tab by rememberSaveable { mutableIntStateOf(0) }
    var composing by remember { mutableStateOf(false) }
    var draft by rememberSaveable { mutableStateOf("") }
    var sendingDanmaku by remember { mutableStateOf(false) }
    var replying by remember { mutableStateOf<CommentDraftTarget?>(null) }
    var commentDraft by rememberSaveable { mutableStateOf("") }
    var sendingComment by remember { mutableStateOf(false) }
    var viewing by remember { mutableStateOf<Pair<List<BiliPicture>, Int>?>(null) }
    var relation by remember { mutableStateOf(VideoRelation()) }
    var downloading by remember { mutableStateOf(false) }
    var actionBusy by remember { mutableStateOf(false) }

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
            attempt { block() }
                .onFailure { showToast(context, actionError(action, it)) }
            actionBusy = false
        }
    }

    fun sendDanmaku(d: VideoDetail) {
        val text = draft.trim()
        if (text.isEmpty() || sendingDanmaku) return
        val mode = if (settings.danmaku.showScroll) 1 else 5
        val atMs = core.currentPosition()
        sendingDanmaku = true
        scope.launch {
            val result = attempt {
                repo.postDanmaku(
                    cid = session.cid,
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
                session.danmaku = session.danmaku + DanmakuItem(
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

    val commentActions = CommentActions(
        onLike = { comment ->
            if (!account.isLogin) onLogin()
            else session.comments.toggleLike(comment) { showToast(context, actionError(tr("点赞"), it)) }
        },
        onCompose = { root, target ->
            if (!account.isLogin) {
                onLogin()
            } else {
                // 换了回复对象，上次没发出去的内容不该带过去
                val next = CommentDraftTarget(root, target)
                if (next.target?.rpid != replying?.target?.rpid) commentDraft = ""
                replying = next
            }
        },
        onOpenUp = onOpenUp,
        onSeek = { ms -> core.seekTo(ms); core.resume() },
        onOpenPictures = { pictures, index -> viewing = pictures to index }
    )

    fun sendComment() {
        val to = replying ?: return
        val text = commentDraft.trim()
        if (text.isEmpty() || sendingComment) return
        sendingComment = true
        scope.launch {
            attempt { session.comments.send(text, to.root, to.target) }
                .onSuccess {
                    commentDraft = ""
                    replying = null
                    showToast(context, tr("评论已发送"))
                }
                // 没发出去就把内容留在输入框里，不用重打
                .onFailure { showToast(context, actionError(tr("评论"), it)) }
            sendingComment = false
        }
    }

    // 过滤结果跟着设置走：屏蔽词、弹幕开关在播放途中改了要立刻生效
    val shownDanmaku = remember(session.danmaku, settings.danmaku) { DanmakuFilter.apply(session.danmaku, settings.danmaku) }

    if (downloading && detail != null && !pip) {
        val source = session.source
        val page = detail.pages.firstOrNull { it.cid == session.cid }
        val name = if (page == null || detail.pages.size < 2) detail.item.title else "${detail.item.title} P${page.page} ${page.part}"
        VideoDownloadDialog(
            title = name,
            initial = remember { VideoDownloadChoice.loadDefault(context) },
            qualities = source?.run { acceptQuality.mapIndexed { i, qn -> qn to (acceptLabels.getOrNull(i) ?: "$qn") } }.orEmpty(),
            quality = source?.quality ?: settings.player.defaultQuality,
            onDismiss = { downloading = false },
            onConfirm = { choice, quality, keep ->
                downloading = false
                if (keep) choice.saveAsDefault(context)
                val request = VideoDownloadRequest(
                    bvid = session.bvid,
                    aid = detail.item.aid,
                    cid = session.cid,
                    title = name,
                    durationSec = page?.duration?.takeIf { it > 0 } ?: detail.item.durationSec,
                    quality = quality,
                    choice = choice,
                    folder = SettingsStore(context).load().downloadDirUri
                )
                scope.launch {
                    attempt { StorageAccess.ensure(context, request.folder) }
                        .onSuccess {
                            VideoDownloader.get(context).add(request)
                            showToast(context, tr("开始下载，进度在「设置 → 下载管理」里看"))
                        }
                        .onFailure { showToast(context, it.message ?: tr("下载失败")) }
                }
            }
        )
    }

    BackHandler(enabled = session.comments.thread != null && tab == 1 && !fullscreen) { session.comments.closeThread() }
    BackHandler(enabled = fullscreen) { fullscreen = false }

    val subtitleText = remember(session) { { session.subtitleText } }
    fun selectSubtitle(track: BiliSubtitle?) {
        onSubtitle(track)
        session.showSubtitle(track) { showToast(context, tr("字幕没有加载成功，请再选一次")) }
    }

    Box(Modifier.fillMaxSize().then(if (filled) Modifier.background(Color.Black) else Modifier)) {
        val d = detail
        if (session.loading) {
            LoadingPlayer(onBack)
        } else if (d == null) {
            VideoEmptyState(
                icon = Icons.Outlined.ErrorOutline,
                title = tr("视频加载失败"),
                message = session.error,
                action = tr("重试"),
                onAction = session::load,
                modifier = Modifier.align(Alignment.Center)
            )
        } else {
            val infoList = rememberLazyListState()
            val relatedList = rememberLazyListState()
            val commentList = rememberLazyListState()
            val threadList = rememberLazyListState()
            val collapse = remember { PlayerCollapseState() }
            val collapsing by remember { derivedStateOf { collapse.fraction > 0.02f } }
            val showContinueBar by remember { derivedStateOf { collapse.fraction > 0.5f } }
            fun LazyListScope.infoItems() {
                item { UpRow(d, session.upCard, account, repo, scope, onLogin, onOpenUp) }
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
                                session.detail = d.copy(stat = d.stat.copy(like = (d.stat.like + if (next) 1 else -1).coerceAtLeast(0)))
                            }
                        },
                        onTriple = {
                            interact(tr("三连")) {
                                val before = relation
                                val result = repo.triple(d.item.aid)
                                val after = VideoRelation(
                                    liked = before.liked || result.liked,
                                    coins = (before.coins + result.coins).coerceAtMost(2),
                                    favorited = before.favorited || result.favorited
                                )
                                relation = after
                                session.detail = d.copy(
                                    stat = d.stat.copy(
                                        like = d.stat.like + if (after.liked && !before.liked) 1 else 0,
                                        coin = d.stat.coin + after.coins - before.coins,
                                        favorite = d.stat.favorite + if (after.favorited && !before.favorited) 1 else 0
                                    )
                                )
                                showToast(context, if (after.liked && after.coins > 0 && after.favorited) tr("三连成功") else tr("硬币没投成，可能是不够了"))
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
                                    session.detail = d.copy(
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
                                session.detail = d.copy(stat = d.stat.copy(favorite = (d.stat.favorite + if (next) 1 else -1).coerceAtLeast(0)))
                                showToast(context, if (next) tr("已收藏到默认收藏夹") else tr("已取消收藏"))
                            }
                        },
                        onShare = {
                            val url = "https://www.bilibili.com/video/" + d.item.bvid
                            val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as android.content.ClipboardManager
                            cm.setPrimaryClip(android.content.ClipData.newPlainText("NekoPlayer", url))
                            showToast(context, tr("已复制链接"))
                        },
                        onDownload = { downloading = true },
                        songs = { BiliMusic.allPages(d) },
                        songIndex = { session.pageIndex },
                        positionMs = core::currentPosition
                    )
                }
                item {
                    EpisodeSections(session, settings.player.autoPlayNext, onToggleAutoPlay, onOpenVideo)
                }
            }

            fun LazyListScope.relatedItems() {
                items(related, key = { it.bvid }) { item ->
                    VideoListRow(
                        item,
                        onClick = { onOpenVideo(item.bvid) },
                        onOpenUp = onOpenUp,
                        modifier = Modifier.padding(horizontal = NekoSpace.lg)
                    )
                }
            }

            // 翻到接近底部时自动接着加载
            val comments = session.comments
            val threadOpen = comments.thread != null
            LoadMoreNearEnd(if (threadOpen) threadList else commentList, enabled = tab == 1) {
                (comments.replies ?: comments.main).let { if (it.error == null) it.loadMore() }
            }

            CollapsingPlayerLayout(
                state = collapse,
                collapsible = core.paused,
                fullscreen = filled,
                player = {
                    VideoPlayerBox(
                        core = core,
                        source = session.source,
                        title = d.item.title,
                        danmaku = shownDanmaku,
                        danmakuSettings = settings.danmaku,
                        playerSettings = settings.player,
                        fullscreen = fullscreen,
                        onToggleFullscreen = { fullscreen = !fullscreen },
                        onBack = { if (fullscreen) fullscreen = false else onBack() },
                        onSelectQuality = { qn ->
                            session.selectQuality(qn) { showToast(context, it.message ?: tr("切换清晰度失败")) }
                        },
                        loadError = session.playError.takeIf { session.source == null },
                        onRetryLoad = session::retrySource,
                        onToggleDanmaku = onToggleDanmaku,
                        onOpenDanmakuSettings = onOpenDanmakuSettings,
                        onOpenPlayerSettings = onOpenPlayerSettings,
                        subtitles = if (session.subtitles.isEmpty() && !session.subtitlesFailed) null else SubtitleMenu(
                            session.subtitles, session.subtitle, session.subtitlesFailed, ::selectSubtitle, session::loadSubtitles
                        ),
                        subtitleText = subtitleText,
                        chapters = session.chapters,
                        pip = pip,
                        collapsing = collapsing && !filled,
                        showEnded = session.stein == null,
                        modifier = Modifier.fillMaxSize().onGloballyPositioned {
                            onPlayerBounds(it.boundsInWindow().run { Rect(left.toInt(), top.toInt(), right.toInt(), bottom.toInt()) })
                        }
                    ) { chromeHeight ->
                        if (!collapsing || fullscreen) {
                            session.stein?.let { SteinOverlay(it, controlsVisible = chromeHeight > 0.dp) }
                            ResumeHint(session, chromeHeight)
                        }
                    }
                    if (showContinueBar && !filled) {
                        ContinueBar(
                            ended = core.ended,
                            onBack = onBack,
                            onResume = core::resume,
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
                            tr("评论 {count}", "count" to formatCount((comments.main.total.toLong().takeIf { it > 0 } ?: d.stat.reply)))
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
                        tab == 1 && threadOpen -> threadList
                        tab == 1 -> commentList
                        twoPane -> relatedList
                        else -> infoList
                    },
                    contentPadding = padding,
                    modifier = Modifier.fillMaxSize()
                ) {
                    when {
                        tab == 1 -> commentItems(comments, commentActions)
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
            if (composing && !filled) {
                DanmakuComposer(
                    text = draft,
                    onTextChange = { draft = it.take(DANMAKU_MAX_LENGTH) },
                    sending = sendingDanmaku,
                    onSend = { sendDanmaku(d) },
                    placeholder = tr("发个友善的弹幕见证当下"),
                    onOpenSettings = onOpenDanmakuSettings,
                    onDismiss = { composing = false }
                )
            }
            replying?.takeIf { !filled }?.let { to ->
                DanmakuComposer(
                    text = commentDraft,
                    onTextChange = { commentDraft = it.take(COMMENT_MAX_LENGTH) },
                    sending = sendingComment,
                    onSend = ::sendComment,
                    placeholder = to.target?.let { tr("回复 {name}", "name" to it.uname) } ?: tr("发一条友善的评论"),
                    multiline = true,
                    onDismiss = { replying = null }
                )
            }
            viewing?.takeIf { !pip }?.let { (pictures, index) -> PictureViewer(pictures, index) { viewing = null } }
        }
    }
}

/** 全屏状态不跟着单个视频走：合集在全屏里放到下一集时还是全屏。 */
private val Fullscreen = mutableStateOf(false)

/** 列表滑到接近底部时调用 [onLoad]。 */
@Composable
internal fun LoadMoreNearEnd(state: LazyListState, enabled: Boolean = true, onLoad: () -> Unit) {
    val load by rememberUpdatedState(onLoad)
    LaunchedEffect(state, enabled) {
        if (!enabled) return@LaunchedEffect
        snapshotFlow {
            val info = state.layoutInfo
            val last = info.visibleItemsInfo.lastOrNull()?.index ?: -1
            // 带上总数：加载完一页仍然在底部时也要继续
            if (info.totalItemsCount > 0 && last >= info.totalItemsCount - 4) info.totalItemsCount else -1
        }.distinctUntilChanged().collect { if (it > 0) load() }
    }
}

/** 「已跳到上次看到的 12:34」，几秒后自己消失。 */
@Composable
private fun BoxScope.ResumeHint(session: VideoSession, chromeHeight: Dp) {
    val from = session.resumedFromMs
    if (from <= 0 || session.source == null) return
    LaunchedEffect(session, from) {
        delay(6000)
        session.resumedFromMs = 0
    }
    Row(
        Modifier
            .align(Alignment.BottomStart)
            .padding(start = 12.dp, bottom = maxOf(chromeHeight, 12.dp))
            .clip(RoundedCornerShape(8.dp))
            .background(Color.Black.copy(alpha = 0.7f))
            .padding(start = 12.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Text(
            tr("已跳到上次看到的 {time}", "time" to formatPosition(from)),
            color = Color.White, style = MaterialTheme.typography.bodySmall
        )
        Text(
            tr("从头播放"),
            color = MaterialTheme.colorScheme.primary,
            style = MaterialTheme.typography.labelLarge,
            modifier = Modifier
                .clickable(role = Role.Button, onClick = session::restartFromBeginning)
                .padding(horizontal = 12.dp, vertical = 10.dp)
        )
    }
}

internal fun Context.activity(): ComponentActivity? {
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

/** 贴着键盘弹出的输入栏，发弹幕和写评论共用。点别处、按返回或收起键盘都会关掉，写到一半的内容会留着。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun DanmakuComposer(
    text: String,
    onTextChange: (String) -> Unit,
    sending: Boolean,
    onSend: () -> Unit,
    placeholder: String,
    onDismiss: () -> Unit,
    multiline: Boolean = false,
    onOpenSettings: (() -> Unit)? = null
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
                            placeholder,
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
                        singleLine = !multiline,
                        maxLines = if (multiline) 5 else 1,
                        cursorBrush = SolidColor(colors.primary),
                        keyboardOptions = KeyboardOptions(imeAction = if (multiline) ImeAction.Default else ImeAction.Send),
                        keyboardActions = KeyboardActions(onSend = { onSend() }),
                        modifier = Modifier.fillMaxWidth().focusRequester(focus)
                    )
                }
                if (onOpenSettings != null) IconButton(onClick = onOpenSettings) {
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
    onLogin: () -> Unit,
    onOpenUp: (Long) -> Unit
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
        Row(
            Modifier
                .weight(1f)
                .clip(RoundedCornerShape(NekoRadius.control))
                .clickable(role = Role.Button, onClickLabel = tr("打开主页")) { onOpenUp(d.owner.mid) },
            verticalAlignment = Alignment.CenterVertically
        ) {
        Avatar(BiliClient.normalizeUrl(d.owner.face), 38.dp)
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
                            attempt { repo.follow(d.owner.mid, next) }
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
    onTriple: () -> Unit,
    onCoin: () -> Unit,
    onFavorite: () -> Unit,
    onShare: () -> Unit,
    onDownload: () -> Unit,
    /** 当音乐用时的歌曲：每个分 P 一首。 */
    songs: () -> List<Song>,
    songIndex: () -> Int,
    positionMs: () -> Long
) {
    val music = LocalVideoMusic.current
    // 按住点赞时三个图标外面的圈一起转满，转满才算数，中途松手就取消
    var charging by remember { mutableStateOf(false) }
    val charge = remember { Animatable(0f) }
    val fire by rememberUpdatedState(onTriple)
    LaunchedEffect(charging) {
        if (charging) {
            charge.animateTo(1f, tween(TRIPLE_HOLD_MS, easing = LinearEasing))
            charging = false
            fire()
        } else {
            charge.animateTo(0f, tween(200))
        }
    }
    Row(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.sm, vertical = NekoSpace.xs)) {
        ActionItem(Icons.Filled.ThumbUp, formatCount(d.stat.like), tr("点赞"), relation.liked, onLike,
            onHold = { charging = it }, charge = charge::value)
        ActionItem(CoinIcon, formatCount(d.stat.coin), tr("投币"), relation.coins > 0, onCoin, charge = charge::value)
        ActionItem(Icons.Filled.Star, formatCount(d.stat.favorite), tr("收藏"), relation.favorited, onFavorite, iconSize = 28.dp, charge = charge::value)
        ActionItem(Icons.AutoMirrored.Filled.Reply, formatCount(d.stat.share), tr("分享"), false, onShare, iconSize = 28.dp, flip = true)
        // 互动视频要边看边选，当音乐放没有意义
        if (music != null && !d.interactive) {
            ActionItem(
                Icons.Filled.Headphones, tr("听视频"), tr("听视频"), false,
                onClick = { music.openAsMusic(songs(), songIndex(), positionMs()) }
            )
            MusicMenu(d, music, songs, songIndex, onDownload)
        } else {
            ActionItem(Icons.Outlined.Download, tr("下载"), tr("下载"), false, onDownload)
        }
    }
}

/** 把视频放进本软件的播放列表、歌单和收藏。 */
@Composable
private fun RowScope.MusicMenu(d: VideoDetail, music: VideoMusicActions, songs: () -> List<Song>, songIndex: () -> Int, onDownload: () -> Unit) {
    var open by remember { mutableStateOf(false) }
    Box(Modifier.weight(1f)) {
        Row { ActionItem(Icons.Filled.MoreHoriz, tr("更多"), tr("更多"), false, onClick = { open = true }) }
        NekoDropdownMenu(expanded = open, onDismissRequest = { open = false }) {
            val song = songs()[songIndex()]
            val favorite = music.isFavorite(song)
            @Composable
            fun entry(icon: ImageVector, label: String, onClick: () -> Unit) = DropdownMenuItem(
                text = { Text(label) }, leadingIcon = { Icon(icon, null) }, onClick = { open = false; onClick() }
            )
            entry(Icons.Outlined.Download, tr("下载")) { onDownload() }
            entry(Icons.AutoMirrored.Filled.QueueMusic, tr("加入播放列表")) { music.enqueue(listOf(song)) }
            if (d.pages.size > 1) {
                entry(Icons.AutoMirrored.Filled.QueueMusic, tr("全部分 P 加入播放列表")) { music.enqueue(songs()) }
            }
            entry(Icons.AutoMirrored.Filled.PlaylistAdd, tr("添加到歌单")) { music.addToPlaylist(song) }
            entry(
                if (favorite) Icons.Filled.Favorite else Icons.Outlined.FavoriteBorder,
                if (favorite) tr("取消收藏歌曲") else tr("收藏为歌曲")
            ) { music.toggleFavorite(song) }
            Text(
                tr("这里是本软件的歌单，和 B 站收藏夹无关"),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                modifier = Modifier.padding(horizontal = NekoSpace.md, vertical = NekoSpace.sm)
            )
        }
    }
}

/** 长按认出来以后还要按住多久才三连。 */
private const val TRIPLE_HOLD_MS = 900

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun RowScope.ActionItem(
    icon: ImageVector,
    label: String,
    description: String,
    active: Boolean,
    onClick: () -> Unit,
    iconSize: Dp = 24.dp,
    flip: Boolean = false,
    /** 长按开始是 true，松手是 false。 */
    onHold: ((Boolean) -> Unit)? = null,
    /** 图标外面那一圈画到多少，0 到 1。 */
    charge: () -> Float = { 0f }
) {
    val colors = MaterialTheme.colorScheme
    val touches = remember { MutableInteractionSource() }
    if (onHold != null) {
        val pressed by touches.collectIsPressedAsState()
        LaunchedEffect(pressed) { if (!pressed) onHold(false) }
    }
    val tint = if (active) colors.primary else colors.onSurfaceVariant
    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        modifier = Modifier
            .weight(1f)
            .clip(RoundedCornerShape(NekoRadius.card))
            .combinedClickable(
                interactionSource = touches,
                indication = ripple(),
                onClickLabel = description,
                role = Role.Button,
                onLongClickLabel = if (onHold != null) tr("一键三连") else null,
                onLongClick = onHold?.let { hold -> { hold(true) } },
                onClick = onClick
            )
            .semantics { selected = active }
            .padding(vertical = 6.dp)
    ) {
        // 数字只是计数，读屏要念的是动作名
        Box(Modifier.size(28.dp).drawBehind {
            val amount = charge()
            if (amount > 0f) drawArc(
                colors.primary, -90f, 360f * amount, false,
                topLeft = Offset(-4.dp.toPx(), -4.dp.toPx()),
                size = Size(size.width + 8.dp.toPx(), size.height + 8.dp.toPx()),
                style = Stroke(2.dp.toPx(), cap = StrokeCap.Round)
            )
        }, contentAlignment = Alignment.Center) {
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
