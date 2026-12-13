import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../i18n/tr.dart';
import '../../data/account_store.dart';
import '../../diagnostics/crash_log.dart';
import '../../diagnostics/mpv_logging.dart';
import '../../playback/desktop_video_controller.dart';
import '../../video/bili_client.dart';
import '../../video/bili_playback.dart';
import '../../video/video_settings.dart';
import '../cloud_files_page.dart';
import '../neko_theme.dart';
import '../widgets/page_layout.dart';
import '../widgets/horizontal_shelf.dart';
import 'danmaku_overlay.dart';
import 'video_profile_page.dart';
import 'video_fullscreen.dart';
import 'video_search_page.dart';
import 'video_widgets.dart';

/// 视频模块首页：搜索 + 推荐/热门/关注 + 双列封面墙。
class VideoPage extends StatefulWidget {
  const VideoPage({
    super.key,
    this.store,
    this.onPauseMusic,
    this.accounts,
  });

  final VideoSettingsStore? store;
  final VoidCallback? onPauseMusic;
  final AccountStore? accounts;

  @override
  State<VideoPage> createState() => _VideoPageState();
}

class _VideoPageState extends State<VideoPage> {
  final client = BiliClient();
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
    final injected = widget.store;
    if (injected != null) {
      store = injected;
    } else {
      unawaited(VideoSettingsStore.open().then((value) {
        if (mounted) setState(() => store = value);
      }));
    }
    BiliSession.instance.load().then((_) {
      if (!mounted) return;
      setState(() => account = BiliSession.instance.account);
      // 本机保存的登录态可能早已过期，向服务端确认一次；失效时会如实退出登录
      if (account.isLogin) unawaited(client.refreshAccount());
    });
    accountSub = BiliSession.instance.changes.listen((next) {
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
    if (!scrollController.hasClients || loading || !hasMore || error != null) return;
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
    } catch (failure) {
      if (!mounted || generation != _generation) return;
      setState(() {
        loading = false;
        error = failure.toString();
      });
    }
  }

  void _submit(String value) {
    keyword = value.trim();
    scrollController.jumpTo(0);
    unawaited(_load(reset: true));
  }

  void _openVideo(BiliVideo video) {
    widget.onPauseMusic?.call();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoPlayerPage(
          video: video,
          client: client,
          store: store!,
        ),
      ),
    );
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoSearchPage(
          client: client,
          onOpenVideo: _openVideo,
          initialQuery: keyword,
        ),
      ),
    ).then((_) {
      if (mounted) setState(() {});
    });
  }

  void _openProfile() {
    widget.onPauseMusic?.call();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => VideoProfilePage(
          client: client,
          store: store!,
          onOpenVideo: _openVideo,
          onOpenCloud: widget.accounts == null
              ? null
              : () {
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => CloudFilesPage(accounts: widget.accounts!),
                    ),
                  );
                },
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
                  onTap: _openProfile,
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 15,
                        backgroundColor: colors.surfaceContainerHigh,
                        foregroundImage: account.face.isEmpty ? null : NetworkImage(account.face),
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

  /// 每列目标宽度约 240：窄窗口 2 列，宽屏自动加列。
  SliverGridDelegate _gridDelegate(BuildContext context, double width) {
    final columns = (width / 240).floor().clamp(2, 8);
    final cardWidth = (width - NekoSpace.lg * (columns - 1)) / columns;
    // 行高 = 封面 + 两行标题 + 一行副标题。按宽高比硬算的话窄卡片放不下文字，会被裁掉
    final textHeight = MediaQuery.textScalerOf(context).scale(56) + 16;
    return SliverGridDelegateWithFixedCrossAxisCount(
      crossAxisCount: columns,
      mainAxisSpacing: NekoSpace.lg,
      crossAxisSpacing: NekoSpace.lg,
      mainAxisExtent: cardWidth * 9 / 16 + textHeight,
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
        title: tr('加载失败：') + error!,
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
    final watch = store?.watchHistory ?? const <WatchEntry>[];
    return CustomScrollView(
      controller: scrollController,
      slivers: [
        if (watch.isNotEmpty && keyword.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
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
                        final video = BiliVideo(
                          bvid: entry.bvid,
                          aid: 0,
                          title: entry.title,
                          cover: entry.cover,
                          upName: entry.upName,
                          upFace: '',
                          durationSec: entry.durationSec,
                          views: 0,
                          danmakuCount: 0,
                          pubdate: 0,
                        );
                        return VideoRailCard(
                          video: video,
                          progress: entry.progress,
                          onTap: () => _openVideo(video),
                        );
                      },
                  ),
                  const SizedBox(height: NekoSpace.md),
                  VideoSectionHeader(title: tr('为你推荐')),
                ],
              ),
            ),
          ),
        SliverPadding(
          padding: EdgeInsets.fromLTRB(gutter, NekoSpace.sm, gutter, NekoSpace.lg),
          sliver: SliverLayoutBuilder(
            builder: (context, constraints) => SliverGrid(
              gridDelegate: _gridDelegate(context, constraints.crossAxisExtent),
              delegate: firstLoad
                  // 首屏用占位卡片代替转圈，内容出来时版面不跳动
                  ? SliverChildBuilderDelegate((context, index) => const _VideoCardSkeleton(), childCount: 12)
                  : SliverChildBuilderDelegate(
                      (context, index) => _VideoCard(item: items[index], onTap: () => _openVideo(items[index])),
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
    );
  }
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

/// 首屏加载时的占位卡片，尺寸与 [_VideoCard] 一致。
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

class _ActionButton extends StatelessWidget {
  const _ActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final color = active ? colors.primary : colors.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(right: NekoSpace.sm),
      child: InkWell(
        borderRadius: BorderRadius.circular(NekoRadius.control),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(icon, size: 19, color: color),
              const SizedBox(width: 6),
              Text(label, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: color)),
            ],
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

class _VideoCard extends StatefulWidget {
  const _VideoCard({required this.item, required this.onTap});

  final BiliVideo item;
  final VoidCallback onTap;

  @override
  State<_VideoCard> createState() => _VideoCardState();
}

class _VideoCardState extends State<_VideoCard> {
  bool hovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final item = widget.item;
    // 关注动态和历史记录里没有播放量，显示「0 播放」是错的，干脆不显示
    final meta = [
      if (item.upName.isNotEmpty) item.upName,
      if (item.views > 0) '${formatCount(item.views)} ${tr('播放')}',
    ].join(' · ');
    return Semantics(
      button: true,
      label: item.title,
      child: InkWell(
        borderRadius: BorderRadius.circular(NekoRadius.card),
        onTap: widget.onTap,
        onHover: (value) => setState(() => hovered = value),
        onFocusChange: (value) => setState(() => hovered = value),
        hoverColor: Colors.transparent,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 16 / 9,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(NekoRadius.card),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedScale(
                      scale: hovered ? 1.04 : 1,
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOut,
                      child: _CoverImage(url: item.cover),
                    ),
                    AnimatedOpacity(
                      opacity: hovered ? 1 : 0,
                      duration: const Duration(milliseconds: 140),
                      child: Container(
                        color: Colors.black.withValues(alpha: 0.28),
                        alignment: Alignment.center,
                        child: const Icon(Icons.play_circle_fill, color: Colors.white, size: 44),
                      ),
                    ),
                    if (item.durationSec > 0)
                      Positioned(
                        right: 6,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.72),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            formatDuration(item.durationSec),
                            style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                fontWeight: FontWeight.w600,
                height: 1.35,
                color: hovered ? colors.primary : colors.onSurface,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              meta,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _CoverImage extends StatelessWidget {
  const _CoverImage({required this.url});

  final String url;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (url.isEmpty) {
      return Container(color: colors.surfaceContainerHigh);
    }
    return Image.network(
      url,
      fit: BoxFit.cover,
      headers: const {
        'Referer': 'https://www.bilibili.com/',
        'User-Agent': 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) Chrome/124.0.0.0 Safari/537.36',
      },
      errorBuilder: (_, _, _) => Container(
        color: colors.surfaceContainerHigh,
        child: Icon(Icons.movie_outlined, color: colors.onSurfaceVariant.withValues(alpha: 0.6)),
      ),
      loadingBuilder: (context, child, progress) =>
          progress == null ? child : Container(color: colors.surfaceContainerHigh),
    );
  }
}

/// 播放页：左播放器 + 右相关推荐，弹幕叠在画面上。
class VideoPlayerPage extends StatefulWidget {
  const VideoPlayerPage({
    super.key,
    required this.video,
    required this.client,
    required this.store,
  });

  final BiliVideo video;
  final BiliClient client;
  final VideoSettingsStore store;

  @override
  State<VideoPlayerPage> createState() => _VideoPlayerPageState();
}

class _VideoPlayerPageState extends State<VideoPlayerPage> {
  late final Player player;
  late final VideoController videoController;
  final focusNode = FocusNode();
  final subscriptions = <StreamSubscription<dynamic>>[];

  BiliDetail? detail;
  List<BiliDanmaku> danmaku = const [];
  List<BiliVideo> related = const [];
  String? error;
  bool loading = true;
  bool fullscreen = false;
  bool showControls = true;
  bool playing = false;
  Duration position = Duration.zero;
  /// 播放进度每帧都会变。只让弹幕层和进度条跟着它重建，而不是每帧 setState 整个页面
  /// （那样简介、评论、推荐列表每帧都要重新布局和绘制）。
  final positionTick = ValueNotifier<Duration>(Duration.zero);
  /// 拖动进度条时的预览位置；松手才真正 seek，避免拖动过程中连续触发几十次跳转。
  double? dragValue;
  Duration duration = Duration.zero;
  DateTime lastHide = DateTime.now();
  Timer? autosave;
  Timer? hideTimer;

  // 互动状态
  bool liked = false;
  bool favored = false;
  bool following = false;
  int coins = 0;
  bool actionBusy = false;
  BiliPlaySource? source;

  // 当前实际交给播放器的视频/音频地址（换过备用 CDN 后与 source 的主地址不同）
  String _activeVideoUrl = '';
  String _activeAudioUrl = '';
  /// 每次换源（首次打开、切清晰度）加一，用来丢弃过期的异步结果。
  int _openGeneration = 0;
  /// 本次播放源是否已经换过备用地址：只换一轮，地址都失效时不会来回重试。
  bool _backupTried = false;
  bool _switchingBackup = false;
  /// 新打开的文件是否已经加载出时长；换备用地址时据此决定从哪里续播。
  bool _streamLoaded = false;
  Duration? _openStart;
  bool _openPlay = true;
  final danmakuFocus = FocusNode();
  int likeCount = 0;
  int coinCount = 0;
  int favCount = 0;
  int replyCount = 0;
  String tab = 'desc';
  List<BiliComment> comments = const [];
  bool commentsLoading = false;
  bool commentsEnd = false;
  int commentNext = 0;
  final danmakuInput = TextEditingController();
  bool sendingDanmaku = false;

  VideoSettings get settings => widget.store.settings;

  @override
  void initState() {
    super.initState();
    player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 32 * 1024 * 1024,
        logLevel: mpvLogConfigurationLevel,
      ),
    );
    videoController = createDesktopVideoController(
      player,
      onOutputError: () {
        if (mounted) {
          setState(() => error = tr('视频解码失败，请检查视频地址与播放依赖。'));
        }
      },
    );
    subscriptions.add(attachMpvLog(player, 'mpv-video'));
    subscriptions.add(player.stream.position.listen((value) {
      position = value;
      positionTick.value = value;
    }));
    subscriptions.add(player.stream.duration.listen((value) {
      if (value > Duration.zero) _streamLoaded = true;
      if (mounted) setState(() => duration = value);
    }));
    subscriptions.add(player.stream.playing.listen((value) {
      if (!mounted) return;
      setState(() => playing = value);
      _revealControls();
    }));
    subscriptions.add(player.stream.error.listen((message) {
      if (!mounted || _tryBackupStreams(message)) return;
      setState(() => error = message);
    }));
    autosave = Timer.periodic(const Duration(seconds: 5), (_) {
      final d = detail;
      // 时长还是 0 说明尚未真正开始播放，这时落盘会用 0 覆盖掉上次的进度
      if (d == null || !settings.rememberPosition || duration == Duration.zero) return;
      widget.store.recordWatch(
        bvid: d.video.bvid,
        title: d.video.title,
        cover: d.video.cover,
        upName: d.video.upName,
        durationSec: d.video.durationSec > 0 ? d.video.durationSec : duration.inSeconds,
        positionMs: position.inMilliseconds,
      );
    });
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    autosave?.cancel();
    hideTimer?.cancel();
    // 全屏中离开播放页（返回、切换分区）时恢复窗口。dispose 时界面树是锁定的，
    // 不能直接通知外壳重建，放到当前帧之后再做。
    if (fullscreen) scheduleMicrotask(() => unawaited(setVideoFullscreen(false)));
    positionTick.dispose();
    for (final sub in subscriptions) {
      unawaited(sub.cancel());
    }
    focusNode.dispose();
    danmakuFocus.dispose();
    danmakuInput.dispose();
    unawaited(player.dispose());
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      await videoController.platform.future;
    } catch (failure) {
      CrashLog.error('mpv-video', 'Could not initialize video output', error: failure);
      if (mounted) {
        setState(() {
          loading = false;
          error = tr('视频解码失败，请检查视频地址与播放依赖。');
        });
      }
      return;
    }
    if (!mounted) return;
    try {
      final loaded = await widget.client.detail(widget.video.bvid);
      if (!mounted) return;
      setState(() {
        detail = loaded;
        loading = false;
        likeCount = loaded.likeCount;
        coinCount = loaded.coinCount;
        favCount = loaded.favCount;
        replyCount = loaded.replyCount;
      });
      unawaited(_loadFollowState(loaded.ownerMid));
      unawaited(_loadRelation(loaded.video.aid));
      unawaited(widget.client.related(widget.video.bvid).then((list) {
        if (mounted) setState(() => related = list.where((v) => v.bvid != widget.video.bvid).take(12).toList());
      }));
      // 续播位置要在开播前读出来：开播后自动保存会先写进一个 0
      final resume = settings.rememberPosition ? widget.store.positionOf(widget.video.bvid) : 0;
      final playSource = await widget.client.playUrl(
        widget.video.bvid,
        loaded.cid,
        qn: settings.quality,
      );
      if (!mounted) return;
      setState(() => source = playSource);
      await _openSource(
        playSource,
        // 起播位置交给播放器，而不是 open 之后立刻 seek（那时文件还没加载完，会被丢掉）
        start: resume > 3000 ? Duration(milliseconds: resume) : null,
        play: true,
      );
      await player.setRate(settings.rate);
      unawaited(_logDecoder());
      final list = await widget.client.allDanmaku(
        loaded.cid,
        loaded.video.aid,
        loaded.video.durationSec,
      );
      if (mounted) setState(() => danmaku = list);
    } catch (failure) {
      if (mounted) {
        setState(() {
          loading = false;
          error = failure.toString();
        });
      }
    }
  }

  /// 打开一个新的播放源（首次进入、切清晰度）。CDN 请求头和外挂音轨见 [openBiliStreams]。
  Future<void> _openSource(BiliPlaySource next, {Duration? start, required bool play}) async {
    _openGeneration++;
    _backupTried = false;
    _switchingBackup = false;
    _openStart = start;
    _openPlay = play;
    CrashLog.info(
      'mpv-video',
      'bili source qn=${next.quality} dash=${next.dash} codec=${next.codecId} '
          'audio=${next.audioId} backups=${next.videoUrls.length - 1}/${next.audioUrls.isEmpty ? 0 : next.audioUrls.length - 1}',
    );
    await _openStreams(next.url, next.audioUrl, start: start, play: play);
  }

  Future<void> _openStreams(String videoUrl, String audioUrl, {Duration? start, required bool play}) {
    _activeVideoUrl = videoUrl;
    _activeAudioUrl = audioUrl;
    _streamLoaded = false;
    return openBiliStreams(player, videoUrl: videoUrl, audioUrl: audioUrl, start: start, play: play);
  }

  /// 播放器报错时先试 `backup_url`。返回 true 表示这条错误已经接手处理，不用显示。
  ///
  /// 每个播放源只换一轮：探测出能用的视频/音频地址后从当前位置重新打开；
  /// 探测下来还是原来的地址（说明不是 CDN 的问题）或都不通，就照常显示错误。
  bool _tryBackupStreams(String message) {
    // 正在换地址：这期间的报错属于上一次尝试（视频和外挂音轨各报一次），不用管
    if (_switchingBackup) return true;
    final current = source;
    if (current == null || _backupTried || !current.hasBackups) return false;
    _backupTried = true;
    _switchingBackup = true;
    unawaited(_switchToBackups(current, message));
    return true;
  }

  Future<void> _switchToBackups(BiliPlaySource current, String message) async {
    final generation = _openGeneration;
    final resumeAt = _streamLoaded && position > Duration.zero ? position : _openStart;
    final resumePlay = _streamLoaded ? playing : _openPlay;
    try {
      final video = await firstReachableUrl(current.videoUrls, probeBiliStream);
      final audio = current.audioUrls.isEmpty ? '' : await firstReachableUrl(current.audioUrls, probeBiliStream);
      if (!mounted || generation != _openGeneration) return;
      if (video == null || audio == null || (video == _activeVideoUrl && audio == _activeAudioUrl)) {
        setState(() => error = message);
        return;
      }
      CrashLog.warn('mpv-video', 'bili CDN stream failed, switching to a backup URL');
      await _openStreams(video, audio, start: resumeAt, play: resumePlay);
    } catch (_) {
      if (mounted && generation == _openGeneration) setState(() => error = message);
    } finally {
      _switchingBackup = false;
    }
  }

  void _toggleFullscreen() {
    setState(() => fullscreen = !fullscreen);
    unawaited(setVideoFullscreen(fullscreen));
    _revealControls();
    // 外壳换了布局，把键盘焦点拿回来，空格、方向键和 Esc 才能继续用
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !danmakuFocus.hasFocus) focusNode.requestFocus();
    });
  }

  /// 窗口够宽时右侧单独放一栏相关推荐。
  bool _wideLayout(BuildContext context) => MediaQuery.sizeOf(context).width >= 1100;

  /// 显示控制栏；播放中 3 秒没有鼠标操作就自动隐藏（暂停时一直显示）。
  void _revealControls() {
    hideTimer?.cancel();
    if (!showControls && mounted) setState(() => showControls = true);
    if (!playing) return;
    hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && playing && dragValue == null) setState(() => showControls = false);
    });
  }

  /// 记录实际生效的解码方式，排查「卡顿 / 黑屏」时看日志就能知道走的是哪条路径。
  Future<void> _logDecoder() async {
    final native = player.platform;
    if (native is! NativePlayer) return;
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    try {
      final hwdec = await native.getProperty('hwdec-current');
      CrashLog.info('mpv-video', 'hwdec-current=$hwdec compat=${videoOutputCompat.value}');
    } catch (_) {
      // 只是诊断信息
    }
  }

  Future<void> _loadRelation(int aid) async {
    try {
      final relation = await widget.client.relation(aid);
      if (!mounted) return;
      setState(() {
        liked = relation.liked;
        favored = relation.favorited;
        coins = relation.coins;
      });
    } catch (_) {
      // 取不到已点赞/已收藏状态不影响观看，按未操作显示
    }
  }

  /// 把互动失败翻译成用户能据此行动的话，而不是一律「请先登录」。
  String _actionError(String action, Object failure) {
    if (failure is BiliException) {
      if (failure.code == BiliException.noCsrf) {
        return tr('当前登录信息缺少 bili_jct，无法{action}。请改用扫码登录，或重新导入完整 Cookie', {'action': action});
      }
      if (failure.needsLogin) {
        return BiliSession.instance.account.isLogin
            ? tr('登录状态已失效，请重新登录 B 站账号')
            : tr('{action}失败，请先登录 B 站账号', {'action': action});
      }
      if (failure.message.isNotEmpty) {
        return tr('{action}失败：{reason}', {'action': action, 'reason': failure.message});
      }
    }
    return tr('{action}失败，请检查网络后重试', {'action': action});
  }

  /// 点赞/投币/收藏/关注共用：进行中不重复提交，失败时说出真实原因，未登录时直接给登录入口。
  Future<void> _interact(String action, Future<void> Function() run) async {
    if (actionBusy) return;
    setState(() => actionBusy = true);
    try {
      await run();
    } catch (failure) {
      if (!mounted) return;
      final needsLogin = failure is BiliException &&
          (failure.needsLogin || failure.code == BiliException.noCsrf);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(_actionError(action, failure)),
          action: needsLogin
              ? SnackBarAction(
                  label: tr('登录'),
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (_) => BiliLoginDialog(client: widget.client),
                  ),
                )
              : null,
        ),
      );
    } finally {
      if (mounted) setState(() => actionBusy = false);
    }
  }

  Future<void> _loadFollowState(int mid) async {
    if (mid <= 0) return;
    final value = await widget.client.isFollowing(mid);
    if (mounted) setState(() => following = value);
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _toggleLike() async {
    final d = detail;
    if (d == null) return;
    final next = !liked;
    await _interact(tr('点赞'), () async {
      await widget.client.like(d.video.aid, liked: next);
      if (!mounted) return;
      setState(() {
        liked = next;
        likeCount += next ? 1 : -1;
        if (likeCount < 0) likeCount = 0;
      });
    });
  }

  Future<void> _addCoin() async {
    final d = detail;
    if (d == null) return;
    if (coins >= 2) {
      _toast(tr('这个视频已经投满 2 个币了'));
      return;
    }
    await _interact(tr('投币'), () async {
      await widget.client.coin(d.video.aid, 1);
      if (!mounted) return;
      setState(() {
        coins += 1;
        coinCount += 1;
      });
      _toast(tr('投币成功'));
    });
  }

  Future<void> _toggleFavorite() async {
    final d = detail;
    if (d == null) return;
    final next = !favored;
    await _interact(tr('收藏'), () async {
      await widget.client.favorite(d.video.aid, fav: next);
      if (!mounted) return;
      setState(() {
        favored = next;
        favCount += next ? 1 : -1;
        if (favCount < 0) favCount = 0;
      });
      _toast(next ? tr('已收藏到默认收藏夹') : tr('已取消收藏'));
    });
  }

  Future<void> _toggleFollow() async {
    final d = detail;
    if (d == null || d.ownerMid <= 0) return;
    final next = !following;
    await _interact(tr('关注'), () async {
      await widget.client.follow(d.ownerMid, follow: next);
      if (mounted) setState(() => following = next);
    });
  }

  Future<void> _loadComments() async {
    final d = detail;
    if (d == null || commentsLoading || commentsEnd) return;
    setState(() => commentsLoading = true);
    try {
      final page = await widget.client.comments(d.video.aid, next: commentNext);
      if (!mounted) return;
      setState(() {
        comments = [...comments, ...page.items];
        commentNext = page.next;
        commentsEnd = page.isEnd || page.items.isEmpty;
        commentsLoading = false;
      });
    } catch (failure) {
      if (!mounted) return;
      setState(() => commentsLoading = false);
      _toast(tr('评论加载失败'));
    }
  }

  Future<void> _sendDanmaku() async {
    final d = detail;
    final text = danmakuInput.text.trim();
    if (d == null || text.isEmpty || sendingDanmaku) return;
    final atMs = position.inMilliseconds;
    setState(() => sendingDanmaku = true);
    try {
      await widget.client.postDanmaku(
        cid: d.cid,
        aid: d.video.aid,
        content: text,
        progressMs: atMs,
      );
      if (!mounted) return;
      danmakuInput.clear();
      setState(() {
        // 弹幕轨道分配假定列表按时间升序，直接追加到末尾的话自己发的那条通常显示不出来
        danmaku = [
          ...danmaku,
          BiliDanmaku(
            progressMs: atMs,
            mode: 1,
            fontSize: 25,
            color: 16777215,
            content: text,
          ),
        ]..sort((a, b) => a.progressMs.compareTo(b.progressMs));
      });
      _toast(tr('弹幕已发送'));
    } catch (failure) {
      if (mounted) _toast(_actionError(tr('发送弹幕'), failure));
    } finally {
      // 无论成败都要复位，否则一次异常就会让「发送」按钮永久不可用
      if (mounted) setState(() => sendingDanmaku = false);
    }
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // 正在输入弹幕时，空格、D、F 和方向键是文字和光标，不是播放器快捷键
    if (danmakuFocus.hasFocus) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space) {
      player.playOrPause();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      unawaited(player.seek(position + const Duration(seconds: 10)));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      unawaited(player.seek(position - const Duration(seconds: 10)));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      _toggleFullscreen();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyD) {
      _updateDanmaku(settings.danmaku.copyWith(enabled: !settings.danmaku.enabled));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && fullscreen) {
      _toggleFullscreen();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _updateDanmaku(DanmakuSettings next) {
    widget.store.updateSettings(settings.copyWith(danmaku: next));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        focusNode: focusNode,
        autofocus: true,
        onKeyEvent: _onKey,
        child: SafeArea(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: LayoutBuilder(
                  builder: (context, box) => Column(
                  children: [
                    SizedBox(
                      // 非全屏时画面按 16:9 撑满宽度，但至少给简介区留 200 像素
                      height: fullscreen
                          ? box.maxHeight
                          : math.max(math.min(box.maxWidth * 9 / 16, box.maxHeight - 200), math.min(240.0, box.maxHeight)),
                      child: MouseRegion(
                        cursor: showControls ? MouseCursor.defer : SystemMouseCursors.none,
                        onHover: (_) => _revealControls(),
                        child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        // 单击暂停/播放、双击全屏，和主流播放器一致
                        onTap: () {
                          player.playOrPause();
                          _revealControls();
                        },
                        onDoubleTap: _toggleFullscreen,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Video(
                              controller: videoController,
                              fit: BoxFit.contain,
                              controls: (_) => const SizedBox.shrink(),
                            ),
                            RepaintBoundary(
                              child: ValueListenableBuilder<Duration>(
                                valueListenable: positionTick,
                                builder: (context, value, _) => DanmakuOverlay(
                                  items: danmaku,
                                  settings: settings.danmaku,
                                  position: value,
                                  duration: duration,
                                ),
                              ),
                            ),
                            if (loading)
                              const Center(child: CircularProgressIndicator(color: Colors.white70)),
                            if (error != null)
                              Center(
                                child: Padding(
                                  padding: const EdgeInsets.all(NekoSpace.xl),
                                  child: Text(
                                    tr('播放失败：') + error!,
                                    style: const TextStyle(color: Colors.white70),
                                    textAlign: TextAlign.center,
                                  ),
                                ),
                              ),
                            _buildChrome(context),
                            Positioned(
                              left: 0,
                              right: 0,
                              top: 0,
                              child: IgnorePointer(
                                ignoring: !showControls,
                                child: AnimatedOpacity(
                                  opacity: showControls ? 1 : 0,
                                  duration: const Duration(milliseconds: 180),
                                  child: Container(
                                    padding: const EdgeInsets.fromLTRB(NekoSpace.sm, NekoSpace.sm, NekoSpace.lg, NekoSpace.xl),
                                    decoration: const BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topCenter,
                                        end: Alignment.bottomCenter,
                                        colors: [Color(0x99000000), Color(0x00000000)],
                                      ),
                                    ),
                                    child: Row(
                                      children: [
                                        IconButton(
                                          // 全屏时「返回」先退出全屏，而不是直接离开播放页
                                          onPressed: fullscreen ? _toggleFullscreen : () => Navigator.of(context).maybePop(),
                                          icon: const Icon(Icons.arrow_back, color: Colors.white),
                                          tooltip: fullscreen ? tr('退出全屏') : tr('返回'),
                                        ),
                                        const SizedBox(width: NekoSpace.xs),
                                        Expanded(
                                          child: Text(
                                            widget.video.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      ),
                    ),
                    if (!fullscreen) Expanded(child: _buildInfoPanel(context, colors)),
                  ],
                  ),
                ),
              ),
              if (!fullscreen && _wideLayout(context))
                Container(
                  width: 340,
                  color: NekoPalette.of(context).canvas,
                  child: _buildRelated(context),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildChrome(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !showControls,
        child: AnimatedOpacity(
        opacity: showControls ? 1 : 0,
        duration: const Duration(milliseconds: 180),
        child: RepaintBoundary(
        child: Container(
        padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.xl, NekoSpace.lg, NekoSpace.sm),
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0x00000000), Color(0xCC000000)],
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SliderTheme(
              data: SliderTheme.of(context).copyWith(trackHeight: 3, thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6)),
              child: ValueListenableBuilder<Duration>(
                valueListenable: positionTick,
                builder: (context, value, _) => Slider(
                  value: dragValue ??
                      (duration.inMilliseconds == 0
                          ? 0.0
                          : (value.inMilliseconds / duration.inMilliseconds).clamp(0.0, 1.0).toDouble()),
                  onChangeStart: (v) {
                    hideTimer?.cancel();
                    setState(() => dragValue = v);
                  },
                  onChanged: (v) => setState(() => dragValue = v),
                  onChangeEnd: (v) {
                    setState(() => dragValue = null);
                    unawaited(player.seek(Duration(milliseconds: (duration.inMilliseconds * v).round())));
                    _revealControls();
                  },
                ),
              ),
            ),
            Row(
              children: [
                IconButton(
                  onPressed: player.playOrPause,
                  icon: Icon(playing ? Icons.pause : Icons.play_arrow, color: Colors.white),
                  tooltip: playing ? tr('暂停') : tr('播放'),
                ),
                ValueListenableBuilder<Duration>(
                  valueListenable: positionTick,
                  builder: (context, value, _) {
                    final shown = dragValue == null
                        ? value
                        : Duration(milliseconds: (duration.inMilliseconds * dragValue!).round());
                    return Text(
                      '${formatDuration(shown.inSeconds)} / ${formatDuration(duration.inSeconds)}',
                      style: const TextStyle(color: Colors.white70, fontSize: 12, fontFeatures: [FontFeature.tabularFigures()]),
                    );
                  },
                ),
                const Spacer(),
                _PillButton(
                  label: settings.danmaku.enabled ? tr('弹幕开') : tr('弹幕关'),
                  active: settings.danmaku.enabled,
                  onTap: () => _updateDanmaku(settings.danmaku.copyWith(enabled: !settings.danmaku.enabled)),
                ),
                const SizedBox(width: 8),
                _PillButton(
                  label: qualityLabel(source?.quality ?? settings.quality),
                  onTap: () => _pickQuality(context),
                ),
                const SizedBox(width: 8),
                _PillButton(
                  label: '${settings.rate}x',
                  onTap: () {
                    const rates = [0.75, 1.0, 1.25, 1.5, 2.0];
                    final index = rates.indexOf(settings.rate);
                    final next = rates[(index + 1) % rates.length];
                    widget.store.updateSettings(settings.copyWith(rate: next));
                    unawaited(player.setRate(next));
                    setState(() {});
                  },
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: () => _openDanmakuSettings(context),
                  icon: const Icon(Icons.tune, color: Colors.white, size: 20),
                  tooltip: tr('弹幕设置'),
                ),
                IconButton(
                  onPressed: _toggleFullscreen,
                  icon: Icon(fullscreen ? Icons.fullscreen_exit : Icons.fullscreen, color: Colors.white),
                  tooltip: fullscreen ? tr('退出全屏') : tr('全屏'),
                ),
              ],
            ),
          ],
        ),
      ),
        ),
        ),
      ),
    );
  }

  Widget _buildInfoPanel(BuildContext context, ColorScheme colors) {
    final d = detail;
    final text = Theme.of(context).textTheme;
    return Container(
      color: NekoPalette.of(context).canvas,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(NekoSpace.xl, NekoSpace.lg, NekoSpace.xl, NekoSpace.md),
        children: [
          Text(
            d?.video.title ?? widget.video.title,
            style: text.titleLarge?.copyWith(fontWeight: FontWeight.w600, height: 1.32),
          ),
          const SizedBox(height: NekoSpace.sm),
          Text(
            '${formatCount(d?.video.views ?? widget.video.views)} ${tr('播放')} · '
            '${formatCount(d?.video.danmakuCount ?? widget.video.danmakuCount)} ${tr('弹幕')} · '
            '${d?.tname ?? ''}',
            style: text.labelMedium?.copyWith(color: colors.onSurfaceVariant),
          ),
          const SizedBox(height: NekoSpace.md),
          _buildActions(context, colors, d),
          const SizedBox(height: NekoSpace.md),
          if (d != null) _buildUploaderRow(context, colors, d),
          const SizedBox(height: NekoSpace.md),
          _buildTabs(context, colors, d),
          const SizedBox(height: NekoSpace.sm),
          if (tab == 'desc') _buildDescription(context, colors, d),
          if (tab == 'comments') _buildComments(context, colors),
          if (tab == 'related' && !_wideLayout(context))
            for (final item in related) _buildRelatedItem(context, item),
          if (tab == 'related' && _wideLayout(context)) _buildDescription(context, colors, d),
        ],
      ),
    );
  }

  Widget _buildActions(BuildContext context, ColorScheme colors, BiliDetail? d) {
    return Wrap(
      spacing: 2,
      runSpacing: 2,
      children: [
        _ActionButton(
          icon: liked ? Icons.favorite : Icons.favorite_border,
          label: formatCount(likeCount),
          active: liked,
          onTap: _toggleLike,
        ),
        _ActionButton(
          icon: coins > 0 ? Icons.monetization_on : Icons.monetization_on_outlined,
          label: formatCount(coinCount),
          active: coins > 0,
          onTap: _addCoin,
        ),
        _ActionButton(
          icon: favored ? Icons.star : Icons.star_border,
          label: formatCount(favCount),
          active: favored,
          onTap: _toggleFavorite,
        ),
        _ActionButton(
          icon: Icons.share_outlined,
          label: tr('分享'),
          onTap: () async {
            final bvid = d?.video.bvid ?? widget.video.bvid;
            await Clipboard.setData(ClipboardData(text: 'https://www.bilibili.com/video/$bvid'));
            _toast(tr('链接已复制'));
          },
        ),
      ],
    );
  }

  Widget _buildUploaderRow(BuildContext context, ColorScheme colors, BiliDetail d) {
    return Row(
      children: [
        CircleAvatar(
          radius: 20,
          backgroundColor: colors.surfaceContainerHigh,
          foregroundImage: d.ownerFace.isEmpty ? null : NetworkImage(d.ownerFace),
          child: const Icon(Icons.person_outline, size: 18),
        ),
        const SizedBox(width: NekoSpace.md),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(d.video.upName, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 2),
              Text(
                tr('UP 主 · 关注获取更新'),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        FilledButton.tonal(
          onPressed: _toggleFollow,
          child: Text(following ? tr('已关注') : tr('关注')),
        ),
      ],
    );
  }

  Widget _buildTabs(BuildContext context, ColorScheme colors, BiliDetail? d) {
    final tabs = {
      'desc': tr('简介'),
      'comments': '${tr('评论')} ${formatCount(replyCount)}',
      // 窄窗口不显示右侧推荐栏，把推荐放进标签页里
      if (!_wideLayout(context)) 'related': tr('相关推荐'),
    };
    return Row(
      children: [
        for (final entry in tabs.entries)
          Padding(
            padding: const EdgeInsets.only(right: NekoSpace.lg),
            child: InkWell(
              onTap: () {
                setState(() => tab = entry.key);
                if (entry.key == 'comments' && comments.isEmpty) unawaited(_loadComments());
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(
                  children: [
                    Text(
                      entry.value,
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        fontWeight: tab == entry.key ? FontWeight.w600 : FontWeight.w400,
                        color: tab == entry.key ? colors.onSurface : colors.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Container(
                      height: 2,
                      width: 22,
                      color: tab == entry.key ? colors.primary : Colors.transparent,
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildDescription(BuildContext context, ColorScheme colors, BiliDetail? d) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if ((d?.desc ?? '').isNotEmpty)
          Text(d?.desc ?? '', style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors.onSurfaceVariant, height: 1.6)),
        const SizedBox(height: NekoSpace.lg),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: danmakuInput,
                focusNode: danmakuFocus,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => unawaited(_sendDanmaku()),
                decoration: InputDecoration(
                  hintText: tr('发个友善的弹幕…'),
                  isDense: true,
                  filled: true,
                  fillColor: colors.surfaceContainerHigh,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(NekoRadius.control),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: sendingDanmaku ? null : () => unawaited(_sendDanmaku()),
              child: Text(tr('发送')),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildComments(BuildContext context, ColorScheme colors) {
    if (commentsLoading && comments.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(NekoSpace.xl),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (comments.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(NekoSpace.xl),
        child: Center(child: Text(tr('还没有评论'), style: TextStyle(color: colors.onSurfaceVariant))),
      );
    }
    return Column(
      children: [
        for (final comment in comments)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: NekoSpace.sm),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: colors.surfaceContainerHigh,
                  foregroundImage: comment.face.isEmpty ? null : NetworkImage(comment.face),
                  child: const Icon(Icons.person_outline, size: 14),
                ),
                const SizedBox(width: NekoSpace.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        comment.uname,
                        style: Theme.of(context).textTheme.labelMedium?.copyWith(color: colors.onSurfaceVariant),
                      ),
                      const SizedBox(height: 3),
                      Text(comment.content, style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.5)),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (!commentsEnd)
          TextButton(
            onPressed: () => unawaited(_loadComments()),
            child: Text(commentsLoading ? tr('加载中…') : tr('加载更多评论')),
          ),
      ],
    );
  }

  Widget _buildRelated(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.lg, NekoSpace.lg, NekoSpace.sm),
          child: Text(tr('相关推荐'), style: Theme.of(context).textTheme.titleSmall),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg),
            itemCount: related.length,
            itemBuilder: (context, index) => _buildRelatedItem(context, related[index]),
          ),
        ),
      ],
    );
  }

  Widget _buildRelatedItem(BuildContext context, BiliVideo item) {
    final colors = Theme.of(context).colorScheme;
    final meta = [
      if (item.upName.isNotEmpty) item.upName,
      if (item.views > 0) '${formatCount(item.views)} ${tr('播放')}',
    ].join(' · ');
    return InkWell(
      borderRadius: BorderRadius.circular(NekoRadius.control),
      onTap: () {
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => VideoPlayerPage(video: item, client: widget.client, store: widget.store),
          ),
        );
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Row(
          children: [
            SizedBox(
              width: 132,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(NekoRadius.cover),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _CoverImage(url: item.cover),
                      if (item.durationSec > 0)
                        Positioned(
                          right: 4,
                          bottom: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: Text(
                              formatDuration(item.durationSec),
                              style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w600),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(height: 1.35, fontWeight: FontWeight.w500),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    meta,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _pickQuality(BuildContext ctx) async {
    final choice = await showDialog<int>(
      context: ctx,
      builder: (context) => SimpleDialog(
        title: Text(tr('选择清晰度')),
        children: [
          // 只列服务端对当前账号真正提供的档位，避免选了 1080P 实际还是 720P
          for (final qn in (source?.acceptQuality.isNotEmpty ?? false) ? source!.acceptQuality : const [80, 64, 32, 16])
            SimpleDialogOption(
              onPressed: () => Navigator.of(context).pop(qn),
              child: Row(
                children: [
                  Expanded(child: Text(source?.labelFor(qn) ?? qualityLabel(qn))),
                  if (qn == source?.quality) Icon(Icons.check, size: 18, color: Theme.of(context).colorScheme.primary),
                ],
              ),
            ),
          if (!BiliSession.instance.account.isLogin)
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
              child: Text(
                tr('登录后可播放 1080P / 4K、发送弹幕，并同步收藏与历史。'),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
    if (choice == null) return;
    widget.store.updateSettings(settings.copyWith(quality: choice));
    setState(() {});
    final d = detail;
    if (d == null) return;
    try {
      // open 会先把进度重置成 0，所以要在它之前记下当前位置，并作为起播位置传进去
      final resumeAt = position;
      final wasPlaying = playing;
      final next = await widget.client.playUrl(widget.video.bvid, d.cid, qn: choice);
      if (!mounted) return;
      setState(() => source = next);
      await _openSource(
        next,
        start: resumeAt > Duration.zero ? resumeAt : null,
        play: wasPlaying,
      );
    } catch (failure) {
      if (ctx.mounted) {
        ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(failure.toString())));
      }
    }
  }

  Future<void> _openDanmakuSettings(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      constraints: const BoxConstraints(maxWidth: 520),
      isScrollControlled: true,
      builder: (context) => _DanmakuSettingsSheet(
        settings: settings.danmaku,
        onChange: (next) => _updateDanmaku(next),
        onReset: () {
          widget.store.resetDanmaku();
          setState(() {});
        },
      ),
    );
  }
}

class _PillButton extends StatelessWidget {
  const _PillButton({required this.label, required this.onTap, this.active = false});

  final String label;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? Colors.white.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.1),
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 12)),
        ),
      ),
    );
  }
}

class _DanmakuSettingsSheet extends StatefulWidget {
  const _DanmakuSettingsSheet({
    required this.settings,
    required this.onChange,
    required this.onReset,
  });

  final DanmakuSettings settings;
  final ValueChanged<DanmakuSettings> onChange;
  final VoidCallback onReset;

  @override
  State<_DanmakuSettingsSheet> createState() => _DanmakuSettingsSheetState();
}

class _DanmakuSettingsSheetState extends State<_DanmakuSettingsSheet> {
  late DanmakuSettings s = widget.settings;

  void _update(DanmakuSettings next) {
    setState(() => s = next);
    widget.onChange(next);
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(NekoSpace.xl, NekoSpace.md, NekoSpace.xl, NekoSpace.lg),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(tr('弹幕设置'), style: Theme.of(context).textTheme.titleMedium),
                const Spacer(),
                TextButton(
                  onPressed: () {
                    widget.onReset();
                    setState(() => s = const DanmakuSettings());
                  },
                  child: Text(tr('恢复默认')),
                ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(tr('显示弹幕')),
              value: s.enabled,
              onChanged: (value) => _update(s.copyWith(enabled: value)),
            ),
            _SliderRow(
              label: tr('不透明度'),
              value: s.opacity,
              min: 0.1,
              max: 1,
              display: '${(s.opacity * 100).round()}%',
              onChanged: (value) => _update(s.copyWith(opacity: value)),
            ),
            _SliderRow(
              label: tr('字号'),
              value: s.fontScale,
              min: 0.6,
              max: 1.8,
              display: '${(s.fontScale * 100).round()}%',
              onChanged: (value) => _update(s.copyWith(fontScale: value)),
            ),
            _SliderRow(
              label: tr('速度'),
              value: s.speed,
              min: 0.5,
              max: 2.5,
              display: '${s.speed.toStringAsFixed(1)}x',
              onChanged: (value) => _update(s.copyWith(speed: value)),
            ),
            _SliderRow(
              label: tr('显示区域'),
              value: s.area,
              min: 0.25,
              max: 1,
              display: '${(s.area * 100).round()}%',
              onChanged: (value) => _update(s.copyWith(area: value)),
            ),
            _SliderRow(
              label: tr('同屏密度'),
              value: s.density.toDouble(),
              min: 30,
              max: 300,
              display: '${s.density}',
              onChanged: (value) => _update(s.copyWith(density: value.round())),
            ),
            _SliderRow(
              label: tr('描边粗细'),
              value: s.strokeWidth,
              min: 0,
              max: 3,
              display: s.strokeWidth.toStringAsFixed(1),
              onChanged: (value) => _update(s.copyWith(strokeWidth: value)),
            ),
            Wrap(
              spacing: NekoSpace.sm,
              children: [
                _Toggle(tr('滚动'), s.showScroll, (v) => _update(s.copyWith(showScroll: v))),
                _Toggle(tr('顶部'), s.showTop, (v) => _update(s.copyWith(showTop: v))),
                _Toggle(tr('底部'), s.showBottom, (v) => _update(s.copyWith(showBottom: v))),
                _Toggle(tr('保留颜色'), s.keepColor, (v) => _update(s.copyWith(keepColor: v))),
                _Toggle(tr('加粗'), s.bold, (v) => _update(s.copyWith(bold: v))),
                _Toggle(tr('阴影'), s.shadow, (v) => _update(s.copyWith(shadow: v))),
              ],
            ),
            const SizedBox(height: NekoSpace.sm),
          ],
        ),
      ),
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.display,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final String display;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        SizedBox(width: 76, child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
        Expanded(
          child: Slider(value: value.clamp(min, max).toDouble(), min: min, max: max, onChanged: onChanged),
        ),
        SizedBox(
          width: 52,
          child: Text(
            display,
            textAlign: TextAlign.right,
            style: Theme.of(context).textTheme.labelSmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ],
    );
  }
}

class _Toggle extends StatelessWidget {
  const _Toggle(this.label, this.selected, this.onChanged);

  final String label;
  final bool selected;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FilterChip(
      label: Text(label),
      selected: selected,
      onSelected: onChanged,
      showCheckmark: false,
      selectedColor: colors.primary.withValues(alpha: 0.2),
      labelStyle: TextStyle(
        fontSize: 12,
        color: selected ? colors.primary : colors.onSurfaceVariant,
      ),
    );
  }
}

/// B 站扫码登录：二维码 + 2 秒轮询 + Cookie 手动导入。
class BiliLoginDialog extends StatefulWidget {
  const BiliLoginDialog({super.key, required this.client});

  final BiliClient client;

  @override
  State<BiliLoginDialog> createState() => _BiliLoginDialogState();
}

class _BiliLoginDialogState extends State<BiliLoginDialog> {
  BiliQrTicket? ticket;
  String status = '正在生成二维码…';
  bool expired = false;
  Timer? poller;
  final cookieController = TextEditingController();

  @override
  void initState() {
    super.initState();
    unawaited(_generate());
  }

  @override
  void dispose() {
    poller?.cancel();
    cookieController.dispose();
    super.dispose();
  }

  Future<void> _generate() async {
    poller?.cancel();
    setState(() {
      status = '正在生成二维码…';
      expired = false;
    });
    try {
      final next = await widget.client.qrGenerate();
      if (!mounted) return;
      setState(() {
        ticket = next;
        status = '打开哔哩哔哩 App 扫一扫';
      });
      poller = Timer.periodic(const Duration(seconds: 2), (_) async {
        if (ticket == null) return;
        try {
          final result = await widget.client.qrPoll(ticket!.key);
          if (!mounted) return;
          switch (result.state) {
            case BiliQrState.waiting:
              setState(() => status = '等待扫码');
              break;
            case BiliQrState.scanned:
              setState(() => status = '已扫码，请在手机上确认');
              break;
            case BiliQrState.success:
              poller?.cancel();
              if (mounted) Navigator.of(context).pop();
              break;
            case BiliQrState.expired:
              poller?.cancel();
              setState(() {
                expired = true;
                status = result.message;
              });
              break;
          }
        } catch (_) {
          // 轮询失败继续重试
        }
      });
    } catch (failure) {
      if (mounted) setState(() => status = '二维码生成失败：$failure');
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Row(
        children: [
          Text(tr('登录 B 站账号')),
          const Spacer(),
          IconButton(
            onPressed: () => Navigator.of(context).pop(),
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.all(NekoSpace.md),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(NekoRadius.card)),
              child: Column(
                children: [
                  ticket == null
                      ? const SizedBox(
                          height: 200,
                          child: Center(child: CircularProgressIndicator()),
                        )
                      : Opacity(
                          opacity: expired ? 0.25 : 1,
                          child: QrImageView(data: ticket!.url, size: 200, backgroundColor: Colors.white),
                        ),
                  const SizedBox(height: 8),
                  GestureDetector(
                    onTap: _generate,
                    child: Text(
                      expired ? tr('点击刷新二维码') : tr('二维码 180 秒后失效 · 点击刷新'),
                      style: TextStyle(fontSize: 11, color: colors.primary),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: NekoSpace.md),
            Text(status, textAlign: TextAlign.center, style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant)),
            const SizedBox(height: NekoSpace.md),
            Text(
              tr('登录后可播放 1080P / 4K、发送弹幕，并同步收藏与历史。'),
              style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 4),
            TextField(
              controller: cookieController,
              maxLines: 2,
              style: const TextStyle(fontSize: 12),
              decoration: InputDecoration(
                hintText: tr('已有 Cookie？粘贴 SESSDATA=...; bili_jct=...'),
                hintStyle: const TextStyle(fontSize: 11),
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                TextButton.icon(
                  onPressed: () async {
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    final text = data?.text?.trim() ?? '';
                    if (text.isEmpty) return;
                    cookieController.text = text;
                  },
                  icon: const Icon(Icons.content_paste, size: 16),
                  label: Text(tr('从剪贴板粘贴')),
                ),
                const Spacer(),
                TextButton(
                  onPressed: () async {
                    var raw = cookieController.text.trim();
                    if (raw.isEmpty) return;
                    // 只贴了 SESSDATA 的值时补上键名
                    if (!raw.contains('=')) raw = 'SESSDATA=$raw';
                    final navigator = Navigator.of(context);
                    final messenger = ScaffoldMessenger.of(context);
                    await BiliSession.instance.importCookie(raw);
                    await widget.client.refreshAccount();
                    final session = BiliSession.instance;
                    if (!session.account.isLogin) {
                      // 服务端不认这份 Cookie（过期或抄错），不能当成登录成功
                      await session.logout();
                      messenger.showSnackBar(SnackBar(content: Text(tr('Cookie 无效或已过期，请重新获取'))));
                      return;
                    }
                    if (session.csrf.isEmpty) {
                      messenger.showSnackBar(SnackBar(content: Text(tr('已登录，但 Cookie 里没有 bili_jct：可以观看，无法点赞、投币、收藏和发弹幕'))));
                    }
                    navigator.pop();
                  },
                  child: Text(tr('导入 Cookie')),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 视频页骨架状态：还没加载时给个占位，避免首帧闪白。
class VideoPagePlaceholder extends StatelessWidget {
  const VideoPagePlaceholder({super.key});

  @override
  Widget build(BuildContext context) => Container(color: NekoPalette.of(context).canvas);
}
