import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../neko_theme.dart';
import 'video_badges.dart';
import 'video_feedback.dart';
import 'video_widgets.dart';

typedef PageResult<T> = ({List<T> items, bool hasMore});

/// 一页一页往下加载的列表。[load] 的参数是第几页，从 1 开始。
///
/// 重新加载（换排序、换关键词）之后，先前还没回来的那一页会被丢弃。
class PagedLoader<T> extends ChangeNotifier {
  PagedLoader(this.load, {this.keyOf});

  Future<PageResult<T>> Function(int page) load;

  /// 去重用的键；不给就不去重。
  final Object Function(T item)? keyOf;

  List<T> items = const [];
  bool loading = false;
  bool hasMore = true;
  Object? failure;
  bool started = false;
  int _page = 0;
  int _generation = 0;
  bool _disposed = false;

  /// 第一次露出来时才加载。
  void ensure() {
    if (!started) unawaited(refresh());
  }

  Future<void> refresh() {
    _generation++;
    _page = 0;
    items = const [];
    hasMore = true;
    loading = false;
    started = true;
    return more();
  }

  Future<void> more() async {
    if (loading || !hasMore || _disposed) return;
    final generation = _generation;
    loading = true;
    failure = null;
    notifyListeners();
    try {
      final result = await load(_page + 1);
      if (_disposed || generation != _generation) return;
      _page++;
      final key = keyOf;
      final known = key == null ? null : {for (final item in items) key(item)};
      final before = items.length;
      items = [
        ...items,
        for (final item in result.items)
          if (known == null || known.add(key!(item))) item,
      ];
      // 说还有但这一页没有新东西，也算到底，不然会一直要下一页
      hasMore = result.hasMore && items.length > before;
    } catch (error) {
      if (_disposed || generation != _generation) return;
      failure = error;
    }
    loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 分页列表的外框：首次加载、空、出错（含登录失效）、滚到底自动加载下一页。
class PagedScrollView<T> extends StatefulWidget {
  const PagedScrollView({
    super.key,
    required this.loader,
    required this.client,
    required this.emptyText,
    required this.slivers,
    this.padding = EdgeInsets.zero,
    this.header = const [],
    this.emptyIcon = Icons.inbox_outlined,
  });

  final PagedLoader<T> loader;
  final BiliClient client;
  final String emptyText;
  final IconData emptyIcon;

  /// 有内容时的主体。
  final List<Widget> Function(BuildContext context, List<T> items) slivers;

  /// 跟着列表一起滚动的头部；空和出错时也显示。
  final List<Widget> header;
  final EdgeInsets padding;

  @override
  State<PagedScrollView<T>> createState() => _PagedScrollViewState<T>();
}

class _PagedScrollViewState<T> extends State<PagedScrollView<T>> {
  final controller = ScrollController();

  @override
  void initState() {
    super.initState();
    controller.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.loader.ensure();
    });
  }

  @override
  void didUpdateWidget(PagedScrollView<T> old) {
    super.didUpdateWidget(old);
    if (old.loader == widget.loader) return;
    if (controller.hasClients) controller.jumpTo(0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.loader.ensure();
    });
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _onScroll() {
    // 出错后不跟着滚动自动重试，由页脚的「重试」触发
    if (!controller.hasClients || !widget.loader.started || widget.loader.failure != null) return;
    if (controller.position.extentAfter < 480) unawaited(widget.loader.more());
  }

  /// 窗口很高时一页填不满，滚动条不会动，要主动接着加载。
  void _fill() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (mounted && controller.hasClients) _onScroll();
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.loader,
    builder: (context, _) {
      final loader = widget.loader;
      final empty = loader.items.isEmpty;
      if (!empty && !loader.loading && loader.hasMore) _fill();
      return NotificationListener<ScrollMetricsNotification>(
        // 窗口变大以后一页又填不满了
        onNotification: (_) {
          _onScroll();
          return false;
        },
        child: CustomScrollView(
          controller: controller,
          slivers: [
            ...widget.header,
            if (empty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: NekoSpace.xxl),
                  child: Center(child: _buildEmpty(context, loader)),
                ),
              )
            else ...[
              for (final sliver in widget.slivers(context, loader.items))
                SliverPadding(padding: widget.padding, sliver: sliver),
              SliverToBoxAdapter(child: _buildFooter(context, loader)),
            ],
          ],
        ),
      );
    },
  );

  Widget _buildEmpty(BuildContext context, PagedLoader<T> loader) {
    if (loader.failure != null) {
      return VideoFailure(failure: loader.failure!, client: widget.client, onRetry: () => unawaited(loader.refresh()));
    }
    if (loader.loading || !loader.started) return const CircularProgressIndicator();
    final colors = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(widget.emptyIcon, size: 44, color: colors.onSurfaceVariant.withValues(alpha: 0.6)),
        const SizedBox(height: NekoSpace.md),
        Text(
          widget.emptyText,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _buildFooter(BuildContext context, PagedLoader<T> loader) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      height: 64,
      child: Center(
        child: loader.loading
            ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
            : loader.failure != null
            ? TextButton.icon(
                onPressed: () => unawaited(loader.more()),
                icon: const Icon(Icons.refresh, size: 16),
                label: Text(tr('加载失败，点击重试')),
              )
            : loader.hasMore
            ? null
            : Text(
                tr('— 已经到底啦 —'),
                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
              ),
      ),
    );
  }
}

/// 加载失败：说清原因，给「重试」；是登录的问题或 B 站限制访问时给登录入口。
class VideoFailure extends StatelessWidget {
  const VideoFailure({super.key, required this.failure, required this.client, required this.onRetry});

  final Object failure;
  final BiliClient client;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final error = failure;
    final login = error is BiliException && (error.needsLogin || (error.restricted && !client.session.account.isLogin));
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 420),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            login ? Icons.lock_outline : Icons.cloud_off_outlined,
            size: 44,
            color: colors.onSurfaceVariant.withValues(alpha: 0.6),
          ),
          const SizedBox(height: NekoSpace.md),
          Text(
            biliErrorText(error),
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: colors.onSurfaceVariant, height: 1.5),
          ),
          const SizedBox(height: NekoSpace.lg),
          Wrap(
            spacing: NekoSpace.md,
            runSpacing: NekoSpace.sm,
            alignment: WrapAlignment.center,
            children: [
              if (login) FilledButton(onPressed: () => showBiliLogin(context, client), child: Text(tr('登录'))),
              FilledButton.tonal(onPressed: onRetry, child: Text(tr('重试'))),
            ],
          ),
        ],
      ),
    );
  }
}

/// 视频封面墙，和视频首页同一种排法。
class VideoGridSliver extends StatelessWidget {
  const VideoGridSliver({super.key, required this.count, required this.itemBuilder});

  final int count;
  final NullableIndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) => SliverLayoutBuilder(
    builder: (context, constraints) => SliverGrid.builder(
      gridDelegate: videoGridDelegate(context, constraints.crossAxisExtent),
      itemCount: count,
      itemBuilder: itemBuilder,
    ),
  );
}
