package top.nekoh2o.player.data.bilibili

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.put

/** 一条评论最多这么多字，超过的接口会拒绝。 */
const val COMMENT_MAX_LENGTH = 1000

// ==================== 读 JSON 树的小工具 ====================

/** 顺着键往下取，中间缺一层就是 null；B 站很多字段会在对象、数组和 null 之间变。 */
internal fun JsonElement?.at(vararg path: String): JsonElement? =
    path.fold(this) { node, key -> (node as? JsonObject)?.get(key) }

internal fun JsonElement?.text(vararg path: String): String =
    (at(*path) as? JsonPrimitive)?.contentOrNull.orEmpty()

internal fun JsonElement?.long(vararg path: String): Long = text(*path).let { it.toLongOrNull() ?: it.toDoubleOrNull()?.toLong() ?: 0L }

internal fun JsonElement?.int(vararg path: String): Int = long(*path).toInt()

internal fun JsonElement?.flag(vararg path: String): Boolean = text(*path).let { it == "true" || it == "1" }

internal fun JsonElement?.list(vararg path: String): List<JsonElement> =
    (at(*path) as? JsonArray).orEmpty()

/** 取 `data`；`code` 不为 0 时抛出接口给的原因。被风控时 `code` 也可能是 0，`data` 里只剩一张凭证。 */
internal suspend fun BiliClient.data(url: String): JsonElement? {
    val root = json.parseToJsonElement(getJson(url))
    val code = root.int("code")
    if (code != 0) throw BiliHttpException(code, root.text("message"))
    val data = root.at("data")
    if (data is JsonObject && data.size == 1 && data.text("v_voucher").isNotEmpty()) throw BiliHttpException(-352, "v_voucher")
    return data
}

// ==================== 评论 ====================

private const val REPLY_TYPE_VIDEO = "1"

private fun BiliReply.toItem(upMid: Long, pinned: Boolean = false): CommentItem = CommentItem(
    rpid = rpid,
    uname = member.uname,
    face = BiliClient.normalizeUrl(member.avatar),
    content = content.message,
    like = like,
    ctime = ctime,
    mid = mid,
    level = member.level.current,
    liked = action == 1,
    isUp = upMid != 0L && mid == upMid,
    pinned = pinned,
    upLiked = upAction.like,
    upReplied = upAction.reply,
    location = control.location,
    emotes = content.emote.mapValues { BiliClient.normalizeUrl(it.value.url) }.filterValues { it.isNotEmpty() },
    animatedEmotes = content.emote.mapValues { BiliClient.normalizeUrl(it.value.gif) }.filterValues { it.isNotEmpty() },
    pictures = content.pictures.filter { it.src.isNotEmpty() }
        .map { BiliPicture(BiliClient.normalizeUrl(it.src), it.width, it.height) },
    replyCount = rcount,
    replies = replies.map { it.toItem(upMid) }
)

/** 主评论一页。[next] 用上一页返回的 [CommentPage.next]；未登录时服务端只给第一页。 */
suspend fun BiliClient.comments(aid: Long, sort: CommentSort = CommentSort.HOT, next: Int = 0): CommentPage {
    val text = getJson(
        "https://api.bilibili.com/x/v2/reply/main?oid=$aid&type=1&mode=${sort.mode}&next=$next&ps=20"
    )
    val resp = json.decodeFromString<BiliResp<BiliReplyData>>(text)
    if (resp.code != 0) throw BiliHttpException(resp.code, resp.message)
    val data = resp.data ?: return CommentPage(emptyList())
    val top = if (next == 0) data.topReplies.map { it.toItem(data.upper.mid, pinned = true) } else emptyList()
    val pinned = data.topReplies.map { it.rpid }.toSet()
    val rest = data.replies.filter { it.rpid !in pinned }.map { it.toItem(data.upper.mid) }
    return CommentPage(
        items = (top + rest).distinctBy { it.rpid },
        total = data.cursor.allCount,
        next = data.cursor.next,
        hasMore = !data.cursor.isEnd && rest.isNotEmpty()
    )
}

/** 某条评论下的全部回复，按页取，[page] 从 1 开始。 */
suspend fun BiliClient.commentReplies(aid: Long, root: Long, page: Int): CommentPage {
    val text = getJson("https://api.bilibili.com/x/v2/reply/reply?oid=$aid&type=1&root=$root&pn=$page&ps=20")
    val resp = json.decodeFromString<BiliResp<BiliSubReplyData>>(text)
    if (resp.code != 0) throw BiliHttpException(resp.code, resp.message)
    val data = resp.data ?: return CommentPage(emptyList())
    return CommentPage(
        items = data.replies.map { it.toItem(data.upper.mid) }.distinctBy { it.rpid },
        total = data.page.count,
        next = page + 1,
        hasMore = data.replies.isNotEmpty() && page * data.page.size < data.page.count
    )
}

suspend fun BiliClient.likeComment(aid: Long, rpid: Long, liked: Boolean): Boolean =
    action(
        "https://api.bilibili.com/x/v2/reply/action",
        mapOf(
            "type" to REPLY_TYPE_VIDEO, "oid" to aid.toString(), "rpid" to rpid.toString(),
            "action" to if (liked) "1" else "0"
        )
    )

/** 发评论；[root]、[parent] 不为 0 时是回复（root = 最上层那条，parent = 直接回复的那条）。 */
suspend fun BiliClient.postComment(
    aid: Long, message: String, root: Long = 0, parent: Long = 0, pictures: List<UploadedPicture> = emptyList()
): CommentItem? {
    val fields = buildMap {
        put("type", REPLY_TYPE_VIDEO)
        put("oid", aid.toString())
        put("message", message)
        put("plat", "1")
        if (root != 0L) {
            put("root", root.toString())
            put("parent", (if (parent != 0L) parent else root).toString())
        }
        if (pictures.isNotEmpty()) put("pictures", buildJsonArray {
            for (picture in pictures) addJsonObject {
                put("img_src", picture.url)
                put("img_width", picture.width)
                put("img_height", picture.height)
                put("img_size", picture.sizeKb)
            }
        }.toString())
    }
    val text = submit("https://api.bilibili.com/x/v2/reply/add", fields)
    return json.decodeFromString<BiliResp<BiliReplyAddData>>(text).data?.reply?.toItem(upMid = 0)
}

// ==================== 搜索推荐 ====================

/** 输入时的搜索推荐；[parts] 里 true 的片段是命中输入的部分。 */
data class SearchSuggestion(val value: String, val parts: List<Pair<String, Boolean>>)

suspend fun BiliClient.suggest(term: String): List<SearchSuggestion> {
    val query = java.net.URLEncoder.encode(term, "UTF-8")
    val root = json.parseToJsonElement(getJson("https://s.search.bilibili.com/main/suggest?term=$query&main_ver=v1"))
    // 没有结果时 result 是空数组，或者干脆没有
    return root.list("result", "tag").mapNotNull { tag ->
        val value = tag.text("value").ifBlank { return@mapNotNull null }
        SearchSuggestion(value, highlightParts(tag.text("name").ifBlank { value }))
    }.distinctBy { it.value }
}

/** 把 `<em class="suggest_high_light">词</em>其余` 拆成片段。 */
internal fun highlightParts(html: String): List<Pair<String, Boolean>> {
    val parts = mutableListOf<Pair<String, Boolean>>()
    var last = 0
    for (match in Regex("<em[^>]*>(.*?)</em>").findAll(html)) {
        if (match.range.first > last) parts += plainText(html.substring(last, match.range.first)) to false
        parts += plainText(match.groupValues[1]) to true
        last = match.range.last + 1
    }
    if (last < html.length) parts += plainText(html.substring(last)) to false
    return parts.filter { it.first.isNotEmpty() }
}

/** 去掉标签并还原常见转义。 */
internal fun plainText(html: String): String = html.replace(Regex("<[^>]+>"), "")
    .replace("&quot;", "\"").replace("&#39;", "'").replace("&apos;", "'")
    .replace("&lt;", "<").replace("&gt;", ">").replace("&amp;", "&")
