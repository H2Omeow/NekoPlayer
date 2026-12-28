import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_article.dart';
import '../../video/bili_client.dart';
import '../neko_theme.dart';
import 'live/live_widgets.dart';
import 'video_hub.dart';
import 'video_images.dart';
import 'video_paging.dart';
import 'video_widgets.dart';

void openArticle(BuildContext context, VideoHub hub, int id) => unawaited(
  Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => VideoArticlePage(hub: hub, id: id))),
);

/// 专栏：标题、作者、正文和图片。
class VideoArticlePage extends StatefulWidget {
  const VideoArticlePage({super.key, required this.hub, required this.id});

  final VideoHub hub;
  final int id;

  @override
  State<VideoArticlePage> createState() => _VideoArticlePageState();
}

class _VideoArticlePageState extends State<VideoArticlePage> {
  Article? article;
  Object? failure;
  List<String> pictures = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (failure != null) setState(() => failure = null);
    try {
      final loaded = await loadArticle(widget.hub.client, widget.id);
      if (!mounted) return;
      setState(() {
        article = loaded;
        pictures = [
          for (final block in loaded.blocks)
            if (block is ArticlePicture) block.url,
        ];
      });
    } catch (error) {
      if (mounted) setState(() => failure = error);
    }
  }

  void _open(String link) {
    switch (biliTarget(link)) {
      case VideoTarget(:final bvid):
        widget.hub.openVideo(context, BiliVideo(bvid: bvid, aid: 0, title: '', cover: '', upName: ''));
      case ArticleTarget(:final id):
        openArticle(context, widget.hub, id);
      case RoomTarget(:final id):
        widget.hub.openRoom(context, id);
      case WebTarget(:final link):
        unawaited(openWeb(context, link));
    }
  }

  @override
  Widget build(BuildContext context) {
    final loaded = article;
    final link = articleLink(widget.id);
    return Scaffold(
      backgroundColor: NekoPalette.of(context).canvas,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg, vertical: NekoSpace.sm),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back),
                    tooltip: tr('返回'),
                  ),
                  const SizedBox(width: NekoSpace.sm),
                  Expanded(child: Text(tr('专栏'), style: Theme.of(context).textTheme.titleMedium)),
                  IconButton(
                    onPressed: () => unawaited(copyLink(context, link)),
                    icon: const Icon(Icons.link),
                    tooltip: tr('复制链接'),
                  ),
                  IconButton(
                    onPressed: () => unawaited(openWeb(context, link)),
                    icon: const Icon(Icons.open_in_browser),
                    tooltip: tr('在浏览器打开'),
                  ),
                ],
              ),
            ),
            Expanded(
              child: failure != null
                  ? Center(
                      child: VideoFailure(
                        failure: failure!,
                        client: widget.hub.client,
                        onRetry: () => unawaited(_load()),
                      ),
                    )
                  : SelectionArea(
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(NekoSpace.xl, 0, NekoSpace.xl, NekoSpace.xxl),
                        itemCount: loaded == null ? 1 : loaded.blocks.length + 1,
                        itemBuilder: (context, index) => Center(
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 760, minWidth: 760),
                            child: loaded == null
                                ? const _Skeleton()
                                : index == 0
                                ? _buildHeader(context, loaded)
                                : Padding(
                                    padding: const EdgeInsets.only(bottom: NekoSpace.lg),
                                    child: _buildBlock(context, loaded.blocks[index - 1]),
                                  ),
                          ),
                        ),
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, Article loaded) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: NekoSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(loaded.title, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600, height: 1.4)),
          const SizedBox(height: NekoSpace.lg),
          InkWell(
            borderRadius: BorderRadius.circular(NekoRadius.control),
            onTap: loaded.mid == 0
                ? null
                : () => widget.hub.openSpace(context, loaded.mid, name: loaded.author, face: loaded.face),
            child: Row(
              children: [
                VideoAvatar(url: loaded.face, radius: 19),
                const SizedBox(width: NekoSpace.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(loaded.author, style: theme.textTheme.titleSmall),
                      Text(
                        [
                          formatPubdate(loaded.publishedAt, full: false),
                          tr('{count} 阅读', {'count': formatCount(loaded.views)}),
                          tr('{count} 点赞', {'count': formatCount(loaded.likes)}),
                        ].where((part) => part.isNotEmpty).join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBlock(BuildContext context, ArticleBlock block) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final body = theme.textTheme.bodyLarge?.copyWith(height: 1.8);
    final boxed = BoxDecoration(
      color: colors.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(NekoRadius.control),
    );
    switch (block) {
      case ArticleWords(:final kind, :final spans, :final order, :final level):
        Widget words(TextStyle? style) => _Words(spans: spans, style: style, onOpen: _open);
        return switch (kind) {
          ArticleText.paragraph => words(body),
          ArticleText.heading => words(theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
          ArticleText.quote => Container(
            width: double.infinity,
            padding: const EdgeInsets.all(NekoSpace.md),
            decoration: boxed,
            child: words(body?.copyWith(color: colors.onSurfaceVariant)),
          ),
          ArticleText.item => Padding(
            padding: EdgeInsets.only(left: 16.0 * (level - 1)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 28, child: Text(order > 0 ? '$order.' : '•', style: body)),
                Expanded(child: words(body)),
              ],
            ),
          ),
        };
      case ArticlePicture(:final url, :final width, :final height, :final caption):
        final ratio = width > 0 && height > 0 ? width / height : 0.0;
        final image = VideoCoverImage(url: url, width: 760, fit: BoxFit.contain);
        return Column(
          children: [
            // 小图按原来的大小放，不拉大；长图也不裁
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: width > 0 ? width : double.infinity),
              child: Semantics(
                button: true,
                label: tr('查看图片'),
                child: InkWell(
                  onTap: () => unawaited(showImageViewer(context, pictures, pictures.indexOf(url))),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(NekoRadius.control),
                    child: ratio > 0 ? AspectRatio(aspectRatio: ratio, child: image) : image,
                  ),
                ),
              ),
            ),
            if (caption.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(
                caption,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ],
        );
      case ArticleCode(:final text):
        return Container(
          width: double.infinity,
          decoration: boxed,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(NekoSpace.md),
            child: Text(
              text,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontFamily: 'monospace',
                fontFamilyFallback: theme.textTheme.bodyMedium?.fontFamilyFallback,
                height: 1.5,
              ),
            ),
          ),
        );
      case ArticleCard(:final title, :final link):
        return Material(
          color: colors.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(NekoRadius.card),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            leading: const Icon(Icons.link),
            title: Text(title),
            onTap: link.isEmpty ? null : () => _open(link),
          ),
        );
      case ArticleLine():
        return Divider(color: colors.outlineVariant);
    }
  }
}

/// 一段带格式的字；链接能点。
class _Words extends StatefulWidget {
  const _Words({required this.spans, required this.style, required this.onOpen});

  final List<ArticleSpan> spans;
  final TextStyle? style;
  final ValueChanged<String> onOpen;

  @override
  State<_Words> createState() => _WordsState();
}

class _WordsState extends State<_Words> {
  late List<TapGestureRecognizer?> taps = _make();

  List<TapGestureRecognizer?> _make() => [
    for (final span in widget.spans)
      span.link.isEmpty ? null : (TapGestureRecognizer()..onTap = () => widget.onOpen(span.link)),
  ];

  void _drop() {
    for (final tap in taps) {
      tap?.dispose();
    }
  }

  @override
  void didUpdateWidget(_Words old) {
    super.didUpdateWidget(old);
    if (old.spans == widget.spans) return;
    _drop();
    taps = _make();
  }

  @override
  void dispose() {
    _drop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: Text.rich(
      TextSpan(
        children: [
          for (final (index, span) in widget.spans.indexed)
            TextSpan(
              text: span.text,
              recognizer: taps[index],
              mouseCursor: taps[index] == null ? null : SystemMouseCursors.click,
              style: TextStyle(
                fontWeight: span.bold ? FontWeight.w700 : null,
                fontStyle: span.italic ? FontStyle.italic : null,
                decoration: span.strike ? TextDecoration.lineThrough : null,
                color: span.link.isEmpty ? null : Theme.of(context).colorScheme.primary,
              ),
            ),
        ],
      ),
      style: widget.style,
    ),
  );
}

/// 标题和几行字的形状，内容到了原位换上。
class _Skeleton extends StatelessWidget {
  const _Skeleton();

  @override
  Widget build(BuildContext context) {
    final fill = Theme.of(context).colorScheme.surfaceContainerHigh;
    return ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (width, height) in const [(.8, 28.0), (.35, 18.0), (1.0, 16.0), (1.0, 16.0), (.7, 16.0), (1.0, 16.0), (.6, 16.0)])
            Padding(
              padding: const EdgeInsets.only(bottom: NekoSpace.lg),
              child: FractionallySizedBox(
                widthFactor: width,
                child: Container(
                  height: height,
                  decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(NekoRadius.cover)),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
