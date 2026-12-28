package top.nekoh2o.player.ui.social

import top.nekoh2o.player.i18n.NekoI18n.tr

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.QueueMusic
import androidx.compose.material.icons.filled.Headphones
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material3.*
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import coil.compose.AsyncImage
import top.nekoh2o.player.data.social.SocialListening
import top.nekoh2o.player.data.social.SocialPlaylist
import top.nekoh2o.player.data.social.SocialProfile
import top.nekoh2o.player.data.social.SocialScope
import top.nekoh2o.player.data.social.SocialSong
import top.nekoh2o.player.data.social.SocialVisibility
import top.nekoh2o.player.data.social.socialTime
import top.nekoh2o.player.ui.components.Artwork
import top.nekoh2o.player.ui.components.AvatarFrame
import top.nekoh2o.player.ui.components.EmptyState
import top.nekoh2o.player.ui.components.NekoChip
import top.nekoh2o.player.ui.theme.NekoDefaults
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 头像，戴了头像框就画上。 */
@Composable
internal fun SocialAvatar(profile: SocialProfile?, size: Dp) = Box(Modifier.size(size), contentAlignment = Alignment.Center) {
    if (profile?.avatar.isNullOrBlank()) {
        Box(
            Modifier.fillMaxSize().clip(CircleShape)
                .background(MaterialTheme.colorScheme.surfaceContainerHighest),
            contentAlignment = Alignment.Center
        ) {
            Icon(Icons.Filled.Person, contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
        }
    } else {
        AsyncImage(
            model = profile?.avatar,
            contentDescription = null,
            modifier = Modifier.fillMaxSize().clip(CircleShape)
        )
    }
    AvatarFrame(profile?.frame, size)
}

/** 封面、歌名和歌手，[detail] 接在歌手后面。 */
@Composable
internal fun SongLine(song: SocialSong, modifier: Modifier = Modifier, detail: String? = null) = CoverLine(
    cover = song.pc,
    title = song.nm.ifBlank { tr("未知歌曲") },
    subtitle = listOfNotNull(song.ar.ifBlank { tr("未知歌手") }, detail).joinToString(" · "),
    modifier = modifier
)

/** 歌单，点一下打开。[detail] 是第二行，不给就是歌曲数和简介。 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun PlaylistLine(
    playlist: SocialPlaylist,
    detail: String = listOfNotNull(
        tr("{count} 首歌曲", "count" to playlist.count),
        playlist.description.takeIf { it.isNotBlank() }
    ).joinToString(" · "),
    detailColor: Color = MaterialTheme.colorScheme.onSurfaceVariant,
    onLongClick: (() -> Unit)? = null,
    onOpen: () -> Unit
) = CoverLine(
    cover = playlist.cover,
    title = playlist.name,
    subtitle = detail,
    modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(NekoRadius.cover))
        .combinedClickable(onLongClick = onLongClick, onClick = onOpen),
    placeholder = Icons.AutoMirrored.Filled.QueueMusic,
    subtitleColor = detailColor
)

@Composable
private fun CoverLine(
    cover: String?,
    title: String,
    subtitle: String,
    modifier: Modifier,
    placeholder: ImageVector = Icons.Filled.MusicNote,
    subtitleColor: Color = MaterialTheme.colorScheme.onSurfaceVariant
) {
    Row(modifier, verticalAlignment = Alignment.CenterVertically) {
        Artwork(cover, size = 44.dp, thumbnail = 120, placeholder = placeholder)
        Spacer(Modifier.width(10.dp))
        Column(Modifier.weight(1f)) {
            Text(title, style = MaterialTheme.typography.titleSmall, maxLines = 1, overflow = TextOverflow.Ellipsis)
            Text(
                subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = subtitleColor,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
    }
}

/** 某人正在听的歌，可以一起听。 */
@Composable
internal fun ListeningCard(social: SocialViewModel, entry: SocialListening, modifier: Modifier = Modifier) {
    val song = entry.song ?: return
    Surface(
        modifier,
        shape = RoundedCornerShape(NekoRadius.card),
        color = MaterialTheme.colorScheme.surfaceContainerHigh
    ) {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(
                Modifier.clickable { entry.user?.id?.let(social::openProfile) },
                verticalAlignment = Alignment.CenterVertically
            ) {
                SocialAvatar(entry.user, 24.dp)
                Spacer(Modifier.width(6.dp))
                Text(
                    entry.user?.displayName ?: tr("用户"),
                    style = MaterialTheme.typography.labelLarge,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis
                )
            }
            SongLine(song)
            FilledTonalButton(onClick = { social.listenTogether(entry) }, modifier = Modifier.fillMaxWidth()) {
                Icon(Icons.Filled.Headphones, contentDescription = null, modifier = Modifier.size(18.dp))
                Spacer(Modifier.width(6.dp))
                Text(tr("一起听"))
            }
        }
    }
}

/** 列表里的一个人：点开主页，右边关注。[detail] 是第二行，不给就是简介。 */
@Composable
internal fun PersonRow(social: SocialViewModel, state: SocialUiState, person: SocialProfile, detail: String? = null) {
    Row(
        Modifier.fillMaxWidth().clickable { social.openProfile(person.id) }
            .padding(horizontal = NekoSpace.lg, vertical = NekoSpace.sm),
        verticalAlignment = Alignment.CenterVertically
    ) {
        SocialAvatar(person, 44.dp)
        Spacer(Modifier.width(NekoSpace.md))
        Column(Modifier.weight(1f)) {
            Text(
                person.displayName,
                style = MaterialTheme.typography.titleSmall,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
            Text(
                detail ?: person.bio.ifBlank { "@${person.username}" },
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis
            )
        }
        Spacer(Modifier.width(NekoSpace.sm))
        FollowButton(social, state, person)
    }
}

@Composable
internal fun FollowButton(social: SocialViewModel, state: SocialUiState, person: SocialProfile) {
    when {
        person.isSelf -> Text(tr("这是你"), style = MaterialTheme.typography.labelSmall)
        state.isFollowing(person) -> OutlinedButton(
            onClick = { social.toggleFollow(person) },
            colors = NekoDefaults.outlinedButtonColors()
        ) { Text(tr("已关注")) }
        else -> Button(onClick = { social.toggleFollow(person) }) { Text(tr("关注")) }
    }
}

@Composable
internal fun SocialLoading() {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) { CircularProgressIndicator() }
}

/** 没读出来：说原因，可以重试。 */
@Composable
internal fun SocialFailure(reason: String, onRetry: () -> Unit) {
    EmptyState(Icons.Outlined.CloudOff, reason) {
        OutlinedButton(onClick = onRetry, colors = NekoDefaults.outlinedButtonColors()) { Text(tr("重试")) }
    }
}

/** 一组单选：标题、可选的说明和几个选项。[enabled] 为假时还没读到或正在保存，不能改。 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun ChoiceRow(
    title: String,
    description: String?,
    choices: List<Pair<String, String>>,
    selected: String?,
    enabled: Boolean,
    onSelect: (String) -> Unit
) {
    Column {
        Text(title, style = MaterialTheme.typography.bodyLarge)
        if (description != null) {
            Text(
                description,
                style = MaterialTheme.typography.bodySmall,
                color = MaterialTheme.colorScheme.onSurfaceVariant
            )
        }
        FlowRow(horizontalArrangement = Arrangement.spacedBy(NekoSpace.sm)) {
            choices.forEach { (value, label) ->
                NekoChip(label, selected == value, { if (enabled && selected != value) onSelect(value) })
            }
        }
    }
}

internal fun activityVerb(type: String): String = when (type) {
    "favorite" -> tr("收藏了")
    "comment" -> tr("评论了")
    "playlist" -> tr("公开了歌单")
    else -> tr("分享了")
}

/** [SocialScope] 里一类内容的名字和说明。 */
internal fun scopeLabel(scope: String): Pair<String, String> = when (scope) {
    SocialScope.LISTENING -> tr("正在听") to tr("你此刻在放的歌，看得到的人可以跟你一起听")
    SocialScope.HISTORY -> tr("听歌记录") to tr("主页上的「最近在听」和「听得最多」")
    SocialScope.FAVORITES -> tr("收藏动态") to tr("你收藏了哪首歌")
    SocialScope.COMMENTS -> tr("评论动态") to tr("你在哪首歌下发了评论")
    else -> tr("公开歌单") to tr("你选择公开的那些歌单")
}

internal fun visibilityChoices() = listOf(
    SocialVisibility.NONE to tr("仅自己"),
    SocialVisibility.MUTUAL to tr("互相关注"),
    SocialVisibility.FOLLOWERS to tr("关注我的人"),
    SocialVisibility.EVERYONE to tr("所有人")
)

internal fun shortTime(timestamp: Long): String = socialTime(timestamp)
