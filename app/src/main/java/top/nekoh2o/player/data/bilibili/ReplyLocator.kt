package top.nekoh2o.player.data.bilibili

/** 找到的那一页，和目标在这一页的第几个。 */
class LocatedReply(val page: Int, val index: Int, val content: CommentPage)

/** 一楼回复每页几条，和 [commentReplies] 用的一样。 */
private const val REPLY_PAGE_SIZE = 20

/** 最多翻这么多页，够在一百多万条里找到。 */
private const val MAX_LOOKUPS = 16

/**
 * 回复按发布时间从早到晚分页，所以不用一页页翻：按时间二分找到 [target] 在哪一页。
 * [count] 是大概有多少条。被删了或者顺序不对时返回 null。
 */
suspend fun locateReply(target: CommentItem, count: Int, fetch: suspend (page: Int) -> CommentPage): LocatedReply? {
    var low = 1
    var high = ((count + REPLY_PAGE_SIZE - 1) / REPLY_PAGE_SIZE).coerceAtLeast(1)
    repeat(MAX_LOOKUPS) {
        if (low > high) return null
        val page = (low + high) / 2
        val content = fetch(page)
        val index = content.items.indexOfFirst { it.rpid == target.rpid }
        if (index >= 0) return LocatedReply(page, index, content)
        val first = content.items.firstOrNull()
        val last = content.items.lastOrNull()
        when {
            // 删掉的也算在总数里，后面几页可能是空的
            first == null || last == null -> high = page - 1
            target.ctime <= first.ctime -> high = page - 1
            target.ctime >= last.ctime -> {
                low = page + 1
                // 总数是刚打开评论区时的，后来又有人回复就不够了
                if (low > high && content.hasMore) high = low
            }
            // 时间落在这一页里却没有它：已经被删了
            else -> return null
        }
    }
    return null
}
