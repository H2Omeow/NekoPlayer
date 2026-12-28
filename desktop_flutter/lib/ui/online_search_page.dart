import '../i18n/tr.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../domain/music_plugin.dart';
import '../domain/online_music.dart';
import '../cloud/cit_source.dart';
import '../data/plugin_subscriptions.dart';
import '../search_controller.dart' as online;
import 'music_source_picker.dart';
import 'neko_theme.dart';
import 'widgets/empty_state.dart';
import 'widgets/page_layout.dart';
import 'widgets/song_row.dart';

class OnlineSearchPage extends StatefulWidget {
  const OnlineSearchPage({
    super.key,
    required this.controller,
    this.focusNode,
    this.onPlay,
    this.onEnqueue,
    this.onFavorite,
    this.isFavorite,
    this.onPlaylist,
    this.onDownload,
    this.onComments,
    this.onBrowse,
    this.onAccountLibrary,
    this.onVideos,
    this.onRecognize,
    this.subscriptions,
    this.onSubscriptions,
    this.actionsFor,
    this.isPlaying,
    this.cit,
    this.onLogin,
    this.onSponsor,
  });

  final online.SearchController controller;

  /// 搜索框的焦点；要从外面把光标放进去时给。
  final FocusNode? focusNode;
  final void Function(List<OnlineSong> songs, int index)? onPlay;
  final void Function(OnlineSong song)? onEnqueue;
  final void Function(OnlineSong song)? onFavorite;
  final bool Function(OnlineSong song)? isFavorite;
  final void Function(OnlineSong song)? onPlaylist;
  final void Function(OnlineSong song)? onDownload;
  final void Function(OnlineSong song)? onComments;
  final VoidCallback? onBrowse;
  final VoidCallback? onAccountLibrary;
  final VoidCallback? onVideos;

  /// 打开听歌识曲。
  final VoidCallback? onRecognize;
  final PluginSubscriptions? subscriptions;
  final VoidCallback? onSubscriptions;

  /// Supplies the shared song menu; when absent the page builds its own
  /// from the individual callbacks above.
  final List<SongAction> Function(BuildContext context, OnlineSong song)?
  actionsFor;
  final bool Function(OnlineSong song)? isPlaying;

  /// 不给就没有 Cit 这一组。
  final CitSource? cit;
  final VoidCallback? onLogin;
  final VoidCallback? onSponsor;

  @override
  State<OnlineSearchPage> createState() => _OnlineSearchPageState();
}

class _OnlineSearchPageState extends State<OnlineSearchPage> {
  late final TextEditingController input;
  late final focus = widget.focusNode ?? FocusNode();

  @override
  void initState() {
    super.initState();
    input = TextEditingController(text: _keyword = widget.controller.keyword);
    widget.controller.addListener(_followKeyword);
    unawaited(widget.controller.loadHotSearches());
    if (widget.cit != null) _ticker = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
    _pollCit();
  }

  String _keyword = '';

  /// 从别处发起的搜索（如听歌识曲），搜索框里也换成那个词。
  void _followKeyword() {
    final keyword = widget.controller.keyword;
    if (keyword == _keyword) return;
    _keyword = keyword;
    if (keyword.isEmpty || input.text.trim() == keyword) return;
    input.value = TextEditingValue(text: keyword, selection: TextSelection.collapsed(offset: keyword.length));
  }

  Timer? _ticker;
  int _ticks = 0;
  bool _waiting = false;

  /// 选着 Cit、这一页又在最前面时才问服务器，10 秒一次。
  void _tick() {
    final cit = widget.cit;
    if (cit == null || !widget.controller.cit) return;
    if (ModalRoute.of(context)?.isCurrent == false) return;
    final state = WidgetsBinding.instance.lifecycleState;
    if (state != null && state != AppLifecycleState.resumed && state != AppLifecycleState.inactive) return;
    // 倒计时每秒走一下
    final waiting = cit.waitSeconds > 0;
    if (waiting || _waiting) setState(() => _waiting = waiting);
    if (++_ticks % 10 == 0) unawaited(cit.refresh());
  }

  void _pollCit() {
    if (!widget.controller.cit) return;
    _ticks = 0;
    unawaited(widget.cit?.refresh());
  }

  @override
  void dispose() {
    _ticker?.cancel();
    widget.controller.removeListener(_followKeyword);
    input.dispose();
    if (widget.focusNode == null) focus.dispose();
    super.dispose();
  }

  // Favourites live outside this widget, so rebuild to refresh the heart.
  void toggleFavorite(OnlineSong song) =>
      setState(() => widget.onFavorite!(song));

  void searchFor(String value) {
    input.text = value;
    input.selection = TextSelection.collapsed(offset: value.length);
    setState(() {});
    unawaited(widget.controller.search(value));
  }

  Widget recommendationChips(
    BuildContext context,
    String title,
    IconData icon,
    List<String> words,
  ) {
    if (words.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: NekoSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: NekoSpace.sm),
          Wrap(
            spacing: NekoSpace.sm,
            runSpacing: NekoSpace.sm,
            children: [
              for (final word in words)
                ActionChip(
                  avatar: Icon(icon, size: 18),
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 280),
                    child: Text(word, overflow: TextOverflow.ellipsis),
                  ),
                  onPressed: () => searchFor(word),
                ),
            ],
          ),
        ],
      ),
    );
  }

  List<SongAction> actions(BuildContext context, OnlineSong song) {
    if (widget.actionsFor != null) return widget.actionsFor!(context, song);
    return [
      if (widget.onEnqueue != null)
        SongAction(
          tr('加入播放队列'),
          Icons.playlist_play_rounded,
          () => widget.onEnqueue!(song),
        ),
      if (widget.onFavorite != null)
        SongAction(
          widget.isFavorite?.call(song) == true ? tr('取消收藏') : tr('收藏'),
          Icons.favorite_border_rounded,
          () => toggleFavorite(song),
        ),
      if (widget.onPlaylist != null)
        SongAction(
          tr('添加到歌单…'),
          Icons.playlist_add_rounded,
          () => widget.onPlaylist!(song),
        ),
      if (widget.onDownload != null)
        SongAction(
          tr('下载'),
          Icons.download_rounded,
          () => widget.onDownload!(song),
        ),
      if (widget.onComments != null)
        SongAction(
          tr('查看评论'),
          Icons.chat_bubble_outline_rounded,
          () => widget.onComments!(song),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([widget.controller, widget.subscriptions, widget.cit]),
    builder: (context, child) {
      final controller = widget.controller;
      final gutter = pageGutter(context);
      final notice = controller.cit && widget.cit != null
          ? citNotice(widget.cit!, onLogin: widget.onLogin, onSponsor: widget.onSponsor)
          : null;
      final searchSources = [
        for (final source in widget.subscriptions?.sources ?? <MusicPluginSource>[])
          if (source.capabilities.contains('search') && source.id != MusicProvider.gatewayBilibili.sourceId) source,
      ];
      final shortcuts = [
        if (widget.onBrowse != null)
          (Icons.album_outlined, tr('歌手、专辑与歌单'), widget.onBrowse!),
        if (widget.onAccountLibrary != null)
          (Icons.cloud_outlined, tr('我的平台曲库'), widget.onAccountLibrary!),
        if (widget.onRecognize != null)
          (Icons.graphic_eq_rounded, tr('听歌识曲'), widget.onRecognize!),
        if (widget.onVideos != null)
          (Icons.smart_display_outlined, tr('音乐 MV'), widget.onVideos!),
        if (widget.onSubscriptions != null)
          (Icons.extension_outlined, tr('音源管理'), widget.onSubscriptions!),
      ];
      return NotificationListener<ScrollEndNotification>(
        onNotification: (notification) {
          final metrics = notification.metrics;
          if (metrics.pixels >= metrics.maxScrollExtent - 200 &&
              controller.hasMore &&
              !controller.loading &&
              controller.songs.isNotEmpty) {
            unawaited(controller.loadMore());
          }
          return false;
        },
        child: CustomScrollView(
          slivers: [
            SliverPadding(
              padding: EdgeInsets.symmetric(horizontal: gutter),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PageHeader(title: tr('发现'), bottom: NekoSpace.lg),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 720),
                      child: TextField(
                        controller: input,
                        focusNode: focus,
                        maxLength: 200,
                        textInputAction: TextInputAction.search,
                        onChanged: (value) {
                          widget.controller.suggest(value);
                          setState(() {});
                        },
                        onSubmitted: (value) =>
                            unawaited(controller.search(value)),
                        style: Theme.of(context).textTheme.bodyLarge,
                        decoration: InputDecoration(
                          hintText: tr('搜索歌曲、歌手或专辑'),
                          counterText: '',
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: NekoSpace.lg,
                            vertical: 16,
                          ),
                          border: const OutlineInputBorder(
                            borderRadius: BorderRadius.all(Radius.circular(28)),
                            borderSide: BorderSide.none,
                          ),
                          enabledBorder: const OutlineInputBorder(
                            borderRadius: BorderRadius.all(Radius.circular(28)),
                            borderSide: BorderSide.none,
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: const BorderRadius.all(
                              Radius.circular(28),
                            ),
                            borderSide: BorderSide(
                              color: Theme.of(context).colorScheme.outline,
                              width: 1.5,
                            ),
                          ),
                          prefixIcon: const Padding(
                            padding: EdgeInsets.only(left: 6),
                            child: Icon(Icons.search_rounded),
                          ),
                          suffixIcon: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.onRecognize != null)
                                IconButton(
                                  tooltip: tr('听歌识曲'),
                                  onPressed: widget.onRecognize,
                                  icon: const Icon(Icons.graphic_eq_rounded),
                                ),
                              IconButton(
                                tooltip: tr('搜索'),
                                onPressed: () =>
                                    unawaited(controller.search(input.text)),
                                icon: const Icon(Icons.arrow_forward_rounded),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: NekoSpace.md),
                    MusicSourceButton(
                      controller: controller,
                      plugins: searchSources,
                      cit: widget.cit,
                      onManage: widget.onSubscriptions,
                      onChanged: () {
                        unawaited(controller.loadHotSearches());
                        controller.suggest(input.text);
                        _pollCit();
                      },
                    ),
                    if (controller.cit && notice == null && widget.cit != null) CitUsageBar(cit: widget.cit!),
                    const SizedBox(height: NekoSpace.md),
                    if (input.text.trim().isEmpty)
                      recommendationChips(
                        context,
                        tr('热门搜索'),
                        Icons.local_fire_department_outlined,
                        controller.hotSearches,
                      )
                    else
                      recommendationChips(
                        context,
                        tr('搜索建议'),
                        Icons.north_west_rounded,
                        controller.suggestions,
                      ),
                    if (notice != null)
                      const SizedBox.shrink()
                    else if (controller.loading && controller.songs.isEmpty)
                      const LinearProgressIndicator(),
                    if (controller.error != null)
                      Padding(
                        padding: const EdgeInsets.only(bottom: NekoSpace.md),
                        child: Text(
                          controller.error!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (notice != null)
              SliverFillRemaining(hasScrollBody: false, child: notice)
            else if (controller.songs.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: controller.keyword.isEmpty && controller.error == null
                    ? _Shortcuts(items: shortcuts, gutter: gutter)
                    : EmptyState(
                        icon: controller.error != null
                            ? Icons.wifi_off_rounded
                            : Icons.search_off_rounded,
                        title: controller.loading
                            ? tr('正在搜索…')
                            : controller.error != null
                            ? tr('搜索没有完成')
                            : tr('没有找到相关歌曲'),
                        description: controller.error != null
                            ? tr('可以重新搜索，或切换到其他音源。')
                            : tr('换个关键词，或切换音源试试。'),
                      ),
              )
            else
              SliverPadding(
                padding: EdgeInsets.fromLTRB(
                  gutter - NekoSpace.sm,
                  0,
                  gutter - NekoSpace.sm,
                  NekoSpace.xxl,
                ),
                sliver: SliverList.builder(
                  itemCount: controller.songs.length + 1,
                  itemBuilder: (context, index) {
                    if (index == controller.songs.length) {
                      return Padding(
                        padding: const EdgeInsets.all(NekoSpace.lg),
                        child: Center(
                          child: controller.hasMore
                              ? TextButton(
                                  onPressed: controller.loading
                                      ? null
                                      : controller.loadMore,
                                  child: Text(
                                    controller.loading
                                        ? tr('正在加载…')
                                        : tr('加载更多'),
                                  ),
                                )
                              : Text(
                                  tr('已显示全部结果'),
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                        ),
                      );
                    }
                    final song = controller.songs[index];
                    return SongRow(
                      title: song.title,
                      subtitle: [
                        song.artist,
                        if (controller.pluginSource == null)
                          song.via == OnlineSong.cit ? 'Cit · ${CitSource.labelOf(song.provider)}' : song.provider.label,
                      ].where((value) => value.isNotEmpty).join(' · '),
                      album: song.album,
                      artwork: song.artwork,
                      index: index,
                      playing: widget.isPlaying?.call(song) ?? false,
                      favorite: widget.isFavorite?.call(song),
                      onFavorite: widget.onFavorite == null
                          ? null
                          : () => toggleFavorite(song),
                      onTap: widget.onPlay == null
                          ? null
                          : () => widget.onPlay!(controller.songs, index),
                      actions: actions(context, song),
                    );
                  },
                ),
              ),
          ],
        ),
      );
    },
  );
}

class _Shortcuts extends StatelessWidget {
  const _Shortcuts({required this.items, required this.gutter});
  final List<(IconData, String, VoidCallback)> items;
  final double gutter;

  Widget _browseTile(
    BuildContext context, {
    required VoidCallback onTap,
    required Widget child,
  }) => Material(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    borderRadius: BorderRadius.circular(NekoRadius.card),
    child: InkWell(
      borderRadius: BorderRadius.circular(NekoRadius.card),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: NekoSpace.lg,
          vertical: NekoSpace.md,
        ),
        child: child,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final colors = Theme.of(context).colorScheme;
    final label = text.bodyMedium?.copyWith(fontWeight: FontWeight.w600);
    return Padding(
      padding: EdgeInsets.fromLTRB(gutter, NekoSpace.lg, gutter, NekoSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (items.isNotEmpty) ...[
            Text(tr('浏览'), style: text.titleLarge),
            const SizedBox(height: NekoSpace.md),
            // 窄窗口里改成整行宽的条目，不再是一列小卡片、右半边空着。
            // 这里在 SliverFillRemaining 里，会被要求算固有高度，不能用 LayoutBuilder，
            // 所以按窗口宽度判断（窄于 720 时没有侧栏，内容宽度约等于窗口宽度）。
            if (MediaQuery.sizeOf(context).width < 600)
              Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final (icon, title, onTap) in items)
                    Padding(
                      padding: const EdgeInsets.only(bottom: NekoSpace.sm),
                      child: SizedBox(
                        height: 60,
                        child: _browseTile(
                          context,
                          onTap: onTap,
                          child: Row(
                            children: [
                              Icon(icon, color: colors.onSurface),
                              const SizedBox(width: NekoSpace.md),
                              Expanded(child: Text(title, style: label)),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: colors.onSurfaceVariant,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              )
            else
              Wrap(
                spacing: NekoSpace.md,
                runSpacing: NekoSpace.md,
                children: [
                  for (final (icon, title, onTap) in items)
                    SizedBox(
                      width: 200,
                      height: 96,
                      child: _browseTile(
                        context,
                        onTap: onTap,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Icon(icon, color: colors.onSurface),
                            Text(title, style: label),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
          ],
          const Spacer(),
          Center(
            child: Text(
              tr('输入关键词，发现下一首喜欢的歌。'),
              style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
          ),
          const Spacer(),
        ],
      ),
    );
  }
}
