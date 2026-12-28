package top.nekoh2o.player.ui.screens.video

import android.content.Intent
import android.net.Uri
import android.widget.Toast
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.Comment
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Search
import androidx.compose.material.icons.outlined.ChatBubbleOutline
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material.icons.outlined.ThumbUp
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalSoftwareKeyboardController
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.BiliPicture
import top.nekoh2o.player.data.bilibili.BiliSession
import top.nekoh2o.player.data.bilibili.LiveCard
import top.nekoh2o.player.data.bilibili.DynamicVideo
import top.nekoh2o.player.data.bilibili.SpaceOrder
import top.nekoh2o.player.data.bilibili.UpDynamic
import top.nekoh2o.player.data.bilibili.UpProfile
import top.nekoh2o.player.data.bilibili.VideoItem
import top.nekoh2o.player.data.bilibili.liveRoomOf
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.screens.video.live.LiveNowRow
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** UP 主主页的内容；由 VideoScreen 保管，看完视频回来不用重新加载。 */
@Stable
class UpPageState(val mid: Long, private val repo: VideoRepository, private val scope: CoroutineScope) {
    var profile by mutableStateOf<UpProfile?>(null)
        private set
    var profileError by mutableStateOf<String?>(null)
        private set
    var tab by mutableIntStateOf(0)
    var order by mutableStateOf(SpaceOrder.NEW)
        private set
    var keyword by mutableStateOf("")
        private set
    var followBusy by mutableStateOf(false)
        private set

    val videos = Paged<VideoItem>(scope, { it.bvid }) { page ->
        repo.upVideos(mid, page, order, keyword).let { it.items to it.hasMore }
    }
    private var offset = ""
    val dynamics = Paged<UpDynamic>(scope, { it.id }) { page ->
        repo.upDynamics(mid, if (page == 1) "" else offset).let { offset = it.offset; it.items to it.hasMore }
    }

    /** 正在直播时的房间。 */
    var live by mutableStateOf<LiveCard?>(null)
        private set

    init { loadProfile() }

    fun loadProfile() {
        profileError = null
        scope.launch {
            attempt { repo.upProfile(mid) }.onSuccess { profile = it }.onFailure { profileError = biliError(it) }
        }
        // 没问到就当没在播，不提示
        scope.launch { attempt { repo.api.liveRoomOf(mid) }.onSuccess { live = it } }
    }

    fun sortBy(next: SpaceOrder) {
        if (next == order) return
        order = next
        videos.reload()
    }

    fun search(text: String) {
        if (text.trim() == keyword) return
        keyword = text.trim()
        videos.reload()
    }

    fun toggleFollow(onResult: (Boolean, Throwable?) -> Unit) {
        val current = profile ?: return
        if (followBusy) return
        followBusy = true
        scope.launch {
            attempt { repo.follow(mid, !current.isFollowing) }
                .onSuccess {
                    profile = current.copy(
                        isFollowing = !current.isFollowing,
                        followers = (current.followers + if (current.isFollowing) -1 else 1).coerceAtLeast(0)
                    )
                    onResult(!current.isFollowing, null)
                }
                .onFailure { onResult(current.isFollowing, it) }
            followBusy = false
        }
    }
}

@Composable
fun VideoUpScreen(
    state: UpPageState,
    loggedIn: Boolean,
    onBack: () -> Unit,
    onLogin: () -> Unit,
    onOpenVideo: (String) -> Unit,
    onOpenUp: (Long) -> Unit,
    onOpenRoom: (Long) -> Unit = {},
    onMessage: () -> Unit = {}
) {
    val context = LocalContext.current
    var viewing by remember { mutableStateOf<Pair<List<BiliPicture>, Int>?>(null) }
    LaunchedEffect(state.tab) { if (state.tab == 0) state.videos.start() else state.dynamics.start() }
    val list: Paged<*> = if (state.tab == 0) state.videos else state.dynamics
    LoadMoreNearEnd(list.scroll) { if (list.loaded && list.error == null) list.loadMore() }

    // 宽屏上内容居中，一行字不至于太长
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
        LazyColumn(
            Modifier.widthIn(max = top.nekoh2o.player.ui.components.ReadableContentWidth).fillMaxSize(),
            state = list.scroll,
            contentPadding = PaddingValues(bottom = NekoSpace.xl)
        ) {
            item(key = "header") {
                UpHeader(state, onBack, onMessage) {
                    if (!loggedIn) onLogin()
                    else state.toggleFollow { following, error ->
                        val text = when {
                            error != null -> tr("操作失败：{reason}", "reason" to biliError(error))
                            following -> tr("已关注")
                            else -> tr("已取消关注")
                        }
                        Toast.makeText(context, text, Toast.LENGTH_SHORT).show()
                    }
                }
            }
            state.live?.let { room -> item(key = "live") { LiveNowRow(room) { onOpenRoom(room.roomId) } } }
            item(key = "tabs") { UpTabs(state) }
            if (state.tab == 0) {
                item(key = "filter") { VideoFilter(state) }
                items(state.videos.items, key = { it.bvid }) { item ->
                    VideoListRow(
                        item, onClick = { onOpenVideo(item.bvid) },
                        modifier = Modifier.padding(horizontal = NekoSpace.lg),
                        showUp = false
                    )
                }
                item(key = "end") {
                    PagedEnd(state.videos, if (state.keyword.isBlank()) tr("还没有投稿视频") else tr("没有找到相关视频"))
                }
            } else {
                dynamicItems(state, onOpenVideo, onOpenUp) { pictures, index -> viewing = pictures to index }
                item(key = "end") { PagedEnd(state.dynamics, tr("还没有发过动态")) }
            }
        }
    }
    viewing?.let { (pictures, index) -> PictureViewer(pictures, index) { viewing = null } }
}

@Composable
private fun UpHeader(state: UpPageState, onBack: () -> Unit, onMessage: () -> Unit, onFollow: () -> Unit) {
    val colors = MaterialTheme.colorScheme
    val profile = state.profile
    Column {
        Box {
            Box(Modifier.fillMaxWidth().height(116.dp).background(colors.surfaceContainerHigh)) {
                if (!profile?.banner.isNullOrBlank()) biliImage(biliThumbnail(profile!!.banner, 1080), Modifier.fillMaxSize())
            }
            IconButton(
                onClick = onBack,
                modifier = Modifier.padding(4.dp).clip(RoundedCornerShape(50)).background(Color.Black.copy(alpha = 0.4f))
            ) { Icon(Icons.AutoMirrored.Filled.ArrowBack, tr("返回"), tint = Color.White) }
        }
        Row(
            Modifier.fillMaxWidth().padding(horizontal = NekoSpace.lg).padding(top = NekoSpace.md),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Avatar(profile?.face, 64.dp)
            Spacer(Modifier.width(NekoSpace.md))
            Column(Modifier.weight(1f)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(
                        profile?.name ?: if (state.profileError == null) tr("加载中…") else tr("加载失败"),
                        style = MaterialTheme.typography.titleLarge,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false)
                    )
                    if (profile != null) {
                        Spacer(Modifier.width(6.dp))
                        LevelBadge(profile.level)
                    }
                }
                if (profile != null) Text(
                    listOf(
                        tr("{count} 粉丝", "count" to formatCount(profile.followers)),
                        tr("{count} 关注", "count" to formatCount(profile.following)),
                        tr("{count} 获赞", "count" to formatCount(profile.likes))
                    ).joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.onSurfaceVariant
                )
            }
            if (profile != null) {
                Spacer(Modifier.width(NekoSpace.sm))
                // 自己的主页不用给自己发私信
                if (state.mid != BiliSession.account.value.mid) IconButton(onClick = onMessage) {
                    Icon(Icons.Outlined.ChatBubbleOutline, tr("私信"), tint = colors.onSurfaceVariant)
                }
                val following = profile.isFollowing
                Button(
                    onClick = onFollow,
                    enabled = !state.followBusy,
                    contentPadding = PaddingValues(horizontal = 16.dp),
                    colors = ButtonDefaults.buttonColors(
                        containerColor = if (following) colors.surfaceContainerHigh else colors.primary,
                        contentColor = if (following) colors.onSurfaceVariant else colors.onPrimary
                    )
                ) { Text(if (following) tr("已关注") else tr("关注")) }
            } else if (state.profileError != null) {
                TextButton(onClick = state::loadProfile) { Text(tr("重试")) }
            }
        }
        val lines = listOfNotNull(
            profile?.official?.takeIf { it.isNotBlank() },
            profile?.sign?.takeIf { it.isNotBlank() },
            state.profileError
        )
        for (line in lines) Text(
            line,
            style = MaterialTheme.typography.bodySmall,
            color = colors.onSurfaceVariant,
            maxLines = 3,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(horizontal = NekoSpace.lg).padding(top = NekoSpace.sm)
        )
    }
}

@Composable
private fun UpTabs(state: UpPageState) {
    val colors = MaterialTheme.colorScheme
    Row(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.sm).padding(top = NekoSpace.sm)) {
        val count = state.profile?.videos ?: 0
        val labels = listOf(if (count > 0) tr("视频") + " ${formatCount(count)}" else tr("视频"), tr("动态"))
        labels.forEachIndexed { index, label ->
            val selected = state.tab == index
            Box(
                Modifier
                    .heightIn(min = 44.dp)
                    .clip(RoundedCornerShape(NekoRadius.control))
                    .clickable(role = Role.Tab) { state.tab = index }
                    .semantics { this.selected = selected }
                    .padding(horizontal = NekoSpace.md),
                contentAlignment = Alignment.Center
            ) {
                Text(
                    label,
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                    color = if (selected) colors.primary else colors.onSurfaceVariant
                )
            }
        }
    }
    HorizontalDivider(color = colors.outlineVariant.copy(alpha = 0.5f))
}

@Composable
private fun VideoFilter(state: UpPageState) {
    val colors = MaterialTheme.colorScheme
    var text by remember(state) { mutableStateOf(state.keyword) }
    val keyboard = LocalSoftwareKeyboardController.current
    Column(
        Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.md),
        verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)
    ) {
        OutlinedTextField(
            value = text,
            onValueChange = { text = it },
            placeholder = { Text(tr("搜索这位 UP 主的视频"), style = MaterialTheme.typography.bodySmall) },
            leadingIcon = { Icon(Icons.Filled.Search, null, Modifier.size(20.dp)) },
            trailingIcon = {
                if (text.isNotEmpty()) IconButton(onClick = { text = ""; state.search("") }) {
                    Icon(Icons.Filled.Close, tr("清除"), Modifier.size(20.dp))
                }
            },
            singleLine = true,
            shape = RoundedCornerShape(50),
            textStyle = MaterialTheme.typography.bodyMedium,
            colors = OutlinedTextFieldDefaults.colors(unfocusedBorderColor = colors.outlineVariant),
            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Search),
            keyboardActions = KeyboardActions(onSearch = { keyboard?.hide(); state.search(text) }),
            modifier = Modifier.fillMaxWidth()
        )
        Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            for ((order, label) in listOf(
                SpaceOrder.NEW to tr("最新发布"), SpaceOrder.PLAY to tr("最多播放"), SpaceOrder.FAVORITE to tr("最多收藏")
            )) NekoChip(label = label, selected = state.order == order, onClick = { state.sortBy(order) })
        }
    }
}

// ==================== 动态 ====================

private fun LazyListScope.dynamicItems(
    state: UpPageState,
    onOpenVideo: (String) -> Unit,
    onOpenUp: (Long) -> Unit,
    onOpenPictures: (List<BiliPicture>, Int) -> Unit
) {
    items(state.dynamics.items, key = { it.id }) { dynamic ->
        Column(Modifier.fillMaxWidth().padding(horizontal = NekoSpace.lg, vertical = NekoSpace.md)) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Avatar(dynamic.face, 34.dp)
                Spacer(Modifier.width(NekoSpace.md))
                Column(Modifier.weight(1f)) {
                    Text(dynamic.author, style = MaterialTheme.typography.labelLarge, maxLines = 1)
                    Text(
                        listOf(dynamic.time, dynamic.actionText).filter { it.isNotBlank() }.joinToString(" · "),
                        style = MaterialTheme.typography.labelSmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant
                    )
                }
            }
            Spacer(Modifier.height(NekoSpace.sm))
            DynamicBody(dynamic, onOpenVideo, onOpenPictures)
            val origin = dynamic.origin
            if (origin != null || dynamic.originDeleted) {
                Spacer(Modifier.height(NekoSpace.sm))
                Column(
                    Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(NekoRadius.control))
                        .background(MaterialTheme.colorScheme.onSurface.copy(alpha = 0.06f))
                        .padding(NekoSpace.md)
                ) {
                    if (origin == null) {
                        Text(
                            tr("原动态已被删除"), style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant
                        )
                    } else {
                        Text(
                            "@${origin.author}",
                            style = MaterialTheme.typography.labelLarge,
                            color = MaterialTheme.colorScheme.primary,
                            modifier = Modifier
                                .clickable(enabled = origin.mid != 0L) { onOpenUp(origin.mid) }
                                .padding(vertical = 4.dp)
                        )
                        DynamicBody(origin, onOpenVideo, onOpenPictures)
                    }
                }
            }
            DynamicFooter(dynamic)
        }
        HorizontalDivider(color = MaterialTheme.colorScheme.outlineVariant.copy(alpha = 0.4f))
    }
}

@Composable
private fun DynamicBody(dynamic: UpDynamic, onOpenVideo: (String) -> Unit, onOpenPictures: (List<BiliPicture>, Int) -> Unit) {
    var expanded by remember(dynamic.id) { mutableStateOf(false) }
    var overflows by remember(dynamic.id) { mutableStateOf(false) }
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
        if (dynamic.title.isNotBlank()) Text(dynamic.title, style = MaterialTheme.typography.titleSmall)
        if (dynamic.text.isNotBlank()) {
            Text(
                dynamic.text,
                style = MaterialTheme.typography.bodyMedium,
                maxLines = if (expanded) Int.MAX_VALUE else 8,
                overflow = TextOverflow.Ellipsis,
                onTextLayout = { if (!expanded) overflows = it.hasVisualOverflow }
            )
            if (overflows) Text(
                if (expanded) tr("收起") else tr("展开"),
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.primary,
                modifier = Modifier.clickable { expanded = !expanded }.padding(vertical = 4.dp)
            )
        }
        if (dynamic.pictures.isNotEmpty()) PictureGrid(dynamic.pictures) { onOpenPictures(dynamic.pictures, it) }
        dynamic.video?.let { DynamicVideoCard(it) { onOpenVideo(it.bvid) } }
        if (dynamic.unsupported) OpenInBili(dynamic.url)
    }
}

@Composable
private fun DynamicVideoCard(video: DynamicVideo, onClick: () -> Unit) {
    Row(
        Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(NekoRadius.control))
            .background(MaterialTheme.colorScheme.surfaceContainerHigh)
            .clickable(role = Role.Button, onClick = onClick)
    ) {
        Box(Modifier.width(142.dp).aspectRatio(16f / 9f)) {
            biliImage(biliThumbnail(video.cover, 480), Modifier.fillMaxSize())
            if (video.duration.isNotBlank()) DurationBadge(video.duration, Modifier.align(Alignment.BottomEnd).padding(4.dp))
        }
        Column(Modifier.weight(1f).padding(NekoSpace.sm)) {
            Text(video.title, style = MaterialTheme.typography.bodyMedium, maxLines = 2, overflow = TextOverflow.Ellipsis)
            Spacer(Modifier.height(4.dp))
            Text(
                listOf(
                    video.play.takeIf { it.isNotBlank() }?.let { tr("{count} 播放", "count" to it) },
                    video.danmaku.takeIf { it.isNotBlank() }?.let { tr("{count} 弹幕", "count" to it) }
                ).filterNotNull().joinToString(" · "),
                style = MaterialTheme.typography.labelSmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1
            )
        }
    }
}

@Composable
private fun OpenInBili(url: String) {
    val context = LocalContext.current
    TextButton(
        onClick = {
            runCatching { context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url))) }
                .onFailure { Toast.makeText(context, tr("无法打开浏览器"), Toast.LENGTH_SHORT).show() }
        },
        contentPadding = PaddingValues(0.dp)
    ) { Text(tr("在 B 站查看")) }
}

@Composable
private fun DynamicFooter(dynamic: UpDynamic) {
    Row(Modifier.padding(top = NekoSpace.sm), horizontalArrangement = Arrangement.spacedBy(NekoSpace.xl)) {
        @Composable
        fun stat(icon: ImageVector, count: Long) = Row(verticalAlignment = Alignment.CenterVertically) {
            Icon(icon, null, Modifier.size(15.dp), tint = MaterialTheme.colorScheme.onSurfaceVariant)
            Spacer(Modifier.width(4.dp))
            Text(
                formatCount(count), style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        stat(Icons.Outlined.Share, dynamic.forwards)
        stat(Icons.AutoMirrored.Outlined.Comment, dynamic.comments)
        stat(Icons.Outlined.ThumbUp, dynamic.likes)
    }
}
