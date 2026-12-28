import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_find.dart';
import '../../video/bili_live.dart';
import '../neko_theme.dart';
import 'live/live_widgets.dart';
import 'video_article_page.dart';
import 'video_hub.dart';
import 'video_paging.dart';
import 'video_widgets.dart';

/// 除视频外的一类搜索结果；翻页、出错和滚动位置各管各的。
class SearchResultList extends StatelessWidget {
  const SearchResultList({super.key, required this.kind, required this.loader, required this.hub});

  final SearchKind kind;
  final PagedLoader<Object> loader;
  final VideoHub hub;

  /// 按 [kind] 取结果的加载器，[order] 每次翻页时再问。
  static PagedLoader<Object> loaderFor(BiliClient client, SearchKind kind, String keyword, String Function() order) =>
      PagedLoader<Object>(
        (page) async {
          final LivePage<Object> found = await switch (kind) {
            SearchKind.live => client.find.rooms(keyword, page, order()),
            SearchKind.user => client.find.users(keyword, page, order()),
            SearchKind.article => client.find.articles(keyword, page, order()),
            _ => client.find.seasons(kind, keyword, page),
          };
          return (items: found.items, hasMore: found.hasMore);
        },
        keyOf: (item) => switch (item) {
          LiveCard(:final roomId) => roomId,
          FoundUser(:final mid) => mid,
          FoundArticle(:final id) => id,
          FoundSeason(:final id) => id,
          _ => item,
        },
      );

  String get _empty => switch (kind) {
    SearchKind.live => tr('没有找到相关直播'),
    SearchKind.user => tr('没有找到相关用户'),
    SearchKind.article => tr('没有找到相关专栏'),
    SearchKind.bangumi => tr('没有找到相关番剧'),
    SearchKind.film => tr('没有找到相关影视'),
    SearchKind.video => tr('没有找到相关视频'),
  };

  @override
  Widget build(BuildContext context) => PagedScrollView<Object>(
    loader: loader,
    client: hub.client,
    emptyText: _empty,
    emptyIcon: Icons.search_off,
    padding: const EdgeInsets.fromLTRB(NekoSpace.xl, NekoSpace.md, NekoSpace.xl, 0),
    slivers: (context, items) => [
      if (kind == SearchKind.live)
        VideoGridSliver(
          count: items.length,
          itemBuilder: (_, index) => LiveGridCard(room: items[index] as LiveCard, hub: hub),
        )
      else
        SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 560,
            mainAxisSpacing: NekoSpace.sm,
            crossAxisSpacing: NekoSpace.lg,
            mainAxisExtent: switch (kind) {
              SearchKind.user => 24 + MediaQuery.textScalerOf(context).scale(66),
              SearchKind.article => 24 + MediaQuery.textScalerOf(context).scale(100),
              _ => 24 + MediaQuery.textScalerOf(context).scale(140),
            },
          ),
          itemCount: items.length,
          itemBuilder: (context, index) => switch (items[index]) {
            final FoundUser user => _UserTile(user: user, hub: hub),
            final FoundArticle article => _ArticleTile(article: article, hub: hub),
            final FoundSeason season => _SeasonTile(season: season),
            _ => const SizedBox.shrink(),
          },
        ),
    ],
  );
}

class _Tile extends StatelessWidget {
  const _Tile({required this.onTap, required this.children, this.align = CrossAxisAlignment.start});

  final VoidCallback onTap;
  final List<Widget> children;
  final CrossAxisAlignment align;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    borderRadius: BorderRadius.circular(NekoRadius.card),
    child: Padding(
      padding: const EdgeInsets.all(NekoSpace.md),
      child: Row(crossAxisAlignment: align, children: children),
    ),
  );
}

Widget _title(BuildContext context, String text, [int lines = 1]) => Text(
  text,
  maxLines: lines,
  overflow: TextOverflow.ellipsis,
  style: Theme.of(context).textTheme.bodyLarge?.copyWith(fontWeight: FontWeight.w500, height: 1.35),
);

Widget _note(BuildContext context, String text, [int lines = 1]) => Text(
  text,
  maxLines: lines,
  overflow: TextOverflow.ellipsis,
  style: Theme.of(context).textTheme.bodySmall?.copyWith(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    height: 1.45,
  ),
);

Widget _picture(String url, double width, double ratio) => ClipRRect(
  borderRadius: BorderRadius.circular(NekoRadius.control),
  child: SizedBox(
    width: width,
    child: AspectRatio(aspectRatio: ratio, child: VideoCoverImage(url: url, width: width * 1.5)),
  ),
);

class _UserTile extends StatelessWidget {
  const _UserTile({required this.user, required this.hub});

  final FoundUser user;
  final VideoHub hub;

  @override
  Widget build(BuildContext context) => _Tile(
    align: CrossAxisAlignment.center,
    onTap: () => hub.openSpace(context, user.mid, name: user.name, face: user.face),
    children: [
      VideoAvatar(url: user.face, radius: 28),
      const SizedBox(width: NekoSpace.md),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            _title(context, user.name),
            _note(
              context,
              '${tr('{count} 粉丝', {'count': formatCount(user.fans)})} · ${tr('{count} 个视频', {'count': formatCount(user.videos)})}',
            ),
            if (user.official.isNotEmpty || user.sign.isNotEmpty)
              _note(context, user.official.isEmpty ? user.sign : user.official),
          ],
        ),
      ),
      if (user.liveRoom > 0)
        TextButton(onPressed: () => hub.openRoom(context, user.liveRoom), child: const LiveBadge()),
    ],
  );
}

class _ArticleTile extends StatelessWidget {
  const _ArticleTile({required this.article, required this.hub});

  final FoundArticle article;
  final VideoHub hub;

  @override
  Widget build(BuildContext context) => _Tile(
    onTap: () => openArticle(context, hub, article.id),
    children: [
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _title(context, article.title, 2),
            const SizedBox(height: 2),
            Expanded(child: _note(context, article.summary, 2)),
            _note(
              context,
              [
                article.author,
                tr('{count} 阅读', {'count': formatCount(article.views)}),
                tr('{count} 点赞', {'count': formatCount(article.likes)}),
              ].where((part) => part.isNotEmpty).join(' · '),
            ),
          ],
        ),
      ),
      if (article.cover.isNotEmpty) ...[
        const SizedBox(width: NekoSpace.md),
        _picture(article.cover, 128, 4 / 3),
      ],
    ],
  );
}

class _SeasonTile extends StatelessWidget {
  const _SeasonTile({required this.season});

  final FoundSeason season;

  @override
  Widget build(BuildContext context) => _Tile(
    onTap: () => unawaited(openWeb(context, season.link)),
    children: [
      _picture(season.cover, 100, 3 / 4),
      const SizedBox(width: NekoSpace.md),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _title(context, season.title),
            _note(context, [season.type, season.about].where((part) => part.isNotEmpty).join(' · ')),
            _note(
              context,
              [
                if (season.score.isNotEmpty) tr('{score} 分', {'score': season.score}),
                season.progress,
              ].where((part) => part.isNotEmpty).join(' · '),
            ),
            Expanded(child: _note(context, season.desc, 2)),
            Text(
              tr('到 B 站观看'),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(color: Theme.of(context).colorScheme.primary),
            ),
          ],
        ),
      ),
    ],
  );
}
