import 'dart:async';

import 'package:flutter/material.dart';

import '../../../i18n/tr.dart';
import '../../../video/bili_client.dart';
import '../../../video/bili_live.dart';
import '../../neko_theme.dart';
import '../../widgets/horizontal_shelf.dart';
import '../../widgets/page_layout.dart';
import '../video_feedback.dart';
import '../video_hub.dart';
import '../video_paging.dart';
import '../video_widgets.dart';
import 'live_feed.dart';
import 'live_prefs.dart';
import 'live_widgets.dart';

/// 视频首页「直播」分区的内容：关注的人谁在播、推荐和各个分区。
class LiveHome extends StatefulWidget {
  const LiveHome({super.key, required this.hub, required this.placeholder});

  final VideoHub hub;

  /// 内容没到时的占位卡片，和首页别的分区用同一个。
  final Widget placeholder;

  @override
  State<LiveHome> createState() => LiveHomeState();
}

class LiveHomeState extends State<LiveHome> {
  BiliClient get client => widget.hub.client;
  LiveFeed get feed => widget.hub.home.live;
  PagedLoader<LiveCard> get rooms => feed.rooms;
  late final controller = ScrollController(initialScrollOffset: feed.offset);

  @override
  void initState() {
    super.initState();
    unawaited(LivePrefs.instance.load());
    controller.addListener(_onScroll);
    // 正在搭界面，这时不能让别的部件跟着重画
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) feed.open();
    });
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  /// 再点一次「直播」：回到顶部。
  void toTop() {
    if (!controller.hasClients) return;
    unawaited(controller.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut));
  }

  void _onScroll() {
    if (!mounted || !controller.hasClients || !rooms.started) return;
    feed.offset = controller.offset;
    // 出错后不跟着滚动自动重试，由页脚的「重试」触发
    if (rooms.failure != null) return;
    if (controller.position.extentAfter < 480) unawaited(rooms.more());
  }

  void _fill() => WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());

  @override
  Widget build(BuildContext context) {
    final gutter = pageGutter(context);
    final side = EdgeInsets.symmetric(horizontal: gutter);
    return ListenableBuilder(
      listenable: Listenable.merge([feed, LivePrefs.instance]),
      builder: (context, _) {
        final items = LivePrefs.instance.visible(rooms.items);
        final first = rooms.items.isEmpty && (rooms.loading || !rooms.started);
        if (rooms.items.isNotEmpty && !rooms.loading && rooms.hasMore) _fill();
        return CustomScrollView(
          controller: controller,
          slivers: [
            SliverPadding(padding: side, sliver: SliverToBoxAdapter(child: _buildFollowing(context))),
            SliverPadding(padding: side, sliver: SliverToBoxAdapter(child: _buildAreas())),
            if (rooms.items.isEmpty && !first)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: rooms.failure == null
                      ? Text(tr('这里现在没人直播'))
                      : VideoFailure(failure: rooms.failure!, client: client, onRetry: () => unawaited(rooms.refresh())),
                ),
              )
            else ...[
              SliverPadding(
                padding: EdgeInsets.fromLTRB(gutter, NekoSpace.sm, gutter, 0),
                sliver: VideoGridSliver(
                  count: first ? 12 : items.length,
                  itemBuilder: (context, index) => first
                      ? widget.placeholder
                      : LiveGridCard(
                          key: ValueKey(items[index].roomId),
                          room: items[index],
                          hub: widget.hub,
                          onHide: () {
                            LivePrefs.instance.hide(items[index].uid);
                            showVideoToast(context, tr('以后不再推荐这位主播'));
                          },
                        ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 72,
                  child: Center(
                    child: first
                        ? null
                        : rooms.loading
                        ? const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2))
                        : rooms.failure != null
                        ? TextButton.icon(
                            onPressed: () => unawaited(rooms.more()),
                            icon: const Icon(Icons.refresh, size: 16),
                            label: Text(tr('加载失败，点击重试')),
                          )
                        : rooms.hasMore
                        ? null
                        : Text(tr('— 已经到底啦 —'), style: Theme.of(context).textTheme.labelSmall),
                  ),
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildFollowing(BuildContext context) {
    final note = Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant);
    final list = feed.following;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: NekoSpace.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          VideoSectionHeader(title: tr('我关注的正在直播')),
          const SizedBox(height: NekoSpace.sm),
          if (!feed.member)
            TextButton(onPressed: () => showBiliLogin(context, client), child: Text(tr('登录后看看关注的人谁在直播')))
          else if (list == null)
            Text(tr('加载中…'), style: note)
          else if (list.isEmpty)
            Text(tr('关注的主播现在都没开播'), style: note)
          else
            HorizontalShelf(
              height: 190,
              arrowCenter: 58,
              spacing: NekoSpace.md,
              itemCount: list.length,
              itemBuilder: (_, index) =>
                  SizedBox(width: 208, child: LiveGridCard(room: list[index], hub: widget.hub)),
            ),
        ],
      ),
    );
  }

  Widget _buildAreas() {
    Widget row(List<Widget> chips) => Padding(
      padding: const EdgeInsets.only(bottom: NekoSpace.sm),
      child: HorizontalShelf(
        height: 40,
        spacing: NekoSpace.sm,
        itemCount: chips.length,
        itemBuilder: (_, index) => Center(child: chips[index]),
      ),
    );
    Widget chip(String label, bool selected, VoidCallback onTap) => ChoiceChip(
      label: Text(label),
      selected: selected,
      showCheckmark: false,
      visualDensity: VisualDensity.compact,
      onSelected: (_) => onTap(),
    );
    final LiveFeed(:areas, :parent, :child, :choose) = feed;
    final children = parent?.children ?? const <LiveArea>[];
    return Column(
      children: [
        row([
          chip(tr('推荐'), parent == null, () => choose(null)),
          for (final area in areas) chip(area.name, parent?.id == area.id, () => choose(area)),
        ]),
        if (children.isNotEmpty)
          row([
            chip(tr('全部'), child == null, () => choose(parent)),
            for (final area in children) chip(area.name, child?.id == area.id, () => choose(parent, sub: area)),
          ]),
      ],
    );
  }
}
