package top.nekoh2o.player.data.bilibili

import kotlinx.coroutines.delay
import kotlinx.serialization.json.JsonElement
import top.nekoh2o.player.i18n.NekoI18n.tr

/** 正文里的一小段字；[link] 不为空时能点。 */
data class ArticleSpan(val text: String, val bold: Boolean = false, val italic: Boolean = false, val strike: Boolean = false, val link: String = "")

sealed interface ArticleBlock {
    data class Paragraph(val spans: List<ArticleSpan>) : ArticleBlock
    data class Heading(val spans: List<ArticleSpan>) : ArticleBlock
    data class Quote(val spans: List<ArticleSpan>) : ArticleBlock
    /** [order] 是 0 时画圆点。 */
    data class ListItem(val spans: List<ArticleSpan>, val order: Int, val level: Int) : ArticleBlock
    data class Picture(val picture: BiliPicture, val caption: String = "") : ArticleBlock
    data class Code(val text: String) : ArticleBlock
    data class Card(val title: String, val link: String) : ArticleBlock
    data object Line : ArticleBlock
}

data class Article(
    val id: Long,
    val title: String,
    val mid: Long,
    val author: String,
    val face: String,
    val publishedAt: Long,
    val views: Long,
    val likes: Long,
    val replies: Long,
    val banner: String,
    val blocks: List<ArticleBlock>
) {
    val link: String get() = articleLink(id)
}

fun articleLink(id: Long) = "https://www.bilibili.com/read/cv$id"

suspend fun BiliClient.article(id: Long): Article {
    val url = "https://api.bilibili.com/x/article/view?id=$id"
    val data = try {
        data(url)
    } catch (e: BiliHttpException) {
        // 这个接口隔三差五就说太频繁，等一下通常就好了
        if (e.code != -509) throw e
        delay(1500)
        data(url)
    } ?: throw BiliHttpException(-404, tr("没有这篇专栏"))
    return parseArticle(id, data)
}

internal fun parseArticle(id: Long, data: JsonElement?): Article {
    val modern = data.list("opus", "content", "paragraphs").flatMap(::opusBlocks)
    return Article(
        id = id,
        title = plainText(data.text("title")),
        mid = data.long("author", "mid"),
        author = data.text("author", "name"),
        face = BiliClient.normalizeUrl(data.text("author", "face")),
        publishedAt = data.long("publish_time"),
        views = data.long("stats", "view"),
        likes = data.long("stats", "like"),
        replies = data.long("stats", "reply"),
        banner = BiliClient.normalizeUrl(data.text("banner_url")),
        blocks = modern.ifEmpty { htmlBlocks(data.text("content")) }
    )
}

// ==================== 新格式：一段一段给好的 ====================

private fun opusBlocks(paragraph: JsonElement): List<ArticleBlock> {
    val spans = paragraph.list("text", "nodes").mapNotNull { node ->
        val word = node.at("word")
        val card = node.at("link") ?: node.at("rich")
        when {
            word != null -> ArticleSpan(
                word.text("words"), word.flag("style", "bold"), word.flag("style", "italic"), word.flag("style", "strikethrough")
            )
            card != null -> ArticleSpan(
                card.text("show_text").ifEmpty { card.text("text") }.ifEmpty { card.text("orig_text") },
                link = webLink(card.text("link").ifEmpty { card.text("jump_url") })
            )
            else -> ArticleSpan(node.text("formula", "latex_content"))
        }.takeIf { it.text.isNotEmpty() }
    }
    val pictures = paragraph.list("pic", "pics").mapNotNull { picture(it.text("url"), it.long("width"), it.long("height")) }
    val code = paragraph.text("code", "content")
    val card = paragraph.at("link_card", "card")
    return when {
        pictures.isNotEmpty() -> pictures.map { ArticleBlock.Picture(it) }
        code.isNotEmpty() -> listOf(ArticleBlock.Code(plainText(code).trimEnd()))
        card != null -> card.text("show_text").ifEmpty { paragraph.text("link_card", "default_text") }.takeIf { it.isNotEmpty() }
            ?.let { listOf(ArticleBlock.Card(it, webLink(card.text("link")))) }.orEmpty()
        paragraph.int("para_type") == 3 -> listOf(ArticleBlock.Line)
        spans.all { it.text.isBlank() } -> emptyList()
        paragraph.at("format", "heading_type") != null || paragraph.int("para_type") == 9 -> listOf(ArticleBlock.Heading(spans))
        paragraph.at("format", "list_format") != null -> listOf(
            ArticleBlock.ListItem(
                spans, if (paragraph.int("para_type") == 5) paragraph.int("format", "list_format", "order") else 0,
                paragraph.int("format", "list_format", "level").coerceIn(1, 5)
            )
        )
        paragraph.int("para_type") == 4 -> listOf(ArticleBlock.Quote(spans))
        else -> listOf(ArticleBlock.Paragraph(spans))
    }
}

private fun picture(url: String, width: Long, height: Long): BiliPicture? =
    BiliClient.normalizeUrl(url).takeIf { it.startsWith("https://") }?.let { BiliPicture(it, width.toFloat(), height.toFloat()) }

/** 只留网页地址，别的协议不让点。 */
private fun webLink(raw: String): String = BiliClient.normalizeUrl(raw).takeIf { it.startsWith("https://") || it.startsWith("http://") }.orEmpty()

// ==================== 老格式：一段网页 ====================

private val HtmlToken = Regex("<(/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*)>|([^<]+)|<")
private val HtmlBreaks = setOf("p", "div", "br", "figure", "figcaption", "ul", "ol", "li", "blockquote", "pre", "h1", "h2", "h3", "h4", "h5", "h6", "hr")

private fun attribute(tag: String, name: String): String =
    Regex("(?:^|\\s)$name\\s*=\\s*\"([^\"]*)\"").find(tag)?.groupValues?.get(1)?.replace("&amp;", "&").orEmpty()

internal fun htmlBlocks(html: String): List<ArticleBlock> {
    val out = ArrayList<ArticleBlock>()
    val spans = ArrayList<ArticleSpan>()
    val open = ArrayList<String>()
    val orders = ArrayList<Int>()
    var link = ""

    fun flush() {
        val line = spans.toList()
        spans.clear()
        if (line.all { it.text.isBlank() }) return
        out += when {
            "figcaption" in open -> {
                val last = out.lastOrNull() as? ArticleBlock.Picture
                if (last != null) {
                    out.removeAt(out.lastIndex)
                    last.copy(caption = line.joinToString("") { it.text }.trim())
                } else ArticleBlock.Paragraph(line)
            }
            "pre" in open -> ArticleBlock.Code(line.joinToString("") { it.text }.trimEnd())
            open.any { it.length == 2 && it[0] == 'h' && it != "hr" } -> ArticleBlock.Heading(line)
            "li" in open -> ArticleBlock.ListItem(line, orders.lastOrNull() ?: 0, orders.size.coerceIn(1, 5))
            "blockquote" in open -> ArticleBlock.Quote(line)
            else -> ArticleBlock.Paragraph(line)
        }
    }

    for (token in HtmlToken.findAll(html)) {
        val (close, rawName, attributes, text) = token.destructured
        val name = rawName.lowercase(java.util.Locale.ROOT)
        when {
            text.isNotEmpty() -> {
                val plain = plainText(text).replace("&nbsp;", " ").let { if ("pre" in open) it else it.replace('\n', ' ') }
                if (plain.isNotEmpty()) spans += ArticleSpan(
                    plain, open.any { it == "strong" || it == "b" }, open.any { it == "em" || it == "i" },
                    open.any { it == "s" || it == "del" }, link
                )
            }
            name == "img" -> {
                flush()
                val source = attribute(attributes, "data-src").ifEmpty { attribute(attributes, "src") }
                val image = picture(source, attribute(attributes, "width").toLongOrNull() ?: 0, attribute(attributes, "height").toLongOrNull() ?: 0)
                // 分割线也是一张图
                if ("cut-off" in attributes) out += ArticleBlock.Line else if (image != null) out += ArticleBlock.Picture(image)
            }
            name.isEmpty() -> Unit
            close.isEmpty() -> {
                if (name in HtmlBreaks) flush()
                when (name) {
                    "br" -> Unit
                    "hr" -> out += ArticleBlock.Line
                    else -> {
                        if (!attributes.endsWith("/")) open += name
                        if (name == "ol") orders += 0
                        if (name == "ul") orders += -1
                        if (name == "li" && orders.isNotEmpty() && orders.last() >= 0) orders[orders.lastIndex] = orders.last() + 1
                        if (name == "a") link = webLink(attribute(attributes, "href"))
                    }
                }
            }
            else -> {
                if (name in HtmlBreaks) flush()
                val at = open.lastIndexOf(name)
                if (at >= 0) open.subList(at, open.size).clear()
                if ((name == "ol" || name == "ul") && orders.isNotEmpty()) orders.removeAt(orders.lastIndex)
                if (name == "a") link = ""
            }
        }
    }
    flush()
    return out.map { if (it is ArticleBlock.ListItem && it.order < 0) it.copy(order = 0) else it }
}
