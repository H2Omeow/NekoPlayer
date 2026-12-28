package top.nekoh2o.player.ui.social

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.PlaylistAdd
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.MoreVert
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.outlined.AccountCircle
import androidx.compose.material.icons.outlined.Block
import androidx.compose.material.icons.outlined.Flag
import androidx.compose.material.icons.outlined.Lock
import androidx.compose.material.icons.outlined.PeopleOutline
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.saveable.rememberSaveableStateHolder
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import top.nekoh2o.player.data.model.Playlist
import top.nekoh2o.player.data.social.PlaylistPublisher
import top.nekoh2o.player.data.social.SocialPlay
import top.nekoh2o.player.data.social.SocialPlaylist
import top.nekoh2o.player.data.social.SocialPreferences
import top.nekoh2o.player.data.social.SocialProfile
import top.nekoh2o.player.data.social.SocialScope
import top.nekoh2o.player.ui.PlayerViewModel
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.InlineNotice
import top.nekoh2o.player.ui.components.NekoAlertDialog
import top.nekoh2o.player.ui.components.NekoBottomSheet
import top.nekoh2o.player.ui.components.NekoDropdownMenu
import top.nekoh2o.player.ui.components.avatarFrameName
import top.nekoh2o.player.ui.screens.SongComments
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 用户主页弹窗，放在最上层（见 MainActivity）。粉丝、歌单、隐私设置都在里面一层层打开，可以返回。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun SocialPanelHost(social: SocialViewModel) {
    val state by social.state.collectAsState()
    state.reporting?.let { SocialReportDialog(social, it) }
    if (state.panels.isEmpty()) return
    NekoBottomSheet(
        onDismissRequest = social::closePanels,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ) {
        BackHandler(enabled = state.panels.size > 1, onBack = social::back)
        PanelContent(social, state)
    }
}

/** 最上面的那一层：标题栏（能返回时有返回）和内容。高度固定，换一层时弹窗不跳。 */
@Composable
internal fun PanelContent(social: SocialViewModel, state: SocialUiState) {
    val panel = state.panels.last()
    // 每一层记着自己翻到了哪，返回时还在原来的位置
    val places = rememberSaveableStateHolder()
    Column(Modifier.fillMaxWidth().fillMaxHeight(0.92f)) {
        Row(
            Modifier.fillMaxWidth().heightIn(min = 48.dp).padding(horizontal = NekoSpace.sm),
            verticalAlignment = Alignment.CenterVertically
        ) {
            if (state.panels.size > 1) {
                IconButton(onClick = social::back) {
                    Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = tr("返回"))
                }
            } else Spacer(Modifier.width(NekoSpace.sm))
            Text(
                when (panel) {
                    is SocialPanel.Profile -> tr("个人主页")
                    is SocialPanel.People ->
                        if (panel.followers) tr("{name} 的粉丝", "name" to panel.person.displayName)
                        else tr("{name} 关注的人", "name" to panel.person.displayName)
                    is SocialPanel.Playlist -> if (panel.messageId == null) tr("公开歌单") else tr("歌单")
                    is SocialPanel.Privacy -> tr("隐私设置")
                    is SocialPanel.Item -> tr("动态详情")
                    is SocialPanel.Likers -> tr("点赞的人")
                    is SocialPanel.Notices -> tr("通知")
                    is SocialPanel.Comments -> tr("评论")
                },
                style = MaterialTheme.typography.titleMedium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
        Box(Modifier.fillMaxWidth().weight(1f)) {
            places.SaveableStateProvider(panel.key) {
                when (panel) {
                    is SocialPanel.Profile -> Loaded(social, panel, panel.profile) { ProfileContent(social, state, it) }
                    is SocialPanel.People -> PeopleContent(social, state, panel)
                    is SocialPanel.Playlist -> Loaded(social, panel, panel.playlist) { PlaylistContent(social, it) }
                    is SocialPanel.Privacy -> Loaded(social, panel, state.preferences) { PrivacyContent(social, state, it) }
                    is SocialPanel.Item -> Loaded(social, panel, panel.item) { ItemContent(social, state, panel, it) }
                    is SocialPanel.Likers -> Loaded(social, panel, panel.users) { LikersContent(social, state, it) }
                    is SocialPanel.Notices -> NoticesContent(social, panel)
                    is SocialPanel.Comments -> SongComments(
                        panel.song, Modifier.fillMaxSize(), site = true,
                        onOpenProfile = social::openProfile, onReport = { social.community.openReport("c$it") }
                    )
                }
            }
        }
        // 主界面的提示条被这个弹窗挡住了，在这里也显示
        state.toast?.let { InlineNotice(it, Modifier.padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm)) }
    }
}

/** 有内容就显示，没有就是正在读，或者说没读出来的原因。 */
@Composable
private fun <T : Any> Loaded(social: SocialViewModel, panel: SocialPanel, value: T?, content: @Composable (T) -> Unit) {
    val error = panel.error
    when {
        value != null -> content(value)
        error != null -> SocialFailure(error, social::retryPanel)
        else -> SocialLoading()
    }
}

/** 用户主页：资料、正在听、公开歌单、最近在听、听得最多、动态。 */
@Composable
private fun ProfileContent(social: SocialViewModel, state: SocialUiState, profile: SocialProfile) {
    LazyColumn(
        Modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = NekoSpace.xl, end = NekoSpace.xl, bottom = NekoSpace.xl),
        verticalArrangement = Arrangement.spacedBy(NekoSpace.sm)
    ) {
        item(key = "head") { ProfileHeader(social, state, profile) }
        profile.listening?.let { entry ->
            item(key = "nowtitle") { SectionTitle(tr("正在听")) }
            item(key = "now") {
                if (profile.isSelf) entry.song?.let { SongLine(it, detail = entry.platform.ifBlank { null }) }
                else ListeningCard(social, entry.copy(user = entry.user ?: profile), Modifier.fillMaxWidth())
            }
        }
        if (profile.playlists.isNotEmpty()) {
            item(key = "lists") { SectionTitle(tr("公开歌单")) }
            items(profile.playlists, key = { "p" + it.id }) { playlist ->
                PlaylistLine(playlist) { social.openPlaylist(playlist.id) }
            }
        }
        if (profile.listeningHidden) {
            item(key = "hidden") { Note(tr("对方没有向你公开听歌记录")) }
        } else {
            plays(social, "recent", tr("最近在听"), profile.recentSongs.take(5)) { shortTime(it.lastAt) }
            plays(social, "top", tr("听得最多"), profile.topSongs.take(5)) { tr("{count} 次", "count" to it.count) }
            if (profile.recentSongs.isEmpty() && profile.listening == null) {
                item(key = "noplays") { Note(tr("还没有听歌记录")) }
            }
        }
        val acts = (profile.posts + profile.activities.takeUnless { profile.activityHidden }.orEmpty().take(10))
            .distinctBy { it.id }.sortedByDescending { it.createdAt }
        if (acts.isNotEmpty()) {
            item(key = "acts") { SectionTitle(tr("动态")) }
            // 主页给的没带发的人，补上才点得开头像、说得出是谁
            items(acts, key = { "a" + it.id }) { ItemCard(social, state, if (it.user == null) it.copy(user = profile) else it) }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ProfileHeader(social: SocialViewModel, state: SocialUiState, profile: SocialProfile) {
    var confirming by remember { mutableStateOf(false) }
    var choosingFrame by remember { mutableStateOf(false) }
    val prefs = state.preferences.takeIf { profile.isSelf }
    val frames = prefs?.frames.orEmpty().filter { avatarFrameName(it) != null }
    // 自己的以设置里的为准，换了马上变
    val person = if (prefs != null) profile.copy(frame = prefs.frame) else profile
    Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
        // 给头像框留出伸到外面的那一圈
        Box(Modifier.padding(if (person.frame.isEmpty()) 0.dp else NekoSpace.md)) { SocialAvatar(person, 76.dp) }
        Spacer(Modifier.height(NekoSpace.md))
        Text(profile.displayName, style = MaterialTheme.typography.headlineSmall, textAlign = TextAlign.Center)
        Text(
            listOfNotNull(
                "@${profile.username}",
                when {
                    state.isFollowing(profile) && profile.followsYou -> tr("互相关注")
                    profile.followsYou -> tr("关注了你")
                    else -> null
                }
            ).joinToString(" · "),
            style = MaterialTheme.typography.bodySmall,
            color = MaterialTheme.colorScheme.onSurfaceVariant
        )
        if (profile.bio.isNotBlank()) {
            Spacer(Modifier.height(NekoSpace.sm))
            Text(profile.bio, style = MaterialTheme.typography.bodyMedium, textAlign = TextAlign.Center)
        }
        Spacer(Modifier.height(NekoSpace.xs))
        Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            TextButton(onClick = { social.openPeople(profile, followers = true) }) {
                Text(tr("{count} 粉丝", "count" to profile.followers))
            }
            TextButton(onClick = { social.openPeople(profile, followers = false) }) {
                Text(tr("{count} 关注", "count" to profile.following))
            }
        }
        if (profile.isSelf) {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm, Alignment.CenterHorizontally)) {
                OutlinedButton(onClick = social::openPrivacy, colors = NekoDefaults.outlinedButtonColors()) {
                    Icon(Icons.Outlined.Lock, contentDescription = null, modifier = Modifier.size(18.dp))
                    Spacer(Modifier.width(NekoSpace.xs))
                    Text(tr("隐私设置"))
                }
                if (frames.isNotEmpty()) {
                    OutlinedButton(onClick = { choosingFrame = true }, colors = NekoDefaults.outlinedButtonColors()) {
                        Icon(Icons.Outlined.AccountCircle, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(NekoSpace.xs))
                        Text(tr("头像框"))
                    }
                }
            }
        } else {
            FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm, Alignment.CenterHorizontally)) {
                FollowButton(social, state, profile)
                OutlinedButton(
                    onClick = {
                        social.closePanels()
                        social.openChat(profile.id)
                    },
                    colors = NekoDefaults.outlinedButtonColors()
                ) { Text(tr("私信")) }
                PersonMenu(
                    blocked = profile.blockedByYou,
                    onBlock = { confirming = true },
                    onReport = { social.community.openReport("u" + profile.id) }
                )
            }
        }
    }
    if (choosingFrame) FrameDialog(person, frames, !state.savingPreferences, social::wearFrame) { choosingFrame = false }
    if (confirming) {
        NekoAlertDialog(
            onDismissRequest = { confirming = false },
            title = { Text(if (profile.blockedByYou) tr("取消拉黑？") else tr("拉黑该用户？")) },
            text = { Text(if (profile.blockedByYou) tr("取消后可以重新关注和私信。") else tr("拉黑后双方无法私信或关注。")) },
            confirmButton = {
                TextButton(onClick = {
                    confirming = false
                    social.toggleBlock(profile)
                }) { Text(tr("确定")) }
            },
            dismissButton = { TextButton(onClick = { confirming = false }) { Text(tr("取消")) } }
        )
    }
}

@Composable
private fun PersonMenu(blocked: Boolean, onBlock: () -> Unit, onReport: () -> Unit) {
    var expanded by remember { mutableStateOf(false) }
    Box {
        IconButton(onClick = { expanded = true }) { Icon(Icons.Filled.MoreVert, contentDescription = tr("更多")) }
        NekoDropdownMenu(expanded, { expanded = false }) {
            MenuLine(if (blocked) tr("取消拉黑") else tr("拉黑"), Icons.Outlined.Block) { expanded = false; onBlock() }
            MenuLine(tr("举报"), Icons.Outlined.Flag) { expanded = false; onReport() }
        }
    }
}

/** 点哪个头像框就戴哪个，第一个是不戴。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun FrameDialog(
    person: SocialProfile,
    frames: List<String>,
    enabled: Boolean,
    onWear: (String) -> Unit,
    onDismiss: () -> Unit
) = NekoAlertDialog(
    onDismissRequest = onDismiss,
    title = { Text(tr("头像框")) },
    text = {
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(NekoSpace.md),
            verticalArrangement = Arrangement.spacedBy(NekoSpace.md)
        ) {
            (listOf("") + frames).forEach { frame ->
                val selected = frame == person.frame
                Column(
                    Modifier.clip(RoundedCornerShape(NekoRadius.card))
                        .background(if (selected) MaterialTheme.colorScheme.primary.copy(alpha = 0.16f) else Color.Transparent)
                        .selectable(selected, enabled = enabled, role = Role.RadioButton) { onWear(frame) }
                        .width(112.dp).padding(vertical = NekoSpace.lg),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(NekoSpace.lg)
                ) {
                    SocialAvatar(person.copy(frame = frame), 56.dp)
                    Text(avatarFrameName(frame) ?: tr("不戴"), style = MaterialTheme.typography.labelLarge)
                }
            }
        }
    },
    confirmButton = { TextButton(onClick = onDismiss) { Text(tr("完成")) } }
)

private fun LazyListScope.plays(
    social: SocialViewModel,
    key: String,
    title: String,
    plays: List<SocialPlay>,
    detail: (SocialPlay) -> String
) {
    if (plays.isEmpty()) return
    item(key = key) { SectionTitle(title) }
    itemsIndexed(plays, key = { index, _ -> key + index }) { _, play ->
        val song = play.song ?: return@itemsIndexed
        Row(verticalAlignment = Alignment.CenterVertically) {
            SongLine(song, Modifier.weight(1f), detail = detail(play))
            TextButton(onClick = { social.play(song) }) { Text(tr("播放")) }
        }
    }
}

@Composable
private fun SectionTitle(text: String) {
    Text(text, style = MaterialTheme.typography.titleSmall, modifier = Modifier.padding(top = NekoSpace.md))
}

@Composable
private fun Note(text: String, modifier: Modifier = Modifier.padding(top = NekoSpace.md)) {
    Text(
        text,
        style = MaterialTheme.typography.bodySmall,
        color = MaterialTheme.colorScheme.onSurfaceVariant,
        modifier = modifier
    )
}

/** 粉丝或关注的人，翻到底自动接着读。 */
@Composable
private fun PeopleContent(social: SocialViewModel, state: SocialUiState, panel: SocialPanel.People) {
    val error = panel.error
    when {
        panel.users.isEmpty() && error != null -> SocialFailure(error, social::retryPanel)
        panel.users.isEmpty() && !panel.more -> EmptyState(
            Icons.Outlined.PeopleOutline,
            if (panel.followers) tr("还没有粉丝") else tr("还没有关注任何人")
        )
        else -> LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
            items(panel.users, key = { it.id }) { PersonRow(social, state, it) }
            if (panel.more) item(key = "more") {
                Box(Modifier.fillMaxWidth().padding(NekoSpace.lg), contentAlignment = Alignment.Center) {
                    if (error != null) {
                        TextButton(onClick = social::retryPanel) { Text(tr("没读出来，点这里重试")) }
                    } else {
                        // 露出来了就接着读下一页
                        LaunchedEffect(panel.offset) { social.loadPeople(panel.key) }
                        CircularProgressIndicator()
                    }
                }
            }
        }
    }
}

/** 别人（或自己）公开的歌单。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun PlaylistContent(social: SocialViewModel, playlist: SocialPlaylist) {
    var confirming by remember { mutableStateOf(false) }
    LazyColumn(Modifier.fillMaxSize(), contentPadding = PaddingValues(bottom = NekoSpace.xl)) {
        item(key = "head") {
            Column(
                Modifier.padding(horizontal = NekoSpace.xl).padding(bottom = NekoSpace.md),
                verticalArrangement = Arrangement.spacedBy(NekoSpace.md)
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Artwork(
                        playlist.cover, size = 104.dp, thumbnail = 300,
                        placeholder = Icons.AutoMirrored.Filled.QueueMusic
                    )
                    Spacer(Modifier.width(NekoSpace.lg))
                    Column(Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(NekoSpace.xs)) {
                        Text(
                            playlist.name,
                            style = MaterialTheme.typography.titleLarge,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis
                        )
                        playlist.owner?.let { owner ->
                            Row(
                                Modifier.clickable { social.openProfile(owner.id) }.padding(vertical = NekoSpace.xs),
                                verticalAlignment = Alignment.CenterVertically
                            ) {
                                SocialAvatar(owner, 22.dp)
                                Spacer(Modifier.width(NekoSpace.sm))
                                Text(
                                    owner.displayName,
                                    style = MaterialTheme.typography.bodyMedium,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis
                                )
                            }
                        }
                        Note(
                            listOfNotNull(
                                tr("{count} 首歌曲", "count" to playlist.count),
                                // 私信里的歌单发出去就不变了，没有更新时间
                                playlist.updatedAt.takeIf { it > 0 }?.let { tr("{time} 更新", "time" to shortTime(it)) }
                            ).joinToString(" · "),
                            Modifier
                        )
                    }
                }
                if (playlist.description.isNotBlank()) {
                    Text(playlist.description, style = MaterialTheme.typography.bodyMedium)
                }
                FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                    Button(onClick = { social.playPlaylist(playlist) }, enabled = playlist.songs.isNotEmpty()) {
                        Icon(Icons.Filled.PlayArrow, contentDescription = null, modifier = Modifier.size(18.dp))
                        Spacer(Modifier.width(NekoSpace.xs))
                        Text(tr("播放全部"))
                    }
                    if (playlist.owned) {
                        OutlinedButton(onClick = { confirming = true }, colors = NekoDefaults.outlinedButtonColors()) {
                            Text(tr("取消公开"))
                        }
                    } else {
                        OutlinedButton(
                            onClick = { social.keepPlaylist(playlist) },
                            enabled = playlist.songs.isNotEmpty(),
                            colors = NekoDefaults.outlinedButtonColors()
                        ) {
                            Icon(
                                Icons.AutoMirrored.Filled.PlaylistAdd, contentDescription = null,
                                modifier = Modifier.size(18.dp)
                            )
                            Spacer(Modifier.width(NekoSpace.xs))
                            Text(tr("存到我的歌单"))
                        }
                    }
                }
            }
        }
        itemsIndexed(playlist.songs) { index, song ->
            SongLine(
                song,
                Modifier.fillMaxWidth().clickable { social.playPlaylist(playlist, index) }
                    .padding(horizontal = NekoSpace.xl, vertical = NekoSpace.sm)
            )
        }
    }
    if (confirming) {
        NekoAlertDialog(
            onDismissRequest = { confirming = false },
            title = { Text(tr("不再公开「{name}」？", "name" to playlist.name)) },
            text = { Text(tr("别人不能再打开它。你自己的歌单不受影响。")) },
            confirmButton = {
                TextButton(onClick = {
                    confirming = false
                    social.unpublish(playlist)
                }) { Text(tr("取消公开")) }
            },
            dismissButton = { TextButton(onClick = { confirming = false }) { Text(tr("保持公开")) } }
        )
    }
}

/** 自己的隐私设置：谁能私信，几类内容分别给谁看。 */
@Composable
private fun PrivacyContent(social: SocialViewModel, state: SocialUiState, prefs: SocialPreferences) {
    val enabled = !state.savingPreferences
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState())
            .padding(start = NekoSpace.xl, end = NekoSpace.xl, bottom = NekoSpace.xl),
        verticalArrangement = Arrangement.spacedBy(NekoSpace.lg)
    ) {
        ChoiceRow(
            tr("私信接收范围"), null,
            listOf("everyone" to tr("所有人"), "following" to tr("我关注的人")),
            prefs.dmPolicy, enabled
        ) { social.setPreference(SocialPreferences.DM_POLICY, it) }
        SocialScope.all.forEach { scope ->
            val (title, description) = scopeLabel(scope)
            ChoiceRow(title, description, visibilityChoices(), prefs.of(scope), enabled) { social.setPreference(scope, it) }
        }
        // 旧服务器没有这一项
        prefs.discoverable?.let { on ->
            Row(
                Modifier.fillMaxWidth().toggleable(on, enabled = enabled, role = Role.Switch, onValueChange = social::setDiscoverable),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f)) {
                    Text(tr("出现在别人的发现页里"), style = MaterialTheme.typography.bodyLarge)
                    Note(tr("关掉后，你和你的歌单不会被推荐给别人。别人仍然能搜到你。"), Modifier)
                }
                Spacer(Modifier.width(NekoSpace.md))
                Switch(checked = on, onCheckedChange = null, enabled = enabled)
            }
        }
    }
}

// ==================== 公开自己的歌单 ====================

/** 「公开歌单」弹窗，从歌单页打开。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun PublishPlaylistSheet(vm: PlayerViewModel) {
    val social = vm.socialVm
    val state by social.state.collectAsState()
    val library by vm.ui.collectAsState()
    val publishing = state.publishing ?: return
    val playlist = library.playlists.firstOrNull { it.id == publishing.playlistId } ?: return
    NekoBottomSheet(onDismissRequest = social::closePublish) { PublishContent(social, state, publishing, playlist) }
}

@Composable
private fun PublishContent(social: SocialViewModel, state: SocialUiState, publishing: PublishState, playlist: Playlist) {
    val published = state.published?.get(playlist.id)
    val total = PlaylistPublisher.shareable(playlist).run { first.size + second.size }
    val shared = minOf(total, PlaylistPublisher.MAX_SONGS)
    val left = playlist.songs.size + playlist.foreignSongs.size - shared
    // 读到现状以后，用原来的简介开头
    var description by rememberSaveable(publishing.ready) { mutableStateOf(published?.description.orEmpty()) }
    Column(
        Modifier.fillMaxWidth().verticalScroll(rememberScrollState())
            .padding(horizontal = NekoSpace.xl).padding(bottom = NekoSpace.xl),
        verticalArrangement = Arrangement.spacedBy(NekoSpace.md)
    ) {
        Text(
            if (published != null) tr("已公开的歌单") else tr("公开歌单"),
            style = MaterialTheme.typography.titleLarge
        )
        Text(
            if (published != null) tr("「{name}」正在公开，你在歌单里做的改动会自动更新过去。", "name" to playlist.name)
            else tr("公开后，「{name}」会出现在你的主页和动态里，看得到的人可以播放，也可以存成自己的歌单。", "name" to playlist.name),
            style = MaterialTheme.typography.bodyMedium
        )
        if (left > 0) {
            Note(
                tr("只包含其中 {songs} 首在线歌曲，另外 {left} 首不会公开。", "songs" to shared, "left" to left),
                Modifier
            )
        }
        if (publishing.ready) {
            OutlinedTextField(
                value = description,
                onValueChange = { description = it.take(300) },
                modifier = Modifier.fillMaxWidth(),
                placeholder = { Text(tr("介绍一下这个歌单（可选）")) },
                maxLines = 4,
                colors = NekoDefaults.textFieldColors()
            )
            ChoiceRow(
                tr("谁能看到"), tr("对你公开的所有歌单都生效"), visibilityChoices(),
                state.preferences?.of(SocialScope.PLAYLISTS), !publishing.busy && !state.savingPreferences
            ) { social.setPreference(SocialScope.PLAYLISTS, it) }
        }
        publishing.error?.let {
            Text(it, color = MaterialTheme.colorScheme.error, style = MaterialTheme.typography.bodySmall)
        }
        when {
            publishing.ready -> Row(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
                Button(
                    onClick = { social.publish(description) },
                    enabled = !publishing.busy && (published != null || total > 0)
                ) { Text(if (published != null) tr("保存") else tr("公开")) }
                if (published != null) {
                    TextButton(onClick = { social.unpublish() }, enabled = !publishing.busy) {
                        Text(tr("取消公开"), color = MaterialTheme.colorScheme.error)
                    }
                }
            }
            publishing.busy -> CircularProgressIndicator(Modifier.align(Alignment.CenterHorizontally))
            else -> Button(onClick = { social.openPublish(playlist.id) }) { Text(tr("重试")) }
        }
    }
}
