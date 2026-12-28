import 'package:flutter/foundation.dart';

import '../i18n/tr.dart';
import 'bili_client.dart';
import 'bili_live.dart';

/// 正文里的一小段字；[link] 不为空时能点。
@immutable
class ArticleSpan {
  const ArticleSpan(this.text, {this.bold = false, this.italic = false, this.strike = false, this.link = ''});

  final String text;
  final bool bold;
  final bool italic;
  final bool strike;
  final String link;
}

enum ArticleText { paragraph, heading, quote, item }

sealed class ArticleBlock {
  const ArticleBlock();
}

class ArticleWords extends ArticleBlock {
  const ArticleWords(this.kind, this.spans, {this.order = 0, this.level = 1});

  final ArticleText kind;
  final List<ArticleSpan> spans;

  /// 列表项的序号；是 0 时画圆点。
  final int order;
  final int level;

  String get plain => spans.map((span) => span.text).join();
}

class ArticlePicture extends ArticleBlock {
  const ArticlePicture(this.url, {this.width = 0, this.height = 0, this.caption = ''});

  final String url;
  final double width;
  final double height;
  final String caption;
}

class ArticleCode extends ArticleBlock {
  const ArticleCode(this.text);
  final String text;
}

class ArticleCard extends ArticleBlock {
  const ArticleCard(this.title, this.link);
  final String title;
  final String link;
}

class ArticleLine extends ArticleBlock {
  const ArticleLine();
}

@immutable
class Article {
  const Article({
    required this.id,
    required this.title,
    this.mid = 0,
    this.author = '',
    this.face = '',
    this.publishedAt = 0,
    this.views = 0,
    this.likes = 0,
    this.blocks = const [],
  });

  final int id;
  final String title;
  final int mid;
  final String author;
  final String face;
  final int publishedAt;
  final int views;
  final int likes;
  final List<ArticleBlock> blocks;
}

String articleLink(int id) => 'https://www.bilibili.com/read/cv$id';

Future<Article> loadArticle(BiliClient client, int id) async {
  Future<Map<String, dynamic>> ask() => client.getJson('https://api.bilibili.com/x/article/view?id=$id');
  Map<String, dynamic> body;
  try {
    body = await ask();
  } on BiliException catch (error) {
    // 这个接口隔三差五就说太频繁，等一下通常就好了
    if (error.code != -509) rethrow;
    await Future<void>.delayed(const Duration(milliseconds: 1500));
    body = await ask();
  }
  if (body['data'] is! Map) throw BiliException(tr('没有这篇专栏'), -404);
  return parseArticle(id, body['data']);
}

Article parseArticle(int id, Object? data) {
  final modern = [for (final part in digList(data, 'opus.content.paragraphs')) ..._opusBlocks(part)];
  return Article(
    id: id,
    title: cleanTitle(digText(data, 'title')),
    mid: digInt(data, 'author.mid'),
    author: digText(data, 'author.name'),
    face: normalizeUrl(digText(data, 'author.face')),
    publishedAt: digInt(data, 'publish_time'),
    views: digInt(data, 'stats.view'),
    likes: digInt(data, 'stats.like'),
    blocks: modern.isEmpty ? htmlBlocks(digText(data, 'content')) : modern,
  );
}

String _either(Object? root, List<String> names) =>
    names.map((name) => digText(root, name)).firstWhere((text) => text.isNotEmpty, orElse: () => '');

/// 只留网页地址，别的协议不让点。
String _webLink(String raw) {
  final url = normalizeUrl(raw);
  return url.startsWith('https://') || url.startsWith('http://') ? url : '';
}

ArticlePicture? _picture(String raw, num width, num height) {
  final url = normalizeUrl(raw);
  return url.startsWith('https://') ? ArticlePicture(url, width: width.toDouble(), height: height.toDouble()) : null;
}

// ==================== 新格式：一段一段给好的 ====================

List<ArticleBlock> _opusBlocks(Object? part) {
  final spans = <ArticleSpan>[];
  for (final node in digList(part, 'text.nodes')) {
    final word = dig(node, 'word');
    final card = dig(node, 'link') ?? dig(node, 'rich');
    final span = word != null
        ? ArticleSpan(
            digText(word, 'words'),
            bold: dig(word, 'style.bold') == true,
            italic: dig(word, 'style.italic') == true,
            strike: dig(word, 'style.strikethrough') == true,
          )
        : card != null
        ? ArticleSpan(
            _either(card, const ['show_text', 'text', 'orig_text']),
            link: _webLink(_either(card, const ['link', 'jump_url'])),
          )
        : ArticleSpan(digText(node, 'formula.latex_content'));
    if (span.text.isNotEmpty) spans.add(span);
  }
  final pictures = [
    for (final item in digList(part, 'pic.pics'))
      ?_picture(digText(item, 'url'), digInt(item, 'width'), digInt(item, 'height')),
  ];
  if (pictures.isNotEmpty) return pictures;
  final code = digText(part, 'code.content');
  if (code.isNotEmpty) return [ArticleCode(cleanTitle(code).trimRight())];
  if (dig(part, 'link_card.card') case final card?) {
    final title = _either(part, const ['link_card.card.show_text', 'link_card.default_text']);
    return [if (title.isNotEmpty) ArticleCard(title, _webLink(digText(card, 'link')))];
  }
  final type = digInt(part, 'para_type');
  if (type == 3) return const [ArticleLine()];
  if (spans.every((span) => span.text.trim().isEmpty)) return const [];
  if (dig(part, 'format.heading_type') != null || type == 9) return [ArticleWords(ArticleText.heading, spans)];
  if (dig(part, 'format.list_format') != null) {
    return [
      ArticleWords(
        ArticleText.item,
        spans,
        order: type == 5 ? digInt(part, 'format.list_format.order') : 0,
        level: digInt(part, 'format.list_format.level').clamp(1, 5),
      ),
    ];
  }
  return [ArticleWords(type == 4 ? ArticleText.quote : ArticleText.paragraph, spans)];
}

// ==================== 老格式：一段网页 ====================

final _token = RegExp(r'<(/?)([a-zA-Z][a-zA-Z0-9]*)([^>]*)>|([^<]+)|<');
const _breaks = {
  'p', 'div', 'br', 'figure', 'figcaption', 'ul', 'ol', 'li', 'blockquote', 'pre', //
  'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'hr',
};

String _attribute(String tag, String name) =>
    RegExp('(?:^|\\s)$name\\s*=\\s*"([^"]*)"').firstMatch(tag)?[1]?.replaceAll('&amp;', '&') ?? '';

List<ArticleBlock> htmlBlocks(String html) {
  final out = <ArticleBlock>[];
  final spans = <ArticleSpan>[];
  final open = <String>[];

  /// 每层列表数到几了；无序的是 -1。
  final orders = <int>[];
  var link = '';

  void flush() {
    final line = List.of(spans);
    spans.clear();
    if (line.every((span) => span.text.trim().isEmpty)) return;
    final plain = line.map((span) => span.text).join();
    if (open.contains('figcaption') && out.lastOrNull is ArticlePicture) {
      final picture = out.removeLast() as ArticlePicture;
      out.add(ArticlePicture(picture.url, width: picture.width, height: picture.height, caption: plain.trim()));
    } else if (open.contains('pre')) {
      out.add(ArticleCode(plain.trimRight()));
    } else if (open.contains('li')) {
      final order = orders.lastOrNull ?? 0;
      out.add(ArticleWords(ArticleText.item, line, order: order < 0 ? 0 : order, level: orders.length.clamp(1, 5)));
    } else {
      out.add(
        ArticleWords(
          open.any(RegExp(r'^h\d$').hasMatch)
              ? ArticleText.heading
              : open.contains('blockquote')
              ? ArticleText.quote
              : ArticleText.paragraph,
          line,
        ),
      );
    }
  }

  for (final token in _token.allMatches(html)) {
    final text = token[4];
    if (text != null) {
      var plain = cleanTitle(text).replaceAll('&nbsp;', ' ');
      if (!open.contains('pre')) plain = plain.replaceAll('\n', ' ');
      if (plain.isEmpty) continue;
      spans.add(
        ArticleSpan(
          plain,
          bold: open.contains('strong') || open.contains('b'),
          italic: open.contains('em') || open.contains('i'),
          strike: open.contains('s') || open.contains('del'),
          link: link,
        ),
      );
      continue;
    }
    final name = token[2]?.toLowerCase();
    if (name == null) continue;
    final attributes = token[3]!;
    if (name == 'img') {
      flush();
      final source = _attribute(attributes, 'data-src');
      final picture = _picture(
        source.isEmpty ? _attribute(attributes, 'src') : source,
        asInt(_attribute(attributes, 'width')),
        asInt(_attribute(attributes, 'height')),
      );
      // 分割线也是一张图
      if (attributes.contains('cut-off')) {
        out.add(const ArticleLine());
      } else if (picture != null) {
        out.add(picture);
      }
      continue;
    }
    if (_breaks.contains(name)) flush();
    if (token[1]!.isEmpty) {
      if (name == 'hr') out.add(const ArticleLine());
      if (name == 'br' || name == 'hr') continue;
      if (!attributes.endsWith('/')) open.add(name);
      if (name == 'ol') orders.add(0);
      if (name == 'ul') orders.add(-1);
      if (name == 'li' && orders.isNotEmpty && orders.last >= 0) orders.last++;
      if (name == 'a') link = _webLink(_attribute(attributes, 'href'));
    } else {
      final at = open.lastIndexOf(name);
      if (at >= 0) open.removeRange(at, open.length);
      if ((name == 'ol' || name == 'ul') && orders.isNotEmpty) orders.removeLast();
      if (name == 'a') link = '';
    }
  }
  flush();
  return out;
}

// ==================== 链接 ====================

/// 正文里的链接指向哪里：视频、专栏和直播间留在应用里看，其余交给浏览器。
sealed class BiliTarget {
  const BiliTarget();
}

class VideoTarget extends BiliTarget {
  const VideoTarget(this.bvid);
  final String bvid;
}

class ArticleTarget extends BiliTarget {
  const ArticleTarget(this.id);
  final int id;
}

class RoomTarget extends BiliTarget {
  const RoomTarget(this.id);
  final int id;
}

class WebTarget extends BiliTarget {
  const WebTarget(this.link);
  final String link;
}

BiliTarget biliTarget(String link) {
  final path = RegExp(r'^https?://(?:www\.|m\.)?bilibili\.com/(.*)$').firstMatch(link)?[1] ?? '';
  if (RegExp(r'^video/(BV[0-9A-Za-z]{10})').firstMatch(path)?[1] case final bvid?) return VideoTarget(bvid);
  if (RegExp(r'^read/(?:mobile/|cv)(\d{1,18})').firstMatch(path)?[1] case final id?) return ArticleTarget(int.parse(id));
  if (RegExp(r'^https?://live\.bilibili\.com/(\d{1,18})(?:[/?#].*)?$').firstMatch(link)?[1] case final id?) {
    return RoomTarget(int.parse(id));
  }
  return WebTarget(link);
}
