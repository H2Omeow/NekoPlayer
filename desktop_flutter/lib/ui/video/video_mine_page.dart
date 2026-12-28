import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_mine.dart';
import '../../video/video_settings.dart';
import '../neko_theme.dart';
import '../widgets/page_layout.dart';
import '../widgets/settings_list.dart';
import 'video_badges.dart';
import 'video_feedback.dart';
import 'video_feedback_menu.dart';
import 'video_hub.dart';
import 'video_messages_page.dart';
import 'video_music_actions.dart';
import 'video_paging.dart';
import 'video_widgets.dart';

enum _MineTab {
  history('历史记录'),
  folders('收藏夹'),
  watchLater('稍后再看'),
  following('关注'),
  local('本机记录');

  const _MineTab(this.label);

  final String label;
}

/// 「我的 B 站」：账号、历史记录、收藏夹、稍后再看、关注。账号里的内容全部只读。
///
/// 没登录时只有本机的观看记录和登录入口。
class VideoMinePage extends StatefulWidget {
  const VideoMinePage({super.key, required this.hub, this.onOpenCloud});

  final VideoHub hub;
  final VoidCallback? onOpenCloud;

  @override
  State<VideoMinePage> createState() => _VideoMinePageState();
}

class _VideoMinePageState extends State<VideoMinePage> {
  VideoHub get hub => widget.hub;
  BiliClient get client => hub.client;
  VideoSettingsStore get store => hub.store!;

  late BiliAccount account = client.session.account;
  late final StreamSubscription<BiliAccount> _accountSub;
  late _MineTab tab = account.isLogin ? _MineTab.history : _MineTab.local;
  BiliProfile? profile;

  BiliHistoryCursor _cursor = const BiliHistoryCursor();
  late PagedLoader<BiliListItem> history;
  late PagedLoader<BiliFolder> folders;
  late PagedLoader<BiliListItem> watchLater;
  late PagedLoader<BiliUser> following;

  @override
  void initState() {
    super.initState();
    _createLoaders();
    _accountSub = client.session.changes.listen(_onAccount);
    if (account.isLogin) unawaited(_loadProfile());
  }

  @override
  void dispose() {
    unawaited(_accountSub.cancel());
    _disposeLoaders();
    super.dispose();
  }

  void _createLoaders() {
    history = PagedLoader((page) async {
      final result = await client.mine.history(cursor: page == 1 ? const BiliHistoryCursor() : _cursor);
      _cursor = result.next;
      return (items: result.items, hasMore: result.hasMore);
    }, keyOf: (item) => item.video.bvid);
    folders = PagedLoader((_) async => (items: await client.mine.folders(account.mid), hasMore: false));
    watchLater = PagedLoader((_) async => (items: await client.mine.watchLater(), hasMore: false));
    following = PagedLoader((page) async {
      final result = await client.mine.followings(account.mid, page: page);
      return (items: result.items, hasMore: page * 20 < result.total);
    }, keyOf: (user) => user.mid);
  }

  void _disposeLoaders() {
    history.dispose();
    folders.dispose();
    watchLater.dispose();
    following.dispose();
  }

  void _onAccount(BiliAccount next) {
    if (!mounted) return;
    final switched = next.mid != account.mid || next.isLogin != account.isLogin;
    final old = [history, folders, watchLater, following];
    setState(() {
      account = next;
      if (!switched) return;
      profile = null;
      tab = next.isLogin ? _MineTab.history : _MineTab.local;
      _createLoaders();
    });
    if (!switched) return;
    // 列表这一帧还挂着旧的，换下来之后再释放
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final loader in old) {
        loader.dispose();
      }
    });
    if (next.isLogin) unawaited(_loadProfile());
  }

  Future<void> _loadProfile() async {
    try {
      final next = await client.mine.profile();
      if (mounted) setState(() => profile = next);
    } catch (_) {
      // 等级和硬币只是附加信息；登录真失效了，下面的列表会给出登录入口
    }
  }

  void _open(BiliListItem item) {
    if (item.invalid) {
      showVideoToast(context, tr('这个视频已经失效了'));
      return;
    }
    hub.openVideo(
      context,
      item.video,
      cid: item.cid > 0 ? item.cid : null,
      start: item.finished
          ? Duration.zero
          : item.progressSec > 0
          ? Duration(seconds: item.progressSec)
          : null,
    );
  }

  @override
  Widget build(BuildContext context) {
    final gutter = pageGutter(context);
    final header = [
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(gutter, NekoSpace.md, gutter, NekoSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTitle(context),
              const SizedBox(height: NekoSpace.md),
              _buildAccount(context),
              const SizedBox(height: NekoSpace.lg),
              _buildTabs(context),
            ],
          ),
        ),
      ),
    ];
    return Scaffold(
      backgroundColor: NekoPalette.of(context).canvas,
      body: SafeArea(child: _buildTab(context, header, EdgeInsets.symmetric(horizontal: gutter))),
    );
  }

  Widget _buildTitle(BuildContext context) => Row(
    children: [
      IconButton(
        onPressed: () => Navigator.of(context).maybePop(),
        icon: const Icon(Icons.arrow_back),
        tooltip: tr('返回'),
      ),
      const SizedBox(width: NekoSpace.xs),
      Expanded(
        child: Text(
          tr('我的 B 站'),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: Theme.of(context).textTheme.titleLarge,
        ),
      ),
      if (widget.onOpenCloud != null)
        IconButton(onPressed: widget.onOpenCloud, icon: const Icon(Icons.cloud_outlined), tooltip: tr('云存储')),
      IconButton(
        onPressed: () => unawaited(showVideoSettings(context, hub)),
        icon: const Icon(Icons.settings_outlined),
        tooltip: tr('视频设置'),
      ),
    ],
  );

  Widget _buildAccount(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final small = theme.textTheme.bodyMedium?.copyWith(fontSize: 13, color: colors.onSurfaceVariant);
    final info = profile;
    final buttons = Wrap(
      spacing: NekoSpace.sm,
      runSpacing: NekoSpace.sm,
      children: [
        if (account.isLogin) ...[
          FilledButton.tonal(
            onPressed: () => hub.openSpace(context, account.mid, name: account.name, face: account.face),
            child: Text(tr('我的投稿')),
          ),
          MessagesButton(hub: hub),
          OutlinedButton(onPressed: () => unawaited(_logout()), child: Text(tr('退出登录'))),
        ] else
          FilledButton(onPressed: () => showBiliLogin(context, client), child: Text(tr('登录'))),
      ],
    );
    // 窄窗口里按钮放到下面一行，名字才看得全
    final narrow = account.isLogin && MediaQuery.sizeOf(context).width < 720;
    return Container(
      padding: const EdgeInsets.all(NekoSpace.lg),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(NekoRadius.card),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              InkWell(
                customBorder: const CircleBorder(),
                onTap: account.isLogin
                    ? () => hub.openSpace(context, account.mid, name: account.name, face: account.face)
                    : null,
                child: VideoAvatar(url: account.face, radius: 28),
              ),
              const SizedBox(width: NekoSpace.lg),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            account.isLogin ? account.name : tr('未登录'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (info != null) ...[const SizedBox(width: NekoSpace.sm), LevelBadge(info.level)],
                      ],
                    ),
                    const SizedBox(height: 4),
                    if (info != null)
                      Wrap(
                        spacing: NekoSpace.lg,
                        runSpacing: 2,
                        children: [
                          Text(tr('{count} 关注', {'count': formatCount(info.following)}), style: small),
                          Text(tr('{count} 粉丝', {'count': formatCount(info.follower)}), style: small),
                          Text(
                            tr('{count} 硬币', {'count': '${info.coins}'.replaceFirst(RegExp(r'\.0$'), '')}),
                            style: small,
                          ),
                        ],
                      )
                    else
                      Text(account.isLogin ? 'UID ${account.mid}' : tr('登录后可以看历史记录、收藏夹、稍后再看和关注'), style: small),
                  ],
                ),
              ),
              if (!narrow) ...[const SizedBox(width: NekoSpace.md), buttons],
            ],
          ),
          if (narrow) ...[const SizedBox(height: NekoSpace.md), buttons],
        ],
      ),
    );
  }

  Future<void> _logout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('退出登录？')),
        content: Text(tr('退出后需要重新扫码才能发送弹幕和同步数据。')),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('取消'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('退出'))),
        ],
      ),
    );
    if (confirmed == true) await client.session.logout();
  }

  Widget _buildTabs(BuildContext context) {
    final playable = tab == _MineTab.watchLater && hub.music != null;
    return Wrap(
      spacing: NekoSpace.sm,
      runSpacing: NekoSpace.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final value in account.isLogin ? _MineTab.values : const [_MineTab.local])
          ChoiceChip(
            label: Text(tr(value.label)),
            selected: tab == value,
            showCheckmark: false,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            onSelected: (_) => setState(() => tab = value),
          ),
        if (playable)
          ListenableBuilder(
            listenable: watchLater,
            builder: (context, _) => TextButton.icon(
              onPressed: watchLater.items.isEmpty
                  ? null
                  : () => unawaited(
                      hub.playAllAsMusic([
                        for (final item in watchLater.items)
                          if (!item.invalid) item.video,
                      ]),
                    ),
              icon: const Icon(Icons.headphones_outlined, size: 18),
              label: Text(tr('全部当音乐播放')),
            ),
          ),
      ],
    );
  }

  Widget _buildTab(BuildContext context, List<Widget> header, EdgeInsets padding) => switch (tab) {
    _MineTab.history => PagedScrollView<BiliListItem>(
      key: const ValueKey('mine-history'),
      loader: history,
      client: client,
      header: header,
      padding: padding,
      emptyIcon: Icons.history,
      emptyText: tr('还没有观看记录'),
      slivers: _historySlivers,
    ),
    _MineTab.folders => PagedScrollView<BiliFolder>(
      key: const ValueKey('mine-folders'),
      loader: folders,
      client: client,
      header: header,
      padding: padding,
      emptyIcon: Icons.folder_outlined,
      emptyText: tr('还没有收藏夹'),
      slivers: (context, items) => [
        SliverList.builder(
          itemCount: items.length,
          itemBuilder: (context, index) => ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NekoRadius.control)),
            leading: const Icon(Icons.folder_outlined),
            title: Text(items[index].title, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(tr('{count} 个视频', {'count': items[index].count})),
            trailing: const Icon(Icons.chevron_right, size: 18),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => VideoFolderPage(hub: hub, folder: items[index], onOpen: _open),
              ),
            ),
          ),
        ),
      ],
    ),
    _MineTab.watchLater => PagedScrollView<BiliListItem>(
      key: const ValueKey('mine-later'),
      loader: watchLater,
      client: client,
      header: header,
      padding: padding,
      emptyIcon: Icons.watch_later_outlined,
      emptyText: tr('稍后再看里还没有视频'),
      slivers: (context, items) => [_itemGrid(hub, items, _open)],
    ),
    _MineTab.following => PagedScrollView<BiliUser>(
      key: const ValueKey('mine-following'),
      loader: following,
      client: client,
      header: header,
      padding: padding,
      emptyIcon: Icons.person_outline,
      emptyText: tr('还没有关注任何人'),
      slivers: (context, items) => [
        SliverGrid.builder(
          gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
            maxCrossAxisExtent: 420,
            mainAxisExtent: MediaQuery.textScalerOf(context).scale(44) + 28,
            crossAxisSpacing: NekoSpace.md,
          ),
          itemCount: items.length,
          itemBuilder: (context, index) {
            final user = items[index];
            return Center(
              child: ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NekoRadius.control)),
                leading: VideoAvatar(url: user.face, radius: 20),
                title: Text(user.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: user.sign.isEmpty ? null : Text(user.sign, maxLines: 1, overflow: TextOverflow.ellipsis),
                onTap: () => hub.openSpace(context, user.mid, name: user.name, face: user.face),
              ),
            );
          },
        ),
      ],
    ),
    _MineTab.local => _buildLocal(context, header, padding),
  };

  List<Widget> _historySlivers(BuildContext context, List<BiliListItem> items) {
    final groups = <HistoryDay, List<BiliListItem>>{};
    for (final item in items) {
      groups.putIfAbsent(historyDay(item.viewedAt), () => []).add(item);
    }
    return [
      for (final day in HistoryDay.values)
        if (groups[day] != null) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: NekoSpace.sm, bottom: NekoSpace.md),
              child: VideoSectionHeader(
                title: switch (day) {
                  HistoryDay.today => tr('今天'),
                  HistoryDay.yesterday => tr('昨天'),
                  HistoryDay.earlier => tr('更早'),
                },
              ),
            ),
          ),
          _itemGrid(hub, groups[day]!, _open),
          const SliverToBoxAdapter(child: SizedBox(height: NekoSpace.lg)),
        ],
    ];
  }

  Widget _buildLocal(BuildContext context, List<Widget> header, EdgeInsets padding) => ListenableBuilder(
    listenable: store,
    builder: (context, _) {
      final entries = store.watchHistory;
      final colors = Theme.of(context).colorScheme;
      return CustomScrollView(
        slivers: [
          ...header,
          SliverPadding(
            padding: padding,
            sliver: SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(bottom: NekoSpace.sm),
                child: VideoSectionHeader(
                  title: tr('在这台电脑上看过的'),
                  action: entries.isEmpty ? null : tr('清空'),
                  onAction: () => unawaited(_clearLocal()),
                ),
              ),
            ),
          ),
          if (entries.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: NekoSpace.xxl),
                child: Text(
                  tr('还没有观看记录'),
                  textAlign: TextAlign.center,
                  style: TextStyle(color: colors.onSurfaceVariant),
                ),
              ),
            )
          else
            SliverPadding(
              padding: padding,
              sliver: SliverList.builder(
                itemCount: entries.length,
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  return VideoListRow(
                    video: watchEntryVideo(entry),
                    hub: hub,
                    progress: entry.progress,
                    subtitle: entry.positionMs > 0
                        ? '${entry.page > 1 ? 'P${entry.page} · ' : ''}${tr('已观看')} '
                              '${formatDuration(entry.positionMs ~/ 1000)} / ${formatDuration(entry.durationSec)}'
                        : null,
                    onTap: () => hub.openVideo(context, watchEntryVideo(entry)),
                    trailing: IconButton(
                      tooltip: tr('删除记录'),
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => store.removeWatch(entry.bvid),
                    ),
                  );
                },
              ),
            ),
          const SliverToBoxAdapter(child: SizedBox(height: NekoSpace.xxl)),
        ],
      );
    },
  );

  Future<void> _clearLocal() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('清空观看历史？')),
        content: Text(tr('只清空这台电脑上的记录，B 站账号里的历史记录不受影响。')),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('取消'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('清空'))),
        ],
      ),
    );
    if (confirmed == true) store.clearHistory();
  }
}

/// 本机观看记录对应的视频；打开后完整信息再由接口补上。
BiliVideo watchEntryVideo(WatchEntry entry) => BiliVideo(
  bvid: entry.bvid,
  aid: 0,
  title: entry.title,
  cover: entry.cover,
  upName: entry.upName,
  upMid: entry.upMid,
  durationSec: entry.durationSec,
);

Widget _itemGrid(VideoHub hub, List<BiliListItem> items, ValueChanged<BiliListItem> onOpen) => VideoGridSliver(
  count: items.length,
  itemBuilder: (context, index) {
    final item = items[index];
    final card = VideoGridCard(
      video: item.video,
      hub: item.invalid ? null : hub,
      progress: item.progress,
      note: item.invalid
          ? tr('已失效')
          : item.finished
          ? tr('已看完')
          : item.progressSec > 0
          ? tr('看到 {time}', {'time': formatDuration(item.progressSec)})
          : null,
      onTap: () => onOpen(item),
    );
    return item.invalid ? Opacity(opacity: 0.45, child: card) : card;
  },
);

/// 一个 B 站收藏夹里的视频。
class VideoFolderPage extends StatefulWidget {
  const VideoFolderPage({super.key, required this.hub, required this.folder, required this.onOpen});

  final VideoHub hub;
  final BiliFolder folder;
  final ValueChanged<BiliListItem> onOpen;

  @override
  State<VideoFolderPage> createState() => _VideoFolderPageState();
}

class _VideoFolderPageState extends State<VideoFolderPage> {
  late final loader = PagedLoader<BiliListItem>(
    (page) => widget.hub.client.mine.folder(widget.folder.id, page: page),
    keyOf: (item) => item.video.aid,
  );
  bool collecting = false;

  @override
  void dispose() {
    loader.dispose();
    super.dispose();
  }

  /// 播放列表要整个收藏夹，没加载到的页先取完。
  Future<void> _playAll() async {
    setState(() => collecting = true);
    while (mounted && loader.hasMore && loader.failure == null) {
      if (loader.loading) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      } else {
        await loader.more();
      }
    }
    if (!mounted) return;
    setState(() => collecting = false);
    final failure = loader.failure;
    if (failure != null) showVideoToast(context, biliErrorText(failure));
    await widget.hub.playAllAsMusic([
      for (final item in loader.items)
        if (!item.invalid) item.video,
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final gutter = pageGutter(context);
    final theme = Theme.of(context);
    return Scaffold(
      backgroundColor: NekoPalette.of(context).canvas,
      body: SafeArea(
        child: PagedScrollView<BiliListItem>(
          loader: loader,
          client: widget.hub.client,
          emptyIcon: Icons.folder_outlined,
          emptyText: tr('这个收藏夹里还没有视频'),
          padding: EdgeInsets.symmetric(horizontal: gutter),
          header: [
            SliverToBoxAdapter(
              child: Padding(
                padding: EdgeInsets.fromLTRB(gutter, NekoSpace.md, gutter, NekoSpace.lg),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back),
                      tooltip: tr('返回'),
                    ),
                    const SizedBox(width: NekoSpace.xs),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.folder.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleLarge,
                          ),
                          Text(
                            tr('B 站收藏夹 · {count} 个视频', {'count': widget.folder.count}),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ),
                    ),
                    if (widget.hub.music != null)
                      ListenableBuilder(
                        listenable: loader,
                        builder: (context, _) => FilledButton.tonalIcon(
                          onPressed: collecting || loader.items.isEmpty ? null : () => unawaited(_playAll()),
                          icon: const Icon(Icons.headphones_outlined, size: 18),
                          label: Text(collecting ? tr('正在读取收藏夹…') : tr('全部当音乐播放')),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          slivers: (context, items) => [_itemGrid(widget.hub, items, widget.onOpen)],
        ),
      ),
    );
  }
}

/// 视频设置：自动连播、续播、同步观看记录。
Future<void> showVideoSettings(BuildContext context, VideoHub hub) => showDialog<void>(
  context: context,
  builder: (context) => ListenableBuilder(
    listenable: hub.store!,
    builder: (context, _) {
      final store = hub.store!;
      final settings = store.settings;
      return AlertDialog(
        title: Text(tr('视频设置')),
        contentPadding: const EdgeInsets.symmetric(vertical: NekoSpace.md),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SettingsSwitchTile(
                  title: tr('自动连播'),
                  subtitle: tr('播完接着放下一 P 或合集里的下一个'),
                  value: settings.autoplayNext,
                  onChanged: (value) => hub.session!.setAutoplayNext(value),
                ),
                SettingsSwitchTile(
                  title: tr('返回后接着放'),
                  subtitle: tr('离开播放页后视频留在底部播放条里继续播放'),
                  value: settings.keepPlaying,
                  onChanged: (value) => store.updateSettings(settings.copyWith(keepPlaying: value)),
                ),
                SettingsSwitchTile(
                  title: tr('接着上次的位置看'),
                  subtitle: tr('重新打开看过的视频时跳到上次的进度'),
                  value: settings.rememberPosition,
                  onChanged: (value) => store.updateSettings(settings.copyWith(rememberPosition: value)),
                ),
                SettingsSwitchTile(
                  title: tr('同步观看记录到 B 站'),
                  subtitle: tr('登录后把看到哪里记进你的 B 站历史记录'),
                  value: settings.syncHistory,
                  onChanged: (value) => store.updateSettings(settings.copyWith(syncHistory: value)),
                ),
                HiddenVideosTile(hub: hub),
              ],
            ),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('完成')))],
      );
    },
  ),
);
