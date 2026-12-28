import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_live.dart';
import '../../video/bili_messages.dart';
import '../../video/bili_space.dart';
import '../neko_theme.dart';
import '../widgets/page_layout.dart';
import 'live/live_widgets.dart';
import 'video_badges.dart';
import 'video_dynamic_card.dart';
import 'video_feedback.dart';
import 'video_hub.dart';
import 'video_messages_page.dart';
import 'video_paging.dart';
import 'video_widgets.dart';

/// UP 主主页：头部资料 + 视频 / 动态。
class VideoSpacePage extends StatefulWidget {
  const VideoSpacePage({super.key, required this.hub, required this.mid, this.name = '', this.face = ''});

  final VideoHub hub;
  final int mid;

  /// 从哪里点进来就先用那里的名字和头像，资料到了再换。
  final String name;
  final String face;

  @override
  State<VideoSpacePage> createState() => _VideoSpacePageState();
}

class _VideoSpacePageState extends State<VideoSpacePage> {
  BiliClient get client => widget.hub.client;

  BiliSpaceCard? card;
  /// 正在直播时的房间。
  LiveCard? live;
  bool following = false;
  int _fansDelta = 0;
  bool followBusy = false;
  bool showDynamics = false;

  final search = TextEditingController();
  BiliSpaceOrder order = BiliSpaceOrder.latest;
  String keyword = '';
  int total = 0;
  String _dynamicOffset = '';

  late final videos = PagedLoader<BiliVideo>(_loadVideos, keyOf: (video) => video.bvid);
  late final dynamics = PagedLoader<BiliDynamic>(_loadDynamics, keyOf: (item) => item.id);

  @override
  void initState() {
    super.initState();
    unawaited(_loadCard());
    unawaited(_loadLive());
  }

  Future<void> _loadLive() async {
    try {
      final room = await client.live.roomOf(widget.mid);
      if (mounted && room != null) setState(() => live = room);
    } catch (_) {
      // 没问到就当没在播
    }
  }

  @override
  void dispose() {
    search.dispose();
    videos.dispose();
    dynamics.dispose();
    super.dispose();
  }

  Future<void> _loadCard() async {
    try {
      final next = await client.space.card(widget.mid);
      if (!mounted) return;
      setState(() {
        card = next;
        following = next.following;
        _fansDelta = 0;
      });
    } catch (_) {
      // 资料取不到时只显示名字，下面的视频和动态照常加载；真被限制时列表会说明
    }
  }

  Future<PageResult<BiliVideo>> _loadVideos(int page) async {
    final result = await client.space.videos(widget.mid, page: page, order: order, keyword: keyword);
    if (mounted && page == 1) setState(() => total = result.total);
    return (items: result.items, hasMore: page * 30 < result.total);
  }

  Future<PageResult<BiliDynamic>> _loadDynamics(int page) async {
    final result = await client.space.dynamics(widget.mid, offset: page == 1 ? '' : _dynamicOffset);
    _dynamicOffset = result.offset;
    return (items: result.items, hasMore: result.hasMore && result.offset.isNotEmpty);
  }

  Future<void> _toggleFollow() async {
    if (followBusy) return;
    final next = !following;
    setState(() => followBusy = true);
    try {
      await client.follow(widget.mid, follow: next);
      if (!mounted) return;
      setState(() {
        following = next;
        _fansDelta += next ? 1 : -1;
      });
    } catch (failure) {
      if (mounted) showBiliActionError(context, client, tr('关注'), failure);
    } finally {
      if (mounted) setState(() => followBusy = false);
    }
  }

  void _search() {
    if (keyword == search.text.trim()) return;
    setState(() => keyword = search.text.trim());
    unawaited(videos.refresh());
  }

  @override
  Widget build(BuildContext context) {
    final gutter = pageGutter(context);
    final padding = EdgeInsets.symmetric(horizontal: gutter);
    final header = [
      SliverToBoxAdapter(child: _buildHeader(context, gutter)),
      if (live case final room?)
        SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, 0, gutter, NekoSpace.sm),
          sliver: SliverToBoxAdapter(child: LiveNowRow(room: room, hub: widget.hub)),
        ),
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(gutter, NekoSpace.sm, gutter, NekoSpace.md),
          child: _buildTabs(context),
        ),
      ),
    ];
    return Scaffold(
      backgroundColor: NekoPalette.of(context).canvas,
      body: SafeArea(
        child: showDynamics
            ? PagedScrollView<BiliDynamic>(
                key: const ValueKey('space-dynamics'),
                loader: dynamics,
                client: client,
                header: header,
                emptyText: tr('还没有发过动态'),
                slivers: (context, items) => [
                  SliverPadding(
                    padding: padding,
                    sliver: SliverList.builder(
                      itemCount: items.length,
                      itemBuilder: (context, index) => Align(
                        alignment: Alignment.topLeft,
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 760),
                          child: DynamicCard(
                            key: ValueKey('dynamic-${items[index].id}'),
                            item: items[index],
                            hub: widget.hub,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : PagedScrollView<BiliVideo>(
                key: const ValueKey('space-videos'),
                loader: videos,
                client: client,
                header: header,
                emptyText: keyword.isEmpty ? tr('还没有投稿视频') : tr('没有找到相关视频'),
                slivers: (context, items) => [
                  SliverPadding(
                    padding: padding,
                    sliver: VideoGridSliver(
                      count: items.length,
                      itemBuilder: (context, index) {
                        final video = items[index];
                        return VideoGridCard(
                          video: video,
                          hub: widget.hub,
                          showUploader: false,
                          onTap: () => widget.hub.openVideo(context, video),
                        );
                      },
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildHeader(BuildContext context, double gutter) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final info = card;
    final name = (info?.name ?? '').isNotEmpty ? info!.name : widget.name;
    final small = theme.textTheme.bodyMedium?.copyWith(fontSize: 13, color: colors.onSurfaceVariant);
    final hasBanner = (info?.banner ?? '').isNotEmpty;
    Widget stat(String label) => Text(label, style: small);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Stack(
          children: [
            SizedBox(
              height: hasBanner ? 132 : 56,
              width: double.infinity,
              child: hasBanner ? VideoCoverImage(url: info!.banner, width: 1600) : null,
            ),
            Positioned(
              left: gutter - NekoSpace.sm,
              top: NekoSpace.sm,
              child: hasBanner
                  ? IconButton.filledTonal(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back),
                      tooltip: tr('返回'),
                    )
                  : IconButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back),
                      tooltip: tr('返回'),
                    ),
            ),
          ],
        ),
        Padding(
          padding: EdgeInsets.fromLTRB(gutter, NekoSpace.lg, gutter, 0),
          child: LayoutBuilder(
            builder: (context, box) {
              final narrow = box.maxWidth < 520;
              final follow = followBusy || widget.mid == client.session.account.mid ? null : _toggleFollow;
              final follower = following
                  ? FilledButton.tonal(onPressed: follow, child: Text(tr('已关注')))
                  : FilledButton.icon(onPressed: follow, icon: const Icon(Icons.add, size: 18), label: Text(tr('关注')));
              // 自己的主页不用给自己发私信
              final button = widget.mid == client.session.account.mid
                  ? follower
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        OutlinedButton(
                          onPressed: () => openVideoMessages(
                            context,
                            widget.hub,
                            peer: MessageSession(
                              widget.mid,
                              name: name,
                              face: (info?.face ?? '').isNotEmpty ? info!.face : widget.face,
                            ),
                          ),
                          child: Text(tr('私信')),
                        ),
                        const SizedBox(width: NekoSpace.sm),
                        follower,
                      ],
                    );
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  VideoAvatar(url: (info?.face ?? '').isNotEmpty ? info!.face : widget.face, radius: narrow ? 28 : 36),
                  const SizedBox(width: NekoSpace.lg),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (info != null) ...[const SizedBox(width: NekoSpace.sm), LevelBadge(info.level)],
                          ],
                        ),
                        if (info != null) ...[
                          const SizedBox(height: 6),
                          Wrap(
                            spacing: NekoSpace.lg,
                            runSpacing: 2,
                            children: [
                              stat(tr('{count} 粉丝', {'count': formatCount(info.fans + _fansDelta)})),
                              stat(tr('{count} 关注', {'count': formatCount(info.attention)})),
                              stat(tr('{count} 获赞', {'count': formatCount(info.likes)})),
                              stat(tr('{count} 个视频', {'count': formatCount(info.archiveCount)})),
                            ],
                          ),
                        ],
                        if ((info?.official ?? '').isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Icon(Icons.verified_outlined, size: 15, color: colors.primary),
                              ),
                              const SizedBox(width: 4),
                              Expanded(child: Text(info!.official, style: small)),
                            ],
                          ),
                        ],
                        if ((info?.sign ?? '').isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Tooltip(
                            message: info!.sign,
                            child: Text(info.sign, maxLines: 2, overflow: TextOverflow.ellipsis, style: small),
                          ),
                        ],
                        if (narrow) ...[const SizedBox(height: NekoSpace.md), button],
                      ],
                    ),
                  ),
                  if (!narrow) ...[const SizedBox(width: NekoSpace.lg), button],
                ],
              );
            },
          ),
        ),
        const SizedBox(height: NekoSpace.md),
      ],
    );
  }

  Widget _buildTabs(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: NekoSpace.sm,
      runSpacing: NekoSpace.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        ChoiceChip(
          label: Text(total > 0 && keyword.isEmpty ? '${tr('视频')} $total' : tr('视频')),
          selected: !showDynamics,
          showCheckmark: false,
          onSelected: (_) => setState(() => showDynamics = false),
        ),
        ChoiceChip(
          label: Text(tr('动态')),
          selected: showDynamics,
          showCheckmark: false,
          onSelected: (_) => setState(() => showDynamics = true),
        ),
        if (!showDynamics) ...[
          const SizedBox(width: NekoSpace.sm),
          for (final value in BiliSpaceOrder.values)
            TextButton(
              onPressed: () {
                if (order == value) return;
                setState(() => order = value);
                unawaited(videos.refresh());
              },
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                foregroundColor: order == value ? colors.primary : colors.onSurfaceVariant,
              ),
              child: Text(tr(value.label)),
            ),
          SizedBox(
            width: 220,
            height: 36,
            child: TextField(
              key: const ValueKey('space-search'),
              controller: search,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _search(),
              onChanged: (value) {
                // 清空就回到全部视频
                if (value.isEmpty) _search();
              },
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 13),
              decoration: InputDecoration(
                hintText: tr('搜索 TA 的视频'),
                hintStyle: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
                prefixIcon: const Icon(Icons.search, size: 17),
                filled: true,
                fillColor: colors.surfaceContainerHigh,
                contentPadding: EdgeInsets.zero,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(NekoRadius.control),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
