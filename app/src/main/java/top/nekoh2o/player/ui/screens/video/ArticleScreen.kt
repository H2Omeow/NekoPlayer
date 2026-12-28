package top.nekoh2o.player.ui.screens.video

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Link
import androidx.compose.material.icons.outlined.OpenInBrowser
import androidx.compose.material.icons.outlined.Share
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.LinkAnnotation
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.TextLinkStyles
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.withLink
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch
import top.nekoh2o.player.data.attempt
import top.nekoh2o.player.data.bilibili.Article
import top.nekoh2o.player.data.bilibili.ArticleBlock
import top.nekoh2o.player.data.bilibili.ArticleSpan
import top.nekoh2o.player.data.bilibili.article
import top.nekoh2o.player.data.bilibili.articleLink
import top.nekoh2o.player.data.repo.VideoRepository
import top.nekoh2o.player.i18n.NekoI18n.tr
import top.nekoh2o.player.ui.components.DetailTopBar
import top.nekoh2o.player.ui.components.ReadableContentWidth
import top.nekoh2o.player.ui.screens.video.live.openInBrowser
import top.nekoh2o.player.ui.screens.video.live.shareLink
import top.nekoh2o.player.ui.theme.NekoRadius
import top.nekoh2o.player.ui.theme.NekoSpace

/** 专栏页的内容；由 VideoScreen 保管，看完正文里的视频回来还在原处。 */
@Stable
class ArticlePageState(val id: Long, private val repo: VideoRepository, private val scope: CoroutineScope) {
    var article by mutableStateOf<Article?>(null)
        private set
    var error by mutableStateOf<String?>(null)
        private set
    val scroll = LazyListState()

    init { load() }

    fun load() {
        error = null
        scope.launch { attempt { repo.api.article(id) }.onSuccess { article = it }.onFailure { error = biliError(it) } }
    }
}

/** 正文里的链接指向哪里：视频和专栏留在应用里看，其余交给浏览器。 */
internal sealed interface BiliTarget {
    data class Video(val bvid: String) : BiliTarget
    data class Read(val id: Long) : BiliTarget
    data class Room(val id: Long) : BiliTarget
    data class Web(val link: String) : BiliTarget
}

internal fun biliTarget(link: String): BiliTarget {
    val path = Regex("^https?://(?:www\\.|m\\.)?bilibili\\.com/(.*)$").find(link)?.groupValues?.get(1).orEmpty()
    Regex("^video/(BV[0-9A-Za-z]{10})").find(path)?.let { return BiliTarget.Video(it.groupValues[1]) }
    Regex("^read/(?:mobile/|cv)(\\d{1,18})").find(path)?.let { return BiliTarget.Read(it.groupValues[1].toLong()) }
    Regex("^https?://live\\.bilibili\\.com/(\\d{1,18})(?:[/?#].*)?$").find(link)?.let { return BiliTarget.Room(it.groupValues[1].toLong()) }
    return BiliTarget.Web(link)
}

@Composable
fun ArticleScreen(
    state: ArticlePageState,
    onBack: () -> Unit,
    onOpenVideo: (String) -> Unit,
    onOpenUp: (Long) -> Unit,
    onOpenArticle: (Long) -> Unit,
    onOpenRoom: (Long) -> Unit
) {
    val context = LocalContext.current
    val article = state.article
    var viewing by remember { mutableStateOf<Int?>(null) }
    val pictures = remember(article) { article?.blocks.orEmpty().filterIsInstance<ArticleBlock.Picture>().map { it.picture } }
    val open = { link: String ->
        when (val target = biliTarget(link)) {
            is BiliTarget.Video -> onOpenVideo(target.bvid)
            is BiliTarget.Read -> onOpenArticle(target.id)
            is BiliTarget.Room -> onOpenRoom(target.id)
            is BiliTarget.Web -> openInBrowser(context, target.link)
        }
    }
    Column(Modifier.fillMaxSize()) {
        DetailTopBar(tr("专栏"), onBack) {
            IconButton(onClick = { shareLink(context, article?.title.orEmpty(), articleLink(state.id)) }) { Icon(Icons.Outlined.Share, tr("分享")) }
            IconButton(onClick = { openInBrowser(context, articleLink(state.id)) }) { Icon(Icons.Outlined.OpenInBrowser, tr("在浏览器打开")) }
        }
        if (article == null) {
            val error = state.error
            if (error != null) Column(Modifier.fillMaxSize(), horizontalAlignment = Alignment.CenterHorizontally) {
                VideoEmptyState(Icons.Outlined.ErrorOutline, tr("没能打开这篇专栏"), error, tr("重试"), state::load)
            } else ArticleSkeleton()
            return@Column
        }
        Box(Modifier.fillMaxSize(), contentAlignment = Alignment.TopCenter) {
            SelectionContainer {
                LazyColumn(
                    Modifier.widthIn(max = ReadableContentWidth).fillMaxSize(), state.scroll,
                    contentPadding = PaddingValues(start = NekoSpace.lg, end = NekoSpace.lg, bottom = NekoSpace.xxl),
                    verticalArrangement = Arrangement.spacedBy(NekoSpace.md)
                ) {
                    item { ArticleHeader(article, onOpenUp) }
                    itemsIndexed(article.blocks) { _, block ->
                        ArticleBlockView(block, open) { picture -> viewing = pictures.indexOfFirst { it === picture.picture }.coerceAtLeast(0) }
                    }
                }
            }
        }
    }
    viewing?.let { PictureViewer(pictures, it) { viewing = null } }
}

@Composable
private fun ArticleHeader(article: Article, onOpenUp: (Long) -> Unit) {
    val colors = MaterialTheme.colorScheme
    Column(verticalArrangement = Arrangement.spacedBy(NekoSpace.md)) {
        Text(article.title, style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.SemiBold)
        Row(
            Modifier.clip(RoundedCornerShape(NekoRadius.control))
                .clickable(enabled = article.mid != 0L, onClickLabel = tr("打开主页")) { onOpenUp(article.mid) },
            verticalAlignment = Alignment.CenterVertically
        ) {
            Avatar(article.face, 36.dp)
            Spacer(Modifier.width(NekoSpace.md))
            Column {
                Text(article.author, style = MaterialTheme.typography.titleSmall)
                Text(
                    listOf(
                        formatDate(article.publishedAt), tr("{count} 阅读", "count" to formatCount(article.views)),
                        tr("{count} 点赞", "count" to formatCount(article.likes))
                    ).filter { it.isNotEmpty() }.joinToString(" · "),
                    style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant
                )
            }
        }
    }
}

private fun styled(spans: List<ArticleSpan>, linkStyle: SpanStyle, onOpen: (String) -> Unit): AnnotatedString = buildAnnotatedString {
    for (span in spans) {
        val style = SpanStyle(
            fontWeight = if (span.bold) FontWeight.Bold else null, fontStyle = if (span.italic) FontStyle.Italic else null,
            textDecoration = if (span.strike) TextDecoration.LineThrough else null
        )
        withStyle(style) {
            if (span.link.isEmpty()) append(span.text)
            else withLink(LinkAnnotation.Clickable("link", TextLinkStyles(linkStyle)) { onOpen(span.link) }) { append(span.text) }
        }
    }
}

@Composable
private fun ArticleBlockView(block: ArticleBlock, onOpen: (String) -> Unit, onOpenPicture: (ArticleBlock.Picture) -> Unit) {
    val colors = MaterialTheme.colorScheme
    val body = MaterialTheme.typography.bodyLarge.copy(lineHeight = 28.sp)

    @Composable
    fun Words(spans: List<ArticleSpan>, style: TextStyle, modifier: Modifier = Modifier) =
        Text(remember(spans, colors.primary) { styled(spans, SpanStyle(color = colors.primary), onOpen) }, modifier, style = style)

    when (block) {
        is ArticleBlock.Paragraph -> Words(block.spans, body)
        is ArticleBlock.Heading -> Words(block.spans, MaterialTheme.typography.titleLarge, Modifier.padding(top = NekoSpace.sm))
        is ArticleBlock.Quote -> Words(
            block.spans, body.copy(color = colors.onSurfaceVariant),
            Modifier.fillMaxWidth().clip(RoundedCornerShape(NekoRadius.control)).background(colors.surfaceContainerHigh).padding(NekoSpace.md)
        )
        is ArticleBlock.ListItem -> Row(Modifier.padding(start = ((block.level - 1) * 16).dp)) {
            Text(if (block.order > 0) "${block.order}." else "•", style = body, modifier = Modifier.width(28.dp))
            Words(block.spans, body, Modifier.weight(1f))
        }
        is ArticleBlock.Picture -> Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.CenterHorizontally) {
            val picture = block.picture
            val ratio = if (picture.width > 0 && picture.height > 0) picture.width / picture.height else 0f
            val shape = RoundedCornerShape(NekoRadius.control)
            // 小图按原来的大小放，不拉大；长图也不裁
            val sized = if (ratio > 0) Modifier.widthIn(max = picture.width.dp).fillMaxWidth().aspectRatio(ratio.coerceAtLeast(0.2f))
            else Modifier.fillMaxWidth().heightIn(min = 120.dp)
            biliImage(
                biliThumbnail(picture.url, 1080),
                sized.clip(shape).background(colors.surfaceContainerHigh)
                    .clickable(onClickLabel = tr("查看图片"), role = Role.Image) { onOpenPicture(block) },
                ContentScale.Fit
            )
            if (block.caption.isNotEmpty()) Text(
                block.caption, style = MaterialTheme.typography.bodySmall, color = colors.onSurfaceVariant, textAlign = TextAlign.Center,
                modifier = Modifier.padding(top = NekoSpace.xs)
            )
        }
        is ArticleBlock.Code -> Text(
            block.text, style = MaterialTheme.typography.bodyMedium.copy(fontFamily = FontFamily.Monospace),
            modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(NekoRadius.control)).background(colors.surfaceContainerHigh)
                .horizontalScroll(rememberScrollState()).padding(NekoSpace.md)
        )
        is ArticleBlock.Card -> Row(
            Modifier.fillMaxWidth().heightIn(min = 48.dp).clip(RoundedCornerShape(NekoRadius.card)).background(colors.surfaceContainerHigh)
                .clickable(enabled = block.link.isNotEmpty(), role = Role.Button) { onOpen(block.link) }.padding(NekoSpace.md),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Icon(Icons.Outlined.Link, null, Modifier.size(20.dp), tint = colors.onSurfaceVariant)
            Spacer(Modifier.width(NekoSpace.md))
            Text(block.title, style = MaterialTheme.typography.bodyMedium)
        }
        ArticleBlock.Line -> HorizontalDivider(Modifier.padding(vertical = NekoSpace.sm))
    }
}

/** 标题和几行字的形状，内容到了原位换上。 */
@Composable
private fun ArticleSkeleton() {
    val tone = MaterialTheme.colorScheme.surfaceContainerHigh
    val bar = RoundedCornerShape(NekoRadius.cover)
    Column(Modifier.fillMaxWidth().padding(NekoSpace.lg), verticalArrangement = Arrangement.spacedBy(NekoSpace.md)) {
        Box(Modifier.fillMaxWidth(0.8f).height(26.dp).clip(bar).background(tone))
        Box(Modifier.fillMaxWidth(0.4f).height(16.dp).clip(bar).background(tone))
        repeat(6) { Box(Modifier.fillMaxWidth(if (it % 3 == 2) 0.7f else 1f).height(16.dp).clip(bar).background(tone)) }
    }
}
