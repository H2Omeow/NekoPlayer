package top.nekoh2o.player.data.social

import top.nekoh2o.player.i18n.NekoI18n.tr

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import top.nekoh2o.player.data.model.Song

@Serializable
data class SocialProfile(
    val id: String = "",
    val username: String = "",
    val nickname: String = "",
    val avatar: String = "",
    /** 戴着的头像框，没戴是空的。 */
    val frame: String = "",
    val bio: String = "",
    val followers: Int = 0,
    val following: Int = 0,
    val isFollowing: Boolean = false,
    val followsYou: Boolean = false,
    val isSelf: Boolean = false,
    /** 两人之间有拉黑，不管是谁拉黑谁。 */
    val blocked: Boolean = false,
    /** 是我拉黑了对方；旧服务器不给这一项。 */
    val blockedByMe: Boolean? = null,
    /** 对方没有对你公开听歌记录 / 动态 / 歌单。 */
    val listeningHidden: Boolean = false,
    val activityHidden: Boolean = false,
    val playlistsHidden: Boolean = false,
    val listening: SocialListening? = null,
    val recentSongs: List<SocialPlay> = emptyList(),
    val topSongs: List<SocialPlay> = emptyList(),
    val activities: List<SocialFeedItem> = emptyList(),
    /** 这个人的文字动态。 */
    val posts: List<SocialFeedItem> = emptyList(),
    val playlists: List<SocialPlaylist> = emptyList(),
    /** 发现页里才有：最近在听的歌。 */
    val recent: SocialSong? = null
) {
    val displayName: String get() = nickname.ifBlank { username.ifBlank { tr("用户") } }
    val blockedByYou: Boolean get() = blockedByMe ?: blocked
}

/** 公开的歌单。列表里只有概要，打开时才有 [songs]。 */
@Serializable
data class SocialPlaylist(
    val id: String = "",
    val owner: SocialProfile? = null,
    /** 自己的歌单才有：对应本机的哪一个。 */
    val localId: String = "",
    val name: String = "",
    val description: String = "",
    val cover: String = "",
    val count: Int = 0,
    val createdAt: Long = 0,
    val updatedAt: Long = 0,
    val owned: Boolean = false,
    val likes: Int = 0,
    val songs: List<SocialSong> = emptyList()
)

@Serializable
data class PublishPlaylistRequest(val name: String, val description: String, val songs: JsonArray)

/** 某人正在听的歌，[positionMs] 是 [updatedAt] 那一刻的进度。 */
@Serializable
data class SocialListening(
    val user: SocialProfile? = null,
    val song: SocialSong? = null,
    val platform: String = "",
    val positionMs: Long = 0,
    val durationMs: Long = 0,
    val startedAt: Long = 0,
    val updatedAt: Long = 0
) {
    /** 按报告后过去的时间推算现在放到哪；不知道总长时不推算。 */
    fun positionAt(now: Long): Long {
        if (durationMs <= 0) return positionMs
        return (positionMs + (now - updatedAt).coerceAtLeast(0)).coerceAtMost(durationMs)
    }
}

@Serializable
data class SocialPlay(
    val song: SocialSong? = null,
    val platform: String = "",
    val count: Int = 0,
    val lastAt: Long = 0
)

/** 动态里的一条：文字动态（[text]、[images]、[song]），分享（[share]），公开歌单（[playlist]），或收藏、评论了一首歌（[song]、[text]）。 */
@Serializable
data class SocialFeedItem(
    val type: String = "share",
    val id: String = "",
    val user: SocialProfile? = null,
    val share: SocialShare? = null,
    val playlist: SocialPlaylist? = null,
    val song: SocialSong? = null,
    val platform: String = "",
    val text: String = "",
    val images: List<SocialImage> = emptyList(),
    /** 文字动态给谁看，见 [SocialVisibility]；只有自己的才显示出来。 */
    val audience: String = "",
    val createdAt: Long = 0,
    /** 旧服务器没有点赞和回复，这一项是 null。 */
    val likes: Int? = null,
    val replies: Int = 0,
    val liked: Boolean = false,
    /** 是我发的。 */
    val owned: Boolean = false,
    /** 被举报后暂时只有自己看得到。 */
    val hidden: Boolean = false
) {
    val reaction: SocialReaction? get() = likes?.let { SocialReaction(it, replies, liked) }
}

@Serializable
data class ListeningRequest(
    val song: SocialSong,
    val platform: String,
    val positionMs: Long,
    val durationMs: Long
)

@Serializable
data class ActivityRequest(
    val kind: String,
    val song: SocialSong,
    val platform: String,
    val ref: String = "",
    val removed: Boolean = false
)

/** 公开范围，从严到宽。 */
object SocialVisibility {
    const val NONE = "none"
    const val MUTUAL = "mutual"
    const val FOLLOWERS = "followers"
    const val EVERYONE = "everyone"
}

/** 分别决定给谁看的几类内容。 */
object SocialScope {
    const val LISTENING = "listening"
    const val HISTORY = "history"
    const val FAVORITES = "favorites"
    const val COMMENTS = "comments"
    const val PLAYLISTS = "playlists"
    val all = listOf(LISTENING, HISTORY, FAVORITES, COMMENTS, PLAYLISTS)
}

@Serializable
data class SocialProgress(
    val positionMs: Long = 0,
    val durationMs: Long = 0
)

@Serializable
data class SocialSong(
    val id: Long = 0,
    val nm: String = "",
    val ar: String = "",
    val pc: String? = null,
    val al: String? = null,
    val source: String = "netease",
    val hash: String = "",
    val albumId: String = "",
    val albumAudioId: Long = 0,
    val providerSource: String = "",
    val providerMediaId: String = "",
    val pluginMetadata: String = "",
    val pluginSource: JsonElement? = null,
    val pluginData: JsonElement? = null
) {
    fun toSong(): Song = Song(
        id = id,
        nm = nm.ifBlank { tr("未知歌曲") },
        ar = ar.ifBlank { tr("未知歌手") },
        pc = pc,
        source = source,
        hash = hash,
        albumId = albumId,
        albumAudioId = albumAudioId,
        providerSource = providerSource,
        providerMediaId = providerMediaId,
        pluginMetadata = pluginMetadata,
        pluginSource = pluginSource,
        pluginData = pluginData
    )

    companion object {
        fun from(song: Song): SocialSong = SocialSong(
            id = song.id,
            nm = song.nm,
            ar = song.ar,
            pc = song.pc,
            source = song.source,
            hash = song.hash,
            albumId = song.albumId,
            albumAudioId = song.albumAudioId,
            providerSource = song.providerSource,
            providerMediaId = song.providerMediaId,
            pluginMetadata = song.pluginMetadata,
            pluginSource = song.pluginSource,
            pluginData = song.pluginData
        )
    }
}

fun platformLabel(song: Song): String = when (song.source) {
    "netease" -> tr("网易云音乐")
    "kugou" -> tr("酷狗音乐")
    "animemusic-kg" -> tr("内置音源")
    "animemusic-kw" -> tr("内置音源")
    "animemusic-wy" -> tr("内置音源")
    "animemusic-tx" -> tr("内置音源")
    "animemusic-mg" -> tr("内置音源")
    "animemusic-bilibili" -> tr("B站")
    else -> song.source.ifBlank { tr("音乐") }
}

@Serializable
data class SocialMessage(
    val id: String = "",
    val seq: Long = 0,
    val conversationId: String = "",
    val sender: SocialProfile? = null,
    val senderId: String = "",
    val kind: String = "text",
    val text: String = "",
    val song: SocialSong? = null,
    val shareToken: String? = null,
    /** 有它时 [text] 是给旧版看的，不要显示。 */
    val attachment: SocialAttachment? = null,
    val quote: SocialQuote? = null,
    val createdAt: Long = 0,
    val deleted: Boolean = false,
    val owned: Boolean = false
)

@Serializable
data class SocialConversation(
    val id: String = "",
    val peer: SocialProfile? = null,
    val peerId: String = "",
    val lastMessage: SocialMessage? = null,
    val unread: Int = 0,
    val updatedAt: Long = 0,
    val createdAt: Long = 0
)

@Serializable
data class SocialShare(
    val token: String = "",
    val url: String = "",
    val appUrl: String = "",
    val platform: String = tr("音乐"),
    val song: SocialSong = SocialSong(),
    val message: String = "",
    val lyricSnippet: String = "",
    val progress: SocialProgress? = null,
    val sharer: SocialProfile? = null,
    val createdAt: Long = 0,
    val revoked: Boolean = false,
    val owned: Boolean = false
)

@Serializable
data class ShareOptions(
    val showSharer: Boolean = true,
    val cover: Boolean = true,
    val album: Boolean = false,
    val lyric: Boolean = false,
    val progress: Boolean = false
)

@Serializable
data class ShareRequest(
    val song: SocialSong,
    val platform: String = tr("音乐"),
    val message: String = "",
    val options: ShareOptions = ShareOptions(),
    val lyricSnippet: String = "",
    val progress: SocialProgress? = null
)

@Serializable
data class SendMessageRequest(
    val to: String,
    val kind: String,
    val body: String = "",
    val song: SocialSong? = null,
    val platform: String = "",
    val images: List<String>? = null,
    /** 引用的那条消息。 */
    val replyTo: String? = null,
    val clientId: String
)

@Serializable
data class FollowRequest(val following: Boolean)

@Serializable
data class BlockRequest(val blocked: Boolean = true)

@Serializable
data class ReadRequest(val seq: Long)

@Serializable
data class CreateConversationRequest(val peer: String)

/** 自己的设置：谁能私信，各类内容给谁看，戴哪个头像框。旧服务器只有 [listening] 和 [activity] 两项。 */
@Serializable
data class SocialPreferences(
    val dmPolicy: String = "everyone",
    val listening: String? = null,
    val history: String? = null,
    val favorites: String? = null,
    val comments: String? = null,
    val playlists: String? = null,
    val activity: String? = null,
    /** 正在戴的头像框，没戴是空的。 */
    val frame: String = "",
    /** 已经有的头像框。 */
    val frames: List<String> = emptyList(),
    /** 出现在别人的发现页里；旧服务器没有这一项。 */
    val discoverable: Boolean? = null
) {
    /** [scope] 是 [SocialScope] 里的一类。 */
    fun of(scope: String): String = when (scope) {
        SocialScope.LISTENING -> listening
        SocialScope.HISTORY -> history ?: listening
        SocialScope.FAVORITES -> favorites ?: activity
        SocialScope.COMMENTS -> comments ?: activity
        else -> playlists
    } ?: SocialVisibility.MUTUAL

    companion object {
        /** 私信那一项的名字，其余各项见 [SocialScope]。 */
        const val DM_POLICY = "dmPolicy"
        const val FRAME = "frame"
        const val DISCOVERABLE = "discoverable"
    }
}

// ==================== 响应包装 ====================
@Serializable
data class SocialPresenceResp(
    val code: Int = -1,
    val msg: String = "",
    val online: Map<String, Boolean> = emptyMap()
)

@Serializable
data class SocialConversationsResp(
    val code: Int = -1,
    val msg: String = "",
    val conversations: List<SocialConversation> = emptyList()
)

@Serializable
data class SocialConversationResp(
    val code: Int = -1,
    val msg: String = "",
    val conversation: SocialConversation? = null
)

@Serializable
data class SocialMessagesResp(
    val code: Int = -1,
    val msg: String = "",
    val messages: List<SocialMessage> = emptyList(),
    val conversation: SocialConversation? = null
)

@Serializable
data class SocialSendResp(
    val code: Int = -1,
    val msg: String = "",
    val message: SocialMessage? = null,
    val conversation: SocialConversation? = null,
    val duplicate: Boolean = false
)

@Serializable
data class SocialReadResp(
    val code: Int = -1,
    val msg: String = "",
    val unread: Int = 0,
    val lastSeq: Long = 0
)

@Serializable
data class SocialProfileResp(
    val code: Int = -1,
    val msg: String = "",
    val profile: SocialProfile? = null
)

@Serializable
data class SocialSearchResp(
    val code: Int = -1,
    val msg: String = "",
    val users: List<SocialProfile> = emptyList()
)

/** 粉丝或关注的人的一页；[more] 表示后面还有。 */
@Serializable
data class SocialPeopleResp(
    val code: Int = -1,
    val msg: String = "",
    val users: List<SocialProfile> = emptyList(),
    val more: Boolean = false
)

@Serializable
data class SocialPlaylistsResp(
    val code: Int = -1,
    val msg: String = "",
    val playlists: List<SocialPlaylist> = emptyList()
)

@Serializable
data class SocialPlaylistResp(
    val code: Int = -1,
    val msg: String = "",
    val playlist: SocialPlaylist? = null
)

@Serializable
data class SocialFollowResp(
    val code: Int = -1,
    val msg: String = "",
    val following: Boolean = false,
    val followers: Int = 0,
    val followingCount: Int = 0
)

@Serializable
data class SocialBlockResp(
    val code: Int = -1,
    val msg: String = "",
    val blocked: Boolean = false
)

@Serializable
data class SocialFeedResp(
    val code: Int = -1,
    val msg: String = "",
    val shares: List<SocialShare> = emptyList(),
    /** 新版服务器才有；旧服务器只给 [shares]。 */
    val items: List<SocialFeedItem>? = null
) {
    fun timeline(): List<SocialFeedItem> = items ?: shares.map {
        SocialFeedItem("share", "s" + it.token, it.sharer, it, createdAt = it.createdAt)
    }
}

@Serializable
data class SocialListeningResp(
    val code: Int = -1,
    val msg: String = "",
    val listening: List<SocialListening> = emptyList()
)

@Serializable
data class SocialOkResp(val code: Int = -1, val msg: String = "")

@Serializable
data class SocialShareResp(
    val code: Int = -1,
    val msg: String = "",
    val share: SocialShare? = null
)

@Serializable
data class SocialPreferencesResp(
    val code: Int = -1,
    val msg: String = "",
    val preferences: SocialPreferences = SocialPreferences(),
    /** 刚送的头像框，已经替用户戴上了；只在送的那一次出现。 */
    val frameNew: String = ""
)

@Serializable
data class SocialUnreadResp(
    val code: Int = -1,
    val msg: String = "",
    val unread: Int = 0,
    val notices: Int = 0
)

@Serializable
data class SocialMessageEvent(
    val message: SocialMessage? = null,
    val conversation: SocialConversation? = null,
    val peerId: String = ""
)

@Serializable
data class SocialMessageDeletedEvent(val messageId: String = "", val conversationId: String = "")

@Serializable
data class SocialErrorMessage(val code: Int = 0, val msg: String = "", val mute: SocialMute? = null)

class SocialException(message: String, val status: Int = 0) : Exception(message)
