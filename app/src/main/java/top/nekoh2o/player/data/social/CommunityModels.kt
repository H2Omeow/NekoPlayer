package top.nekoh2o.player.data.social

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.JsonArray
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 动态和私信里的一张图。[url] 会跳转到真正的文件，直接当图片地址用。 */
@Serializable
data class SocialImage(val key: String = "", val url: String = "", val width: Int = 0, val height: Int = 0)

/** 一条动态的点赞和回复。同一条会出现在好几处，都照最近从服务器得知的显示。 */
data class SocialReaction(val likes: Int = 0, val replies: Int = 0, val liked: Boolean = false) {
    /** 点一下以后该是什么样；等服务器回答之前先这样显示。 */
    fun toggled() = copy(liked = !liked, likes = (likes + if (liked) -1 else 1).coerceAtLeast(0))
}

@Serializable
data class SocialReply(
    val id: String = "",
    val target: String = "",
    val user: SocialProfile? = null,
    val text: String = "",
    val replyTo: SocialReplyParent? = null,
    val createdAt: Long = 0,
    val owned: Boolean = false,
    /** 被举报后暂时只有自己看得到。 */
    val hidden: Boolean = false
)

/** 被回复的那条；[text] 是空的表示已经删了。 */
@Serializable
data class SocialReplyParent(val id: String = "", val user: SocialProfile? = null, val text: String = "")

/** 通知中心的一条。 */
@Serializable
data class SocialNotice(
    val id: Long = 0,
    val kind: String = "",
    val actor: SocialProfile? = null,
    val target: String = "",
    val ref: String = "",
    val text: String = "",
    val about: SocialNoticeAbout? = null,
    val createdAt: Long = 0,
    val read: Boolean = false
) {
    /** 以后服务器新加的种类这个版本说不清楚，不显示。 */
    val known: Boolean get() = kind in KINDS

    /** 一句话说清楚发生了什么。 */
    fun title(): String = when (kind) {
        LIKE -> tr("{name} 赞了你的动态", "name" to who)
        REPLY -> tr("{name} 回复了你", "name" to who)
        FOLLOW -> tr("{name} 关注了你", "name" to who)
        COMMENT_LIKE -> tr("{name} 赞了你的歌曲评论", "name" to who)
        COMMENT_REPLY -> tr("{name} 回复了你的歌曲评论", "name" to who)
        REMOVED -> tr("你的内容被管理员删除了")
        MUTED -> tr("你被禁言了，现在不能发内容")
        UNMUTED -> tr("禁言解除了，可以发内容了")
        REPORT_DONE -> tr("你举报的内容处理好了")
        else -> ""
    }

    private val who: String get() = actor?.displayName ?: tr("用户")

    companion object {
        const val LIKE = "like"
        const val REPLY = "reply"
        const val FOLLOW = "follow"
        const val COMMENT_LIKE = "commentLike"
        const val COMMENT_REPLY = "commentReply"
        const val REMOVED = "removed"
        const val MUTED = "muted"
        const val UNMUTED = "unmuted"
        const val REPORT_DONE = "reportDone"
        private val KINDS = setOf(
            LIKE, REPLY, FOLLOW, COMMENT_LIKE, COMMENT_REPLY, REMOVED, MUTED, UNMUTED, REPORT_DONE
        )
    }
}

/** 通知说的是哪条内容。 */
@Serializable
data class SocialNoticeAbout(
    val type: String = "",
    val text: String = "",
    val song: SocialSong? = null,
    val image: String = ""
)

/** 私信里除了文字和歌以外的东西：图片（[images]）或歌单（[playlist]）。 */
@Serializable
data class SocialAttachment(
    val type: String = "",
    val caption: String = "",
    val images: List<SocialImage> = emptyList(),
    val playlist: SocialPlaylist? = null
)

/** 被引用的那条私信。 */
@Serializable
data class SocialQuote(
    val id: String = "",
    val seq: Long = 0,
    val senderId: String = "",
    val name: String = "",
    val kind: String = "text",
    val text: String = "",
    val deleted: Boolean = false
) {
    fun summary(): String = when {
        deleted -> tr("[消息已撤回]")
        kind == "images" -> listOf(tr("[图片]"), text).filter { it.isNotBlank() }.joinToString(" ")
        kind == "playlist" -> tr("[歌单] {name}", "name" to text)
        kind == "song" -> tr("[歌曲] {title}", "title" to text)
        else -> text
    }

    companion object {
        /** 还没发出去时，输入框上方显示的样子。 */
        fun of(message: SocialMessage) = SocialQuote(
            id = message.id,
            seq = message.seq,
            senderId = message.senderId,
            name = message.sender?.displayName.orEmpty(),
            kind = message.attachment?.type ?: message.kind,
            text = message.attachment?.let { it.caption.ifBlank { it.playlist?.name.orEmpty() } }
                ?: message.song?.takeIf { message.kind == "song" }?.let { "${it.nm} - ${it.ar}" }
                ?: message.text
        )
    }
}

/** 私信在列表和系统通知里显示成的一句话；没有内容可说时是空的。 */
fun SocialMessage.summary(): String = when {
    deleted -> tr("[消息已撤回]")
    attachment?.type == "images" -> listOf(tr("[图片]"), attachment.caption).filter { it.isNotBlank() }.joinToString(" ")
    attachment?.type == "playlist" ->
        listOf(tr("[歌单] {name}", "name" to attachment.playlist?.name.orEmpty()), attachment.caption)
            .filter { it.isNotBlank() }.joinToString(" ")
    kind == "song" -> tr("[歌曲] {title}", "title" to (song?.nm ?: tr("分享")))
    else -> text
}

/** 发现页里的一首歌：最近有多少人在听、一共放了几次。 */
@Serializable
data class SocialHotSong(
    val song: SocialSong? = null,
    val platform: String = "",
    val listeners: Int = 0,
    val plays: Int = 0
)

/** 禁言到什么时候（0 是没定期限）、为什么。 */
@Serializable
data class SocialMute(val until: Long = 0, val reason: String = "") {
    /** 接在出错提示后面的几行，没有可说的就是空的。 */
    fun detail(): String = listOfNotNull(
        reason.takeIf { it.isNotBlank() }?.let { tr("原因：{reason}", "reason" to it) },
        until.takeIf { it > 0 }?.let { tr("到 {time} 解除", "time" to socialTime(it)) }
    ).joinToString("") { "\n" + it }
}

// ==================== 请求 ====================
@Serializable
data class PostRequest(
    val text: String,
    val images: List<String>,
    val song: SocialSong?,
    val platform: String,
    val audience: String,
    val clientId: String
)

@Serializable
data class LikeRequest(val liked: Boolean)

@Serializable
data class ReplyRequest(val text: String, val replyTo: String? = null, val clientId: String)

@Serializable
data class NoticeReadRequest(val upTo: Long)

@Serializable
data class ReportRequest(val target: String, val reason: String, val note: String = "")

/** 发给对方的歌单，格式和公开歌单一样。 */
@Serializable
data class MessagePlaylist(val name: String, val description: String, val cover: String, val songs: JsonArray)

@Serializable
data class SendPlaylistRequest(
    val to: String,
    val kind: String,
    val body: String,
    val clientId: String,
    val replyTo: String?,
    val playlist: MessagePlaylist
)

// ==================== 响应 ====================
@Serializable
data class SocialItemResp(val code: Int = -1, val msg: String = "", val item: SocialFeedItem? = null)

@Serializable
data class SocialImageResp(val code: Int = -1, val msg: String = "", val image: SocialImage? = null)

@Serializable
data class SocialLikeResp(
    val code: Int = -1,
    val msg: String = "",
    val liked: Boolean = false,
    val likes: Int = 0,
    val replies: Int = 0
)

/** 回复的一页，从早到晚；下一页从 [cursor] 接着读。 */
@Serializable
data class SocialRepliesResp(
    val code: Int = -1,
    val msg: String = "",
    val replies: List<SocialReply> = emptyList(),
    val cursor: Long = 0,
    val more: Boolean = false
)

@Serializable
data class SocialReplyResp(val code: Int = -1, val msg: String = "", val reply: SocialReply? = null)

@Serializable
data class SocialNoticesResp(
    val code: Int = -1,
    val msg: String = "",
    val notices: List<SocialNotice> = emptyList(),
    val more: Boolean = false,
    val unread: Int = 0
)

@Serializable
data class SocialDiscoverResp(
    val code: Int = -1,
    val msg: String = "",
    val songs: List<SocialHotSong> = emptyList(),
    val playlists: List<SocialPlaylist> = emptyList(),
    val people: List<SocialProfile> = emptyList()
) {
    val isEmpty: Boolean get() = songs.isEmpty() && playlists.isEmpty() && people.isEmpty()
}

/** 推送里的新通知，[unread] 是现在一共多少条没看。 */
@Serializable
data class SocialNoticeEvent(val notice: SocialNotice? = null, val unread: Int = 0)
