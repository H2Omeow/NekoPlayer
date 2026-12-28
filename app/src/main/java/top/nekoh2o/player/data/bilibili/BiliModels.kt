package top.nekoh2o.player.data.bilibili

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable

/**
 * B 站接口 DTO。字段名与线上 JSON 对齐，缺失字段一律给默认值，
 * 这样接口小改动不会因为反序列化失败把整页打挂。
 */
@Serializable
data class BiliResp<T>(
    val code: Int = -1,
    val message: String = "",
    val ttl: Int = 0,
    val data: T? = null
)

@Serializable
data class BiliWbiImg(
    @SerialName("img_url") val imgUrl: String = "",
    @SerialName("sub_url") val subUrl: String = ""
)

@Serializable
data class BiliLevelInfo(@SerialName("current_level") val current: Int = 0)

@Serializable
data class BiliNavData(
    @SerialName("isLogin") val isLogin: Boolean = false,
    val mid: Long = 0,
    val uname: String = "",
    val face: String = "",
    val money: Double = 0.0,
    @SerialName("level_info") val level: BiliLevelInfo = BiliLevelInfo(),
    /** 1 = 大会员在有效期内。 */
    @SerialName("vipStatus") val vipStatus: Int = 0,
    @SerialName("wbi_img") val wbiImg: BiliWbiImg = BiliWbiImg()
)

@Serializable
data class BiliSearchVideo(
    val aid: Long = 0,
    val bvid: String = "",
    val title: String = "",
    val pic: String = "",
    val author: String = "",
    val mid: Long = 0,
    val play: Long = 0,
    @SerialName("video_review") val videoReview: Long = 0,
    val duration: String = "",
    val pubdate: Long = 0,
    val description: String = "",
    val tag: String = ""
)

@Serializable
data class BiliSearchData(
    val page: Int = 1,
    @SerialName("numPages") val numPages: Int = 1,
    @SerialName("numResults") val numResults: Int = 0,
    val result: List<BiliSearchVideo> = emptyList()
)

@Serializable
data class BiliOwner(
    val mid: Long = 0,
    val name: String = "",
    val face: String = ""
)

@Serializable
data class BiliStat(
    val view: Long = 0,
    val danmaku: Long = 0,
    val reply: Long = 0,
    val favorite: Long = 0,
    val coin: Long = 0,
    val share: Long = 0,
    val like: Long = 0
)

@Serializable
data class BiliPageInfo(
    val cid: Long = 0,
    val page: Int = 1,
    val part: String = "",
    val duration: Int = 0,
    val dimension: BiliDimension = BiliDimension()
)

/** 画面尺寸；[rotate] 为 1 时宽高要对换。 */
@Serializable
data class BiliDimension(val width: Int = 0, val height: Int = 0, val rotate: Int = 0) {
    val portrait: Boolean get() = if (rotate == 1) width > height else height > width
}

@Serializable
data class BiliViewData(
    val bvid: String = "",
    val aid: Long = 0,
    val cid: Long = 0,
    val title: String = "",
    val pic: String = "",
    val desc: String = "",
    val duration: Int = 0,
    val pubdate: Long = 0,
    val owner: BiliOwner = BiliOwner(),
    val stat: BiliStat = BiliStat(),
    val pages: List<BiliPageInfo> = emptyList(),
    val tname: String = "",
    val copyright: Int = 1,
    val rights: BiliRights = BiliRights(),
    @SerialName("ugc_season") val season: BiliSeasonData? = null
)

@Serializable
data class BiliRights(@SerialName("is_stein_gate") val isSteinGate: Int = 0)

/** 合集（`view.ugc_season`）。 */
@Serializable
data class BiliSeasonData(
    val id: Long = 0,
    val title: String = "",
    val sections: List<BiliSeasonSection> = emptyList()
)

@Serializable
data class BiliSeasonSection(
    val title: String = "",
    val episodes: List<BiliSeasonEpisode> = emptyList()
)

@Serializable
data class BiliSeasonEpisode(
    val bvid: String = "",
    val aid: Long = 0,
    val cid: Long = 0,
    val title: String = "",
    val arc: BiliSeasonArc = BiliSeasonArc()
)

@Serializable
data class BiliSeasonArc(
    val pic: String = "",
    val duration: Int = 0,
    val stat: BiliStat = BiliStat()
)

@Serializable
data class BiliDurl(
    val url: String = "",
    val size: Long = 0,
    val length: Long = 0,
    @SerialName("backup_url") val backupUrl: List<String> = emptyList()
)

@Serializable
data class BiliPlayData(
    val quality: Int = 0,
    @SerialName("accept_quality") val acceptQuality: List<Int> = emptyList(),
    @SerialName("accept_description") val acceptDescription: List<String> = emptyList(),
    val durl: List<BiliDurl> = emptyList(),
    val dash: BiliDash? = null,
    val timelength: Long = 0
)

/** DASH 取流（fnval=4048）：音视频分开，1080P 以上只在这里有。 */
@Serializable
data class BiliDash(
    val video: List<BiliDashStream> = emptyList(),
    val audio: List<BiliDashStream> = emptyList()
)

/** 同一字段网页接口有时给 snake_case、有时给 camelCase，两种都收。 */
@Serializable
data class BiliDashStream(
    val id: Int = 0,
    @SerialName("base_url") val baseUrlSnake: String = "",
    @SerialName("baseUrl") val baseUrlCamel: String = "",
    @SerialName("backup_url") val backupSnake: List<String> = emptyList(),
    @SerialName("backupUrl") val backupCamel: List<String> = emptyList(),
    val bandwidth: Long = 0,
    val codecid: Int = 0,
    val width: Int = 0,
    val height: Int = 0
) {
    private val urls: List<String>
        get() = steadyFirst(listOf(baseUrlSnake.ifEmpty { baseUrlCamel }) + backupSnake.ifEmpty { backupCamel })
    val url: String get() = urls.firstOrNull().orEmpty()
    val backups: List<String> get() = urls.drop(1)
}

/** 去重、去空。`mcdn` 是别的用户分享带宽的节点，常常连不上，排到最后。 */
internal fun steadyFirst(urls: List<String>): List<String> = urls.filter { it.isNotEmpty() }.distinct()
    .sortedBy { ".mcdn.bilivideo." in it.substringAfter("://").substringBefore('/') }

@Serializable
data class BiliRelatedData(
    val aid: Long = 0,
    val bvid: String = "",
    val title: String = "",
    val pic: String = "",
    val owner: BiliOwner = BiliOwner(),
    val stat: BiliStat = BiliStat(),
    val duration: Int = 0
)

@Serializable
data class BiliPopularData(
    val list: List<BiliRelatedData> = emptyList(),
    @SerialName("no_more") val noMore: Boolean = true
)

@Serializable
data class BiliTrendingKeyword(
    val keyword: String = "",
    @SerialName("show_name") val showName: String = ""
)

@Serializable
data class BiliTrending(val list: List<BiliTrendingKeyword> = emptyList())

@Serializable
data class BiliSquareData(val trending: BiliTrending = BiliTrending())

@Serializable
data class BiliFollowItem(
    val mid: Long = 0,
    val uname: String = "",
    val face: String = ""
)

@Serializable
data class BiliFollowingsData(
    val list: List<BiliFollowItem> = emptyList(),
    val total: Int = 0
)

@Serializable
data class BiliSpaceItem(
    val aid: Long = 0,
    val bvid: String = "",
    val title: String = "",
    val pic: String = "",
    val length: String = "",
    val pubdate: Long = 0,
    val play: Long = 0,
    val video_review: Long = 0
)

@Serializable
data class BiliSpaceVlist(val vlist: List<BiliSpaceItem> = emptyList())

@Serializable
data class BiliSpaceData(val list: BiliSpaceVlist = BiliSpaceVlist())

@Serializable
data class BiliReplyMember(
    val uname: String = "",
    val avatar: String = "",
    @SerialName("level_info") val level: BiliLevelInfo = BiliLevelInfo()
)

@Serializable
data class BiliEmote(val url: String = "", @SerialName("gif_url") val gif: String = "")

@Serializable
data class BiliReplyPicture(
    @SerialName("img_src") val src: String = "",
    @SerialName("img_width") val width: Float = 0f,
    @SerialName("img_height") val height: Float = 0f
)

@Serializable
data class BiliReplyContent(
    val message: String = "",
    val emote: Map<String, BiliEmote> = emptyMap(),
    val pictures: List<BiliReplyPicture> = emptyList()
)

@Serializable
data class BiliUpAction(val like: Boolean = false, val reply: Boolean = false)

@Serializable
data class BiliReplyControl(val location: String = "")

@Serializable
data class BiliReply(
    val rpid: Long = 0,
    val mid: Long = 0,
    val member: BiliReplyMember = BiliReplyMember(),
    val content: BiliReplyContent = BiliReplyContent(),
    val like: Long = 0,
    val ctime: Long = 0,
    /** 1 = 当前账号赞过。 */
    val action: Int = 0,
    val rcount: Int = 0,
    @SerialName("up_action") val upAction: BiliUpAction = BiliUpAction(),
    @SerialName("reply_control") val control: BiliReplyControl = BiliReplyControl(),
    val replies: List<BiliReply> = emptyList()
)

@Serializable
data class BiliCursor(
    @SerialName("all_count") val allCount: Int = 0,
    @SerialName("is_end") val isEnd: Boolean = true,
    val next: Int = 0
)

@Serializable
data class BiliReplyUpper(val mid: Long = 0)

@Serializable
data class BiliReplyData(
    val replies: List<BiliReply> = emptyList(),
    @SerialName("top_replies") val topReplies: List<BiliReply> = emptyList(),
    val upper: BiliReplyUpper = BiliReplyUpper(),
    val cursor: BiliCursor = BiliCursor()
)

@Serializable
data class BiliReplyPageInfo(val num: Int = 1, val size: Int = 20, val count: Int = 0)

@Serializable
data class BiliSubReplyData(
    val replies: List<BiliReply> = emptyList(),
    val upper: BiliReplyUpper = BiliReplyUpper(),
    val page: BiliReplyPageInfo = BiliReplyPageInfo()
)

@Serializable
data class BiliReplyAddData(val reply: BiliReply? = null)

@Serializable
data class BiliQrData(
    val url: String = "",
    @SerialName("qrcode_key") val qrKey: String = ""
)

@Serializable
data class BiliQrPollData(
    val url: String = "",
    @SerialName("refresh_token") val refreshToken: String = "",
    val timestamp: Long = 0,
    val code: Int = 0,
    val message: String = ""
)

// ==================== 领域模型（UI 只认识这些） ====================

data class VideoItem(
    val bvid: String,
    val aid: Long = 0,
    val title: String,
    val cover: String,
    val upName: String = "",
    val upFace: String = "",
    val upMid: Long = 0,
    val durationSec: Int = 0,
    val views: Long = 0,
    val danmakuCount: Long = 0,
    val pubdate: Long = 0,
    val badges: List<String> = emptyList()
)

data class VideoDetail(
    val item: VideoItem,
    val cid: Long,
    val desc: String = "",
    val pages: List<BiliPageInfo> = emptyList(),
    val owner: BiliOwner = BiliOwner(),
    val stat: BiliStat = BiliStat(),
    val tname: String = "",
    val copyright: Int = 1,
    val season: VideoSeason? = null,
    /** 互动视频：播到片尾要选剧情，不显示选集、不连播。 */
    val interactive: Boolean = false
)

/** 视频所属的合集，分组已经按顺序拼成一列。 */
data class VideoSeason(val id: Long, val title: String, val episodes: List<SeasonEpisode>)

data class SeasonEpisode(
    val bvid: String,
    val title: String,
    val cover: String = "",
    val durationSec: Int = 0,
    val views: Long = 0
)

/** UP 主名片（`x/web-interface/card`），只取视频页要显示的两个数。 */
@Serializable
data class BiliCardData(
    val follower: Long = 0,
    @SerialName("archive_count") val archiveCount: Long = 0
)

data class UpCard(val followers: Long, val videos: Long)

/** 当前账号与某个视频的互动状态（`x/web-interface/archive/relation`）。 */
@Serializable
data class BiliRelationData(
    val attention: Boolean = false,
    val favorite: Boolean = false,
    val like: Boolean = false,
    val coin: Int = 0
)

@Serializable
data class BiliFavFolder(
    val id: Long = 0,
    val attr: Int = 0,
    val title: String = "",
    @SerialName("fav_state") val favState: Int = 0
) {
    /** attr 第 1 位为 0 表示「默认收藏夹」。 */
    val isDefault: Boolean get() = (attr shr 1) and 1 == 0
}

@Serializable
data class BiliFavFolderList(val list: List<BiliFavFolder>? = null)

data class VideoRelation(
    val liked: Boolean = false,
    val coins: Int = 0,
    val favorited: Boolean = false
)

/** 一键三连的结果：哪几样成功了，这次投了几个币。 */
data class TripleResult(val liked: Boolean, val coins: Int, val favorited: Boolean)

data class DanmakuItem(
    val id: Long,
    val progressMs: Long,
    val mode: Int,
    val fontSize: Int,
    val color: Int,
    val content: String,
    val weight: Int = 0,
    /** 大会员渐变彩色。 */
    val colorful: Boolean = false
)

data class PlaySource(
    val url: String,
    val quality: Int,
    val qualityLabel: String,
    val backupUrl: String = "",
    val acceptQuality: List<Int> = emptyList(),
    val acceptLabels: List<String> = emptyList(),
    /** DASH 时的独立音轨；为空表示 [url] 本身带声音（MP4 直链）。 */
    val audioUrl: String = "",
    val audioBackupUrl: String = "",
    /** 视频编码：7=AVC，12=HEVC，13=AV1；MP4 直链为 0。 */
    val codecId: Int = 0
)

data class BiliAccount(
    val mid: Long = 0,
    val name: String = "",
    val face: String = "",
    val isLogin: Boolean = false,
    /** 大会员在有效期内。 */
    val vip: Boolean = false
)

data class CommentItem(
    val rpid: Long,
    val uname: String,
    val face: String,
    val content: String,
    val like: Long = 0,
    val ctime: Long = 0,
    val mid: Long = 0,
    val level: Int = 0,
    val liked: Boolean = false,
    /** 是视频作者本人。 */
    val isUp: Boolean = false,
    val pinned: Boolean = false,
    val upLiked: Boolean = false,
    val upReplied: Boolean = false,
    val location: String = "",
    /** `[表情名]` → 图片地址。 */
    val emotes: Map<String, String> = emptyMap(),
    /** 有动图版的表情 → 动图地址。 */
    val animatedEmotes: Map<String, String> = emptyMap(),
    val pictures: List<BiliPicture> = emptyList(),
    val replyCount: Int = 0,
    /** 楼中楼预览，最多几条；完整列表另外取。 */
    val replies: List<CommentItem> = emptyList()
)

data class BiliPicture(val url: String, val width: Float = 0f, val height: Float = 0f)

enum class CommentSort(val mode: Int) { HOT(3), NEW(2) }

data class CommentPage(
    val items: List<CommentItem>,
    val total: Int = 0,
    val next: Int = 0,
    val hasMore: Boolean = false
)

data class BiliSearchPage(
    val items: List<VideoItem>,
    val page: Int,
    val hasMore: Boolean
)

data class QrTicket(
    val key: String,
    val url: String
)

/** 扫码状态机：等待扫码 / 已扫待确认 / 成功 / 失效。 */
sealed interface QrState {
    data object Waiting : QrState
    data object Scanned : QrState
    data class Success(val account: BiliAccount) : QrState
    data class Expired(val message: String) : QrState
}
