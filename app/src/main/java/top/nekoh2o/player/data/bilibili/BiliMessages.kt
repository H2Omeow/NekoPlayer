package top.nekoh2o.player.data.bilibili

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.i18n.NekoI18n.tr
import java.util.UUID

/*
 * B 站私信。内容只留在内存里：不写日志，不存到本机。
 * 桌面端 `lib/video/bili_messages.dart` 是同一套解析，改一边要一起改。
 */

private const val HOST = "https://api.vc.bilibili.com"

/** 文字私信的长度上限，按 UTF-8 字节算。 */
const val MESSAGE_MAX_BYTES = 2000

/** 发出去多久以内可以撤回。 */
const val MESSAGE_RECALL_SECONDS = 120

/** 一个会话。 */
data class MessageSession(
    val peer: Long,
    /** 1 是用户，2 是粉丝团。 */
    val type: Int = 1,
    val name: String = "",
    val face: String = "",
    val unread: Int = 0,
    val pinned: Boolean = false,
    val muted: Boolean = false,
    /** 微秒，翻页也用它。 */
    val time: Long = 0,
    val last: ChatMessage? = null,
    val maxSeq: Long = 0
) {
    val group: Boolean get() = type == 2
}

data class MessageSessionPage(val items: List<MessageSession>, val hasMore: Boolean)

data class ChatMessage(
    val seq: Long,
    /** 撤回时要用的编号，很长，按文字存。 */
    val key: String,
    val sender: Long,
    /** 秒。 */
    val time: Long,
    val content: ChatContent,
    val recalled: Boolean = false,
    val auto: Boolean = false
)

sealed interface ChatContent {
    data class Text(val text: String) : ChatContent
    data class Picture(val picture: BiliPicture) : ChatContent
    /** 视频、专栏、通知这类卡片；[bvid] 不为空时在软件里打开。 */
    data class Card(
        val title: String, val text: String = "", val cover: String = "", val url: String = "", val bvid: String = "",
        val action: String = ""
    ) : ChatContent
    /** 居中显示的一行小字。 */
    data class Tip(val text: String) : ChatContent
    /** 撤回了哪一条，不单独显示。 */
    data class Recall(val key: String) : ChatContent
    data object Unknown : ChatContent
}

/** 会话列表里的一句话摘要。 */
fun ChatMessage.summary(): String = when {
    recalled -> tr("撤回了一条消息")
    else -> when (content) {
        is ChatContent.Text -> content.text
        is ChatContent.Picture -> tr("[图片]")
        is ChatContent.Card -> content.title.ifBlank { content.text }
        is ChatContent.Tip -> content.text
        is ChatContent.Recall -> tr("撤回了一条消息")
        ChatContent.Unknown -> tr("暂不支持的消息")
    }
}

/** 一页消息，按时间从早到晚。[emotes] 是表情名到图片。 */
data class MessagePage(
    val items: List<ChatMessage>, val hasMore: Boolean, val emotes: Map<String, String>,
    /** 这一页里最早的序号，往上翻时用；撤回提示这类不显示的也算在内。 */
    val minSeq: Long
)

data class SentMessage(val key: String, val emotes: Map<String, String>)

sealed interface OutgoingMessage {
    data class Text(val text: String) : OutgoingMessage
    data class Picture(val picture: UploadedPicture, val format: String) : OutgoingMessage
    data class Recall(val key: String) : OutgoingMessage
}

// ==================== 解析 ====================

private val contentJson = Json { ignoreUnknownKeys = true; isLenient = true }

internal fun parseChatContent(type: Int, raw: String): ChatContent {
    val node = runCatching { contentJson.parseToJsonElement(raw) }.getOrNull()
    fun link(value: String) = BiliClient.normalizeUrl(value).takeIf { it.startsWith("https://") || it.startsWith("http://") }.orEmpty()
    fun lines(vararg parts: String) = parts.filter { it.isNotBlank() }.joinToString("\n")
    fun card(title: String, text: String = "", cover: String = "", url: String = "", bvid: String = "", action: String = "") =
        if (title.isBlank() && text.isBlank()) ChatContent.Unknown
        else ChatContent.Card(title, text, link(cover), link(url), bvid.ifBlank { bvidOf(url) }, action)
    return when (type) {
        1 -> node.text("content").let { if (it.isEmpty()) ChatContent.Unknown else ChatContent.Text(it) }
        2, 6 -> link(node.text("url")).let {
            if (it.isEmpty()) ChatContent.Unknown
            else ChatContent.Picture(BiliPicture(it, node.long("width").toFloat(), node.long("height").toFloat()))
        }
        5 -> ChatContent.Recall(raw.trim().trim('"'))
        7 -> card(node.text("title"), node.text("headline").ifBlank { node.text("author") }, node.text("thumb"), node.text("url"), node.text("bvid"))
        10 -> card(
            node.text("title"),
            lines(node.text("text"), *node.list("modules").map { "${it.text("title")}：${it.text("detail")}" }.toTypedArray()),
            url = node.text("jump_uri"), action = node.text("jump_text")
        )
        11 -> card(node.text("title"), node.text("attach_msg", "content").ifBlank { node.text("desc") }, node.text("cover"), bvid = node.text("bvid"))
        12 -> card(
            node.text("title"), node.text("summary"), node.list("image_urls").firstOrNull().text(),
            node.text("rid").takeIf { it.isNotEmpty() }?.let { "https://www.bilibili.com/read/cv$it" }.orEmpty()
        )
        13 -> card(node.text("title").ifBlank { tr("[图片]") }, cover = node.text("pic_url"), url = node.text("jump_url"))
        14 -> card(node.text("title"), node.text("desc").ifBlank { node.text("author") }, node.text("cover"), node.text("url"))
        16 -> {
            val first = node.list("sub_cards").firstOrNull()
            card(
                node.text("main_title").ifBlank { first.text("field1") },
                lines(*listOf("field1", "field2", "field3", "field4").map { first.text(it) }.toTypedArray()),
                first.text("cover_url"), first.text("jump_url")
            )
        }
        18 -> {
            // 正文是「写着 JSON 数组的字符串」
            val inner = node.text("content").let { text -> runCatching { contentJson.parseToJsonElement(text) as? JsonArray }.getOrNull() }
            val text = inner?.joinToString("") { it.text("text") } ?: node.text("content")
            if (text.isBlank()) ChatContent.Unknown else ChatContent.Tip(text)
        }
        in 301..306 -> node.text("content").let { if (it.isBlank()) ChatContent.Unknown else ChatContent.Tip(it) }
        else -> ChatContent.Unknown
    }
}

private fun bvidOf(url: String): String =
    Regex("""bilibili\.com/video/(BV[0-9A-Za-z]{10})""").find(url)?.groupValues?.get(1).orEmpty()

private fun parseMessage(node: JsonElement?): ChatMessage? {
    if (node !is JsonObject || node.long("msg_seqno") == 0L && node.long("timestamp") == 0L) return null
    val status = node.int("msg_status")
    // 2 是系统撤回，不该让人看见
    if (status == 2) return null
    return ChatMessage(
        seq = node.long("msg_seqno"),
        key = node.text("msg_key"),
        sender = node.long("sender_uid"),
        time = node.long("timestamp"),
        content = parseChatContent(node.int("msg_type"), node.text("content")),
        recalled = status == 1,
        auto = node.int("msg_source") in 8..11
    )
}

private fun parseEmotes(node: JsonElement?): Map<String, String> =
    node.list("e_infos").associate { it.text("text") to BiliClient.normalizeUrl(it.text("url")) }.filter { it.key.isNotEmpty() && it.value.isNotEmpty() }

private fun parseSession(node: JsonElement): MessageSession? {
    val peer = node.long("talker_id")
    if (peer == 0L) return null
    val group = node.int("session_type") == 2
    return MessageSession(
        peer = peer,
        type = node.int("session_type").coerceAtLeast(1),
        name = if (group) node.text("group_name") else node.text("account_info", "name"),
        face = BiliClient.normalizeUrl(if (group) node.text("group_cover") else node.text("account_info", "pic_url")),
        unread = maxOf(node.int("unread_count"), node.int("biz_msg_unread_count")),
        pinned = node.long("top_ts") > 0,
        muted = node.flag("is_dnd"),
        time = node.long("session_ts"),
        last = parseMessage(node.at("last_msg")),
        maxSeq = node.long("max_seqno")
    )
}

/** 把新消息并进来：去重、排好序，「撤回」这种消息收起来，改成被撤回那条的状态。 */
fun mergeMessages(old: List<ChatMessage>, fresh: List<ChatMessage>): List<ChatMessage> {
    val all = LinkedHashMap<String, ChatMessage>()
    for (message in old + fresh) all[message.key.ifEmpty { "s${message.seq}" }] = message
    val recalled = all.values.mapNotNull { (it.content as? ChatContent.Recall)?.key }.toSet()
    return all.values.filter { it.content !is ChatContent.Recall }
        .map { if (it.key in recalled && !it.recalled) it.copy(recalled = true) else it }
        .sortedWith(compareBy({ it.time }, { it.seq }))
}

// ==================== 接口 ====================

/** 会话列表；[before] 用上一页最后一个会话的时间。 */
suspend fun BiliClient.messageSessions(before: Long = 0): MessageSessionPage {
    val end = if (before > 0) "&end_ts=$before" else ""
    val data = data("$HOST/session_svr/v1/session_svr/get_sessions?session_type=4&group_fold=1&unfollow_fold=0&sort_rule=2&size=20&build=0&mobi_app=web$end")
    val sessions = data.list("session_list").mapNotNull(::parseSession)
    // 普通用户的名字和头像不在列表里，要另外问
    val people = attempt { userCards(sessions.filter { !it.group && it.name.isEmpty() }.map { it.peer }) }.getOrDefault(emptyMap())
    return MessageSessionPage(
        sessions.map { session -> people[session.peer]?.let { session.copy(name = it.first, face = it.second) } ?: session },
        hasMore = data.flag("has_more") && sessions.isNotEmpty()
    )
}

private suspend fun BiliClient.userCards(mids: List<Long>): Map<Long, Pair<String, String>> {
    if (mids.isEmpty()) return emptyMap()
    return data("$HOST/account/v1/user/cards?uids=${mids.distinct().take(50).joinToString(",")}").list()
        .associate { it.long("mid") to (it.text("name") to BiliClient.normalizeUrl(it.text("face"))) }
}

/** 从 UP 主页进来时还没有会话：没聊过也能打开。 */
suspend fun BiliClient.messageSession(peer: Long): MessageSession {
    val detail = try {
        data("$HOST/session_svr/v1/session_svr/session_detail?talker_id=$peer&session_type=1&build=0&mobi_app=web")
    } catch (e: BiliHttpException) {
        // 1000004 是从来没聊过
        if (e.code == 1000004) null else throw e
    }
    val session = detail?.let(::parseSession) ?: MessageSession(peer)
    if (session.name.isNotEmpty()) return session
    val card = attempt { userCards(listOf(peer)) }.getOrNull()?.get(peer) ?: return session
    return session.copy(name = card.first, face = card.second)
}

/** 未读私信有几条（不算免打扰）。 */
suspend fun BiliClient.messageUnread(): Int {
    val data = data("$HOST/session_svr/v1/session_svr/single_unread?unread_type=0&show_unfollow_list=1&show_dustbin=0&build=0&mobi_app=web")
    return data.int("unfollow_unread") + data.int("follow_unread")
}

/** 一页消息：[before] 往上翻，[after] 只要更新的，都不给就是最新一页。 */
suspend fun BiliClient.messages(session: MessageSession, before: Long = 0, after: Long = 0): MessagePage {
    val range = when {
        before > 0 -> "&end_seqno=$before"
        after > 0 -> "&begin_seqno=$after"
        else -> ""
    }
    val data = data("$HOST/svr_sync/v1/svr_sync/fetch_session_msgs?talker_id=${session.peer}&session_type=${session.type}&size=20&sender_device_id=1&build=0&mobi_app=web$range")
    val nodes = data.list("messages")
    return MessagePage(
        items = nodes.mapNotNull(::parseMessage).reversed(),
        hasMore = data.flag("has_more") && nodes.isNotEmpty(),
        emotes = parseEmotes(data),
        minSeq = data.long("min_seqno").takeIf { it > 0 } ?: nodes.map { it.long("msg_seqno") }.minOrNull() ?: 0
    )
}

/** 网页端每次打开页面也是随机一个，只用来区分同一个人的几个窗口。 */
private val deviceId: String by lazy { UUID.randomUUID().toString().uppercase(java.util.Locale.ROOT) }

/** 发文字、图片，或者撤回。只发给用户，不发到粉丝团。 */
suspend fun BiliClient.sendMessage(peer: Long, message: OutgoingMessage): SentMessage {
    val me = BiliSession.account.value.mid
    val (type, content) = when (message) {
        is OutgoingMessage.Text -> 1 to buildJsonObject { put("content", message.text) }.toString()
        is OutgoingMessage.Picture -> 2 to buildJsonObject {
            put("url", message.picture.url)
            put("height", message.picture.height)
            put("width", message.picture.width)
            put("imageType", message.format)
            put("original", 1)
            put("size", message.picture.sizeKb)
        }.toString()
        is OutgoingMessage.Recall -> 5 to message.key
    }
    val query = signed(mapOf("w_sender_uid" to me.toString(), "w_receiver_id" to peer.toString(), "w_dev_id" to deviceId))
    val text = try {
        submit("$HOST/web_im/v1/web_im/send_msg?$query", mapOf(
            "msg[sender_uid]" to me.toString(),
            "msg[receiver_id]" to peer.toString(),
            "msg[receiver_type]" to "1",
            "msg[msg_type]" to type.toString(),
            "msg[msg_status]" to "0",
            "msg[dev_id]" to deviceId,
            "msg[timestamp]" to (System.currentTimeMillis() / 1000).toString(),
            "msg[new_face_version]" to "1",
            "msg[content]" to content,
            "from_firework" to "0",
            "build" to "0",
            "mobi_app" to "web",
            "csrf_token" to BiliSession.csrf()
        ))
    } catch (e: BiliHttpException) {
        throw BiliHttpException(e.code, messageError(e.code) ?: e.message)
    }
    val data = json.parseToJsonElement(text).at("data")
    return SentMessage(data.text("msg_key"), parseEmotes(data))
}

internal fun messageError(code: Int): String? = when (code) {
    21007 -> tr("消息太长了，删掉一些再发")
    21015 -> tr("B 站账号要先绑定手机号才能发私信")
    21020 -> tr("发得太快了，歇几秒再发")
    21026 -> tr("不能给自己发私信")
    21035 -> tr("这种消息暂时发不了")
    21037 -> tr("只能发 JPG、PNG、GIF 图片")
    21041 -> tr("发出去超过 2 分钟，不能撤回了")
    21042 -> tr("这条消息已经撤回了")
    21046 -> tr("发得太多了，24 小时后再发")
    21047 -> tr("对方回复或关注你之前，只能发 1 条消息")
    25003 -> tr("对方的隐私设置不允许发私信")
    25005 -> tr("你已经拉黑了对方，先解除再发")
    else -> null
}

private suspend fun BiliClient.messageAction(path: String, fields: Map<String, String>): Boolean =
    action("$HOST/$path", fields + mapOf("build" to "0", "mobi_app" to "web", "csrf_token" to BiliSession.csrf()))

suspend fun BiliClient.markMessagesRead(session: MessageSession, seq: Long): Boolean = messageAction(
    "session_svr/v1/session_svr/update_ack",
    mapOf("talker_id" to session.peer.toString(), "session_type" to session.type.toString(), "ack_seqno" to seq.toString())
)

suspend fun BiliClient.pinMessageSession(session: MessageSession, pinned: Boolean): Boolean = messageAction(
    "session_svr/v1/session_svr/set_top",
    // 0 是置顶，1 是取消
    mapOf("talker_id" to session.peer.toString(), "session_type" to session.type.toString(), "op_type" to if (pinned) "0" else "1")
)

suspend fun BiliClient.muteMessageSession(session: MessageSession, muted: Boolean): Boolean = messageAction(
    "link_setting/v1/link_setting/set_msg_dnd",
    mapOf("uid" to BiliSession.account.value.mid.toString(), "setting" to if (muted) "1" else "0", "dnd_uid" to session.peer.toString())
)

/** 网页版的聊天页。 */
fun messageWebPage(session: MessageSession): String =
    if (session.group) "https://message.bilibili.com/#/whisper" else "https://message.bilibili.com/#/whisper/mid${session.peer}"
