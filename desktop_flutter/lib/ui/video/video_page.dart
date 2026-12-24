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
import 'video_hub.dart';
import 'video_login_dialog.dart';
import 'video_mine_page.dart';
import 'video_search_page.dart';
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
  final searchController = TextEditingController();
  final scrollController = ScrollController();

  List<BiliVideo> items = const [];
  String keyword = '';
  String order = 'totalrank';
  /// 首页分区：推荐 / 音乐现场 / MV / 知识 / 关注。
  static const feedKinds = <String, String>{
    'recommend': '推荐',
    'live': '音乐现场',
    'mv': 'MV',
    'knowledge': '知识',
    'following': '关注',
  };
  String feed = 'recommend';
  bool loading = false;
  bool hasMore = true;
  String? error;
  int page = 1;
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
      if (loginChanged && feed == 'following' && keyword.isEmpty) unawaited(_load(reset: true));
    });
    scrollController.addListener(_onScroll);
    unawaited(_load(reset: true));
  }

  @override
  void dispose() {
    accountSub?.cancel();
    searchController.dispose();
    scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    // 翻页出错后不再随滚动自动重试（否则会一直打接口），由页脚的「重试」触发
    if (!mounted || !scrollController.hasClients || loading || !hasMore || error != null) return;
    final position = scrollController.position;
    if (position.pixels > position.maxScrollExtent - 480) {
      unawaited(_load(reset: false));
    }
  }

  /// 每次「重新加载」都换一个代号；旧请求回来时发现代号对不上就丢弃，
  /// 这样加载途中切换分区不会被忽略，旧分区的结果也不会落到新分区下面。
  int _generation = 0;

  Future<void> _load({required bool reset}) async {
    if (loading && !reset) return;
    final generation = reset ? ++_generation : _generation;
    if (reset) {
      page = 1;
      setState(() {
        loading = true;
        hasMore = true;
        error = null;
        items = const [];
      });
    } else {
      setState(() {
        loading = true;
        error = null;
      });
    }
    try {
      final List<BiliVideo> next;
      final trimmed = keyword.trim();
      if (trimmed.isNotEmpty) {
        next = await client.search(trimmed, page: page, order: order);
      } else {
        switch (feed) {
          case 'live':
            next = await client.search('音乐现场', page: page, order: order);
          case 'mv':
            next = await client.search('MV 音乐', page: page, order: order);
          case 'knowledge':
            next = await client.search('知识', page: page, order: order);
          case 'following':
            next = await client.followingVideos(page: page);
          default:
            next = await client.popular(page: page);
        }
      }
      if (!mounted || generation != _generation) return;
      setState(() {
        final before = reset ? 0 : items.length;
        items = reset
            ? next
            : {
                for (final item in [...items, ...next]) item.bvid: item,
              }.values.toList(growable: false);
        // 没有带来任何新视频就是到底了，否则滚动到底会无限请求同一页
        hasMore = next.isNotEmpty && items.length > before;
        page = page + 1;
        loading = false;
        error = null;
      });
      // 窗口很高时一页填不满，滚动条不会动，要主动接着加载
      WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());
    } catch (failure) {
      if (!mounted || generation != _generation) return;
      setState(() {
        loading = false;
        error = failure is BiliException && failure.restricted
            ? tr('B 站暂时限制了访问，登录后再试')
            : tr('加载失败：') + failure.toString();
      });
    }
  }

  void _submit(String value) {
    keyword = value.trim();
    scrollController.jumpTo(0);
    unawaited(_load(reset: true));
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoSearchPage(hub: hub, initialQuery: keyword),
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
                Expanded(
                  child: _SearchField(
                    controller: searchController,
                    readOnly: true,
                    onTap: _openSearch,
                    onSubmitted: _submit,
                    onClear: () {
                      searchController.clear();
                      keyword = '';
                      unawaited(_load(reset: true));
                    },
                  ),
                ),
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
                        for (final entry in feedKinds.entries) ...[
                          _Chip(
                            label: tr(entry.value),
                            selected: feed == entry.key && keyword.isEmpty,
                            onTap: () {
                              if (feed == entry.key && keyword.isEmpty && items.isNotEmpty) {
                                // 再点一次当前分区 = 回到顶部
                                if (scrollController.hasClients) {
                                  scrollController.animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
                                }
                                return;
                              }
                              feed = entry.key;
                              keyword = '';
                              searchController.clear();
                              if (scrollController.hasClients) scrollController.jumpTo(0);
                              unawaited(_load(reset: true));
                            },
                          ),
                          const SizedBox(width: NekoSpace.sm),
                        ],
                      ],
                    ),
                  ),
                ),
                IconButton(
                  onPressed: loading ? null : () => unawaited(_load(reset: true)),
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
          Expanded(child: _buildGrid(context)),
        ],
      ),
    );
  }

  Widget _buildEmpty(BuildContext context) {
    final following = feed == 'following' && keyword.isEmpty;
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
        title: error!,
        action: FilledButton.tonal(onPressed: () => _load(reset: true), child: Text(tr('重试'))),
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
          if (keyword.isEmpty) SliverToBoxAdapter(child: _ContinueWatching(hub: hub, store: store!, gutter: gutter)),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(gutter, NekoSpace.sm, gutter, NekoSpace.lg),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) => SliverGrid(
                gridDelegate: videoGridDelegate(context, constraints.crossAxisExtent),
                delegate: firstLoad
                    // 首屏用占位卡片代替转圈，内容出来时版面不跳动
                    ? SliverChildBuilderDelegate((context, index) => const _VideoCardSkeleton(), childCount: 12)
                    : SliverChildBuilderDelegate(
                        (context, index) => VideoGridCard(
                          video: items[index],
                          hub: hub,
                          onTap: () => hub.openVideo(context, items[index]),
                        ),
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
                      : error != null
                          ? TextButton.icon(
                              onPressed: () => unawaited(_load(reset: false)),
                              icon: const Icon(Icons.refresh, size: 16),
                              label: Text(tr('加载失败，点击重试')),
                            )
                          : !hasMore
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

/// 首屏加载时的占位卡片，尺寸与 [VideoGridCard] 一致。
class _VideoCardSkeleton extends StatelessWidget {
  const _VideoCardSkeleton();

  @override
  Widget build(BuildContext context) {
    final fill = Theme.of(context).colorScheme.surfaceContainerHigh;
    Widget bar(double widthFactor) => FractionallySizedBox(
          widthFactor: widthFactor,
          child: Container(
            height: 12,
            decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(4)),
          ),
        );
    return ExcludeSemantics(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 16 / 9,
            child: Container(
              decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(NekoRadius.card)),
            ),
          ),
          const SizedBox(height: 10),
          bar(0.92),
          const SizedBox(height: 8),
          bar(0.55),
        ],
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  const _SearchField({
    required this.controller,
    required this.onSubmitted,
    required this.onClear,
    this.readOnly = false,
    this.onTap,
  });

  final TextEditingController controller;
  final ValueChanged<String> onSubmitted;
  final VoidCallback onClear;
  final bool readOnly;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 38,
      child: TextField(
        controller: controller,
        readOnly: readOnly,
        onTap: onTap,
        textInputAction: TextInputAction.search,
        onSubmitted: onSubmitted,
        style: Theme.of(context).textTheme.bodyMedium,
        decoration: InputDecoration(
          hintText: tr('搜索视频、UP 主，或直接粘贴 BV 号'),
          hintStyle: TextStyle(color: colors.onSurfaceVariant.withValues(alpha: 0.8), fontSize: 13),
          prefixIcon: const Icon(Icons.search, size: 18),
          suffixIcon: controller.text.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.close, size: 16),
                  onPressed: onClear,
                  tooltip: tr('清除'),
                ),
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

/// 视频页骨架状态：还没加载时给个占位，避免首帧闪白。
class VideoPagePlaceholder extends StatelessWidget {
  const VideoPagePlaceholder({super.key});

  @override
  Widget build(BuildContext context) => Container(color: NekoPalette.of(context).canvas);
}
