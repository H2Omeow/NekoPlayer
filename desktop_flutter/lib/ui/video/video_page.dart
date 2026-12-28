import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../data/account_store.dart';
import '../../video/bili_client.dart';
import '../../video/video_settings.dart';
import '../cloud_files_page.dart';
import '../neko_theme.dart';
import '../widgets/page_layout.dart';
import '../widgets/horizontal_shelf.dart';
import '../widgets/still_image.dart';
import 'live/live_home.dart';
import 'video_feedback_menu.dart';
import 'video_home_feed.dart';
import 'video_hub.dart';
import 'video_login_dialog.dart';
import 'video_mine_page.dart';
import 'video_search_page.dart';
import 'video_skeletons.dart';
import 'video_widgets.dart';

/// 视频模块首页：搜索 + 推荐/热门/关注 + 双列封面墙。
class VideoPage extends StatefulWidget {
  const VideoPage({super.key, required this.hub, this.accounts});

  final VideoHub hub;
  final AccountStore? accounts;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  VideoHub get hub => widget.hub;
  BiliClient get client => hub.client;
  VideoHomeFeed get home => hub.home;
  late final scrollController = ScrollController(initialScrollOffset: home.offset);
  final _live = GlobalKey<LiveHomeState>();
  BiliAccount account = BiliAccount.guest;
  StreamSubscription<BiliAccount>? accountSub;
  VideoSettingsStore? store;

  @override
  void initState() {
    super.initState();
    store = hub.store;
    if (store == null) {
      unawaited(hub.load().then((session) {
        if (mounted) setState(() => store = session.store);
      }));
    }
    account = client.session.account;
    client.session.ensureLoaded().then((_) {
      if (!mounted) return;
      setState(() => account = client.session.account);
      // 本机保存的登录态可能早已过期，向服务端确认一次；失效时会如实退出登录
      if (account.isLogin) unawaited(client.refreshAccount());
    });
    accountSub = client.session.changes.listen((next) {
      if (!mounted) return;
      final loginChanged = next.isLogin != account.isLogin;
      setState(() => account = next);
      // 登录或退出后，「关注」分区的内容完全不同，立即重新拉取
      if (loginChanged && home.kind == 'following') unawaited(home.load(reset: true));
    });
    scrollController.addListener(_onScroll);
    home
      ..open()
      ..addListener(_onFeed);
    hub.local.addListener(_onHidden);
  }

  void _onHidden() => setState(() {});

  @override
  void dispose() {
    home.removeListener(_onFeed);
    hub.local.removeListener(_onHidden);
    accountSub?.cancel();
    scrollController.dispose();
    super.dispose();
  }

  void _onFeed() {
    setState(() {});
    // 换了一批，从头看起
    if (home.items.isEmpty && scrollController.hasClients) scrollController.jumpTo(0);
    // 窗口很高时一页填不满，滚动条不会动，要主动接着加载
    if (!home.loading) WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());
  }

  void _onScroll() {
    if (!mounted || !scrollController.hasClients) return;
    final position = scrollController.position;
    if (home.items.isNotEmpty) home.offset = position.pixels;
    // 翻页出错后不再随滚动自动重试（否则会一直打接口），由页脚的「重试」触发
    if (home.loading || !home.hasMore || home.error != null) return;
    if (position.pixels > position.maxScrollExtent - 480) unawaited(home.load(reset: false));
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoSearchPage(hub: hub),
      ),
    );
  }

  void _openMine() {
    final accounts = widget.accounts;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoMinePage(
          hub: hub,
          onOpenCloud: accounts == null
              ? null
              : () => Navigator.of(context).push(
                    MaterialPageRoute<void>(builder: (_) => CloudFilesPage(accounts: accounts, player: hub.music)),
                  ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    // 不再铺窗口底色：和其他页面一样露出内容面板本身的颜色
    if (store == null) return const Center(child: CircularProgressIndicator());
    final gutter = pageGutter(context);
    return Material(
      type: MaterialType.transparency,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(gutter, NekoSpace.lg, gutter, NekoSpace.sm),
            child: Row(
              children: [
                Text(
                  tr('视频'),
                  // 与其他页面的 PageHeader 同一字号
                  style: Theme.of(context).textTheme.headlineMedium,
                ),
                const SizedBox(width: NekoSpace.lg),
                Expanded(child: _SearchField(onTap: _openSearch)),
                const SizedBox(width: NekoSpace.md),
                InkWell(
                  borderRadius: BorderRadius.circular(999),
                  onTap: _openMine,
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 15,
                        backgroundColor: colors.surfaceContainerHigh,
                        foregroundImage: account.face.isEmpty ? null : StillImage(biliImage(context, account.face, 30)),
                        child: Icon(Icons.person_outline, size: 17, color: colors.onSurfaceVariant),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        account.isLogin ? account.name : tr('登录'),
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const SizedBox(width: 4),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: EdgeInsets.symmetric(horizontal: gutter),
            child: Row(
              children: [
                Expanded(
                  // 窗口变窄时分区标签横向滚动，而不是溢出到窗口外
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final entry in VideoHomeFeed.kinds.entries) ...[
                          _Chip(
                            label: tr(entry.value),
                            selected: home.kind == entry.key,
                            onTap: () {
                              if (home.streaming && entry.key == home.kind) {
                                _live.currentState?.toTop();
                                return;
                              }
                              if (home.kind == entry.key && home.items.isNotEmpty) {
                                // 再点一次当前分区 = 回到顶部
                                if (scrollController.hasClients) {
                                  scrollController.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
                                }
                                return;
                              }
                              if (scrollController.hasClients) scrollController.jumpTo(0);
                              home.show(entry.key);
                            },
                          ),
                          const SizedBox(width: NekoSpace.sm),
                        ],
                      ],
                    ),
                  ),
                ),
                IconButton(
                  onPressed: home.loading ? null : home.refresh,
                  icon: const Icon(Icons.refresh, size: 18),
                  tooltip: tr('刷新'),
                  visualDensity: VisualDensity.compact,
                ),
                if (account.isLogin && MediaQuery.sizeOf(context).width >= 960)
                  Text(
                    tr('已登录 B 站 · 可播放 1080P'),
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                  ),
              ],
            ),
          ),
          const SizedBox(height: NekoSpace.sm),
          Expanded(
            child: home.streaming
                ? LiveHome(key: _live, hub: hub, placeholder: const VideoCardSkeleton())
                : _buildGrid(context),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final following = home.kind == 'following';
    final error = home.error;
    if (following && !account.isLogin) {
      return _EmptyState(
        icon: Icons.subscriptions_outlined,
        title: tr('登录后可查看关注动态'),
        action: FilledButton(
          onPressed: () => showDialog<void>(
            context: context,
            builder: (_) => BiliLoginDialog(client: client),
          ),
          child: Text(tr('登录')),
        ),
      );
    }
    if (error != null) {
      return _EmptyState(
        icon: Icons.cloud_off_outlined,
        title: error,
        action: FilledButton.tonal(onPressed: () => home.load(reset: true), child: Text(tr('重试'))),
      );
    }
    return _EmptyState(
      icon: following ? Icons.subscriptions_outlined : Icons.search_off,
      title: following ? tr('关注的 UP 主还没有新投稿') : tr('没有找到视频，换个关键词试试'),
    );
  }

  Widget _buildGrid(BuildContext context) {
    final gutter = pageGutter(context);
    final colors = Theme.of(context).colorScheme;
    // 推荐类的分区去掉不想看的；关注是自己要看的，不动
    final suggested = home.kind != 'following';
    final loading = home.loading;
    final items = suggested ? hub.local.visible(home.items) : home.items;
    final firstLoad = items.isEmpty && loading;
    if (items.isEmpty && !loading) return _buildEmpty(context);
    return NotificationListener<ScrollMetricsNotification>(
      // 窗口变大以后一页又填不满了
      onNotification: (_) {
        _onScroll();
        return false;
      },
      child: CustomScrollView(
        controller: scrollController,
        slivers: [
          SliverToBoxAdapter(child: _ContinueWatching(hub: hub, store: store!, gutter: gutter)),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, NekoSpace.sm, gutter, NekoSpace.lg),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) => SliverGrid(
                gridDelegate: videoGridDelegate(context, constraints.crossAxisExtent),
                delegate: firstLoad
                    // 首屏用占位卡片代替转圈，内容出来时版面不跳动
                    ? SliverChildBuilderDelegate((context, index) => const VideoCardSkeleton(), childCount: 12)
                    : SliverChildBuilderDelegate(
                        (context, index) {
                          final card = VideoGridCard(
                            video: items[index],
                            hub: hub,
                            onTap: () => hub.openVideo(context, items[index]),
                          );
                          return suggested ? VideoFeedbackScope(child: card) : card;
                        },
                        childCount: items.length,
                      ),
              ),
            ),
          ),
          if (!firstLoad)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: NekoSpace.xxl),
                child: Center(
                  child: loading
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                      : home.error != null
                          ? TextButton.icon(
                              onPressed: () => unawaited(home.load(reset: false)),
                              icon: const Icon(Icons.refresh, size: 16),
                              label: Text(tr('加载失败，点击重试')),
                            )
                          : !home.hasMore
                              ? Text(
                                  tr('— 已经到底啦 —'),
                                  style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                                )
                              : const SizedBox(height: 22),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 「继续观看」一排；边看边更新，没有记录时不占地方。
class _ContinueWatching extends StatelessWidget {
  const _ContinueWatching({required this.hub, required this.store, required this.gutter});

  final VideoHub hub;
  final VideoSettingsStore store;
  final double gutter;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final watch = store.watchHistory;
      if (watch.isEmpty) return const SizedBox.shrink();
      return Padding(
        padding: EdgeInsets.fromLTRB(gutter, NekoSpace.sm, gutter, NekoSpace.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            VideoSectionHeader(title: tr('继续观看')),
            const SizedBox(height: NekoSpace.sm),
            HorizontalShelf(
              height: 196,
              // 对准 16:9 封面（宽 236）的中间
              arrowCenter: 66,
              spacing: NekoSpace.md,
              itemCount: watch.length,
              itemBuilder: (context, index) {
                final entry = watch[index];
                final video = watchEntryVideo(entry);
                return VideoMenuRegion(
                  hub: hub,
                  video: video,
                  child: VideoRailCard(
                    video: video,
                    progress: entry.progress,
                    onTap: () => hub.openVideo(context, video),
                  ),
                );
              },
            ),
            const SizedBox(height: NekoSpace.md),
            VideoSectionHeader(title: tr('为你推荐')),
          ],
        ),
      );
    },
  );
}

/// 空状态 / 错误状态：图标 + 一句话 + 可选的下一步操作。
class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.icon, required this.title, this.action});

  final IconData icon;
  final String title;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(NekoSpace.xl),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 44, color: colors.onSurfaceVariant.withValues(alpha: 0.6)),
              const SizedBox(height: NekoSpace.md),
              Text(
                title,
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant, height: 1.5),
              ),
              if (action != null) ...[
                const SizedBox(height: NekoSpace.lg),
                action!,
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 看着是搜索框，点了进搜索页。
class _SearchField extends StatelessWidget {
  const _SearchField({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 38,
      child: TextField(
        readOnly: true,
        onTap: onTap,
        style: Theme.of(context).textTheme.bodyMedium,
        decoration: InputDecoration(
          hintText: tr('搜索视频、UP 主，或直接粘贴 BV 号'),
          hintStyle: TextStyle(color: colors.onSurfaceVariant.withValues(alpha: 0.8), fontSize: 13),
          prefixIcon: const Icon(Icons.search, size: 18),
          filled: true,
          fillColor: colors.surfaceContainerHigh,
          contentPadding: EdgeInsets.zero,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(NekoRadius.control),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.selected, required this.onTap});

  final String label;
  final bool selected;
  final VoidCallback onTap;

  // 与发现页等处的筛选标签同一套主题样式
  @override
  Widget build(BuildContext context) => ChoiceChip(
    label: Text(label),
    selected: selected,
    showCheckmark: false,
    onSelected: (_) => onTap(),
  );
}
