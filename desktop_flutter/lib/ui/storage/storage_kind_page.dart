import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../appearance_controller.dart';
import '../../data/audio_cache.dart';
import '../../domain/library.dart';
import '../../download_controller.dart';
import '../../i18n/tr.dart';
import '../../player_controller.dart';
import '../../storage/storage_controller.dart';
import '../../storage/storage_rules.dart';
import '../neko_theme.dart';
import '../settings/settings_page.dart' show chooseOption;
import '../widgets/artwork.dart';
import '../widgets/empty_state.dart';
import '../widgets/page_layout.dart';
import '../widgets/settings_list.dart';
import 'storage_dialogs.dart';
import 'storage_labels.dart';
import 'storage_page.dart';

enum _Sort { size, oldest }

/// 一类东西：自动清理的规则，和里面的每一项。
class StorageKindPage extends StatefulWidget {
  const StorageKindPage({
    super.key,
    required this.storage,
    required this.kind,
    required this.player,
    this.cache,
    this.appearance,
  });
  final StorageController storage;
  final StorageKind kind;
  final PlayerController player;
  final AudioCache? cache;
  final AppearanceController? appearance;

  @override
  State<StorageKindPage> createState() => _StorageKindPageState();
}

class _StorageKindPageState extends State<StorageKindPage> {
  static const _maxWidth = 760.0;

  _Sort sort = _Sort.size;
  Set<String>? selected;
  bool busy = false;

  StorageController get storage => widget.storage;
  StorageKind get kind => widget.kind;
  AudioCache? get cache => kind == StorageKind.music ? widget.cache : null;

  @override
  void initState() {
    super.initState();
    unawaited(storage.refresh([kind]));
  }

  List<StorageItem> get items {
    final items = storage.items(kind) ?? const <StorageItem>[];
    return sort == _Sort.size
        ? items
        : ([...items]..sort((first, second) => first.used.compareTo(second.used)));
  }

  Future<void> remove(Iterable<StorageItem> chosen) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final left = await storage.remove(kind, {for (final item in chosen) item.id});
      if (!mounted) return;
      setState(() => selected = null);
      if (left > 0) _say(tr('有 {count} 项没删掉，可能正被占用或没有权限。', {'count': left}));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void _say(String message) => ScaffoldMessenger.of(context)
    ..clearSnackBars()
    ..showSnackBar(SnackBar(content: Text(message)));

  Future<void> removeOne(StorageItem item) async {
    final confirmed = switch (kind) {
      StorageKind.download => confirmStorage(
        context,
        title: tr('删除「{name}」？', {'name': item.title}),
        body: storageLossLabel(kind),
        action: tr('删除'),
      ),
      StorageKind.account => confirmStorage(
        context,
        title: tr('退出「{name}」？', {'name': item.title}),
        body: accountLossLabel(item.id),
        action: tr('退出'),
      ),
      _ when item.onlyCopy => confirmStorage(
        context,
        title: tr('删除「{name}」？', {'name': item.title}),
        body: tr('只有本机有这一份，删了找不回来。'),
        action: tr('删除'),
      ),
      _ => Future.value(true),
    };
    if (await confirmed && mounted) await remove([item]);
  }

  Future<void> removeSelected() async {
    final chosen = items.where((item) => selected!.contains(item.id)).toList();
    if (chosen.isEmpty) return;
    final precious = chosen.where((item) => item.onlyCopy).length;
    final confirmed = await confirmStorage(
      context,
      title: tr('删除选中的 {count} 项？', {'count': chosen.length}),
      body: [
        storageLossLabel(kind),
        if (precious > 0) tr('其中 {count} 项只有本机有，删了找不回来。', {'count': precious}),
      ].join('\n'),
      action: tr('删除'),
    );
    if (confirmed && mounted) await remove(chosen);
  }

  /// 清空会删的：正在用的和只有本机一份的都不在内。
  List<StorageItem> get _clearable => items.where((item) => !item.inUse && !item.onlyCopy).toList();

  Future<void> clear() async {
    final free = _clearable;
    final kept = free.where((item) => item.kept).length;
    final all = await confirmStorageClear(context, kind: kind, kept: kept);
    if (all == null || !mounted) return;
    await remove(free.where((item) => all || !item.kept));
  }

  Future<void> changeRule(StorageRule rule) async {
    final before = storage.rule(kind);
    if (kind == StorageKind.download && rule.active && !before.active) {
      final confirmed = await confirmStorage(
        context,
        title: tr('自动删除下载的文件？'),
        body: tr('到了条件会直接删掉你下载的歌和视频，不会再问你。刚下好一天内的和标了保留的不会删。'),
        action: tr('开启'),
      );
      if (!confirmed || !mounted) return;
    }
    await storage.setRule(kind, rule);
  }

  void open(StorageItem item) {
    switch (item) {
      case StorageItem(source: final DownloadTask task) when task.phase == DownloadPhase.completed:
        unawaited(widget.player.importDownload(task, play: true));
      case StorageItem(kind: StorageKind.music, :final song?):
        unawaited(widget.player.play([Track.fromOnline(song)], 0));
      case StorageItem(kind: StorageKind.wallpaper, path: _?):
        final appearance = widget.appearance;
        unawaited(
          showStorageWallpaper(
            context,
            item: item,
            onUse: appearance == null || item.inUse
                ? null
                : () {
                    final entry = appearance.wallpapers.cache[item.id];
                    if (entry != null) unawaited(appearance.wallpapers.use(entry.wallpaper));
                  },
          ),
        );
      case StorageItem(kind: StorageKind.download, :final path?):
        unawaited(
          launchUrl(Uri.file(path)).catchError((_) => false).then((opened) {
            if (!opened && mounted) _say(tr('打不开这个文件。'));
          }),
        );
    }
  }

  bool canOpen(StorageItem item) => switch (kind) {
    StorageKind.music => true,
    StorageKind.wallpaper || StorageKind.download => item.path != null,
    _ => false,
  };

  void toggle(StorageItem item) {
    if (item.inUse) return;
    setState(() => selected!.contains(item.id) ? selected!.remove(item.id) : selected!.add(item.id));
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([storage, cache]),
    builder: (context, _) {
      final items = this.items;
      final loaded = storage.items(kind) != null;
      final gutter = pageGutter(context);
      final colors = Theme.of(context).colorScheme;
      return Scaffold(
        appBar: AppBar(title: Text(storageKindLabel(kind))),
        body: LayoutBuilder(
          builder: (context, constraints) {
            // 和别的设置页一样靠左，最宽 760
            final padding = EdgeInsets.only(
              left: gutter,
              right: math.max(gutter, constraints.maxWidth - gutter - _maxWidth),
            );
            return CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: padding.copyWith(top: NekoSpace.sm),
                  sliver: SliverList.list(
                    children: [
                      StorageNotice(storage),
                      if (cache case final cache?) ..._cacheSwitch(cache),
                      if (kind.cleanable) _rules(),
                      if (items.isNotEmpty && kind.cleanable) _toolbar(items),
                    ],
                  ),
                ),
                if (items.isEmpty)
                  SliverPadding(
                    padding: padding.copyWith(top: NekoSpace.xl, bottom: NekoSpace.xxl),
                    sliver: SliverToBoxAdapter(child: _empty(loaded)),
                  )
                else
                  SliverPadding(
                    padding: padding.copyWith(top: NekoSpace.sm, bottom: NekoSpace.xxl),
                    sliver: DecoratedSliver(
                      decoration: BoxDecoration(
                        color: Theme.of(context).cardTheme.color ?? colors.surfaceContainerLow,
                        borderRadius: BorderRadius.circular(NekoRadius.card),
                      ),
                      sliver: SliverList.separated(
                        itemCount: items.length,
                        separatorBuilder: (context, _) => Divider(
                          indent: NekoSpace.lg,
                          endIndent: NekoSpace.lg,
                          color: colors.outlineVariant.withValues(alpha: 0.6),
                        ),
                        itemBuilder: (context, index) => _StorageRow(
                          key: ValueKey(items[index].id),
                          item: items[index],
                          selected: selected?.contains(items[index].id),
                          onTap: selected != null
                              ? () => toggle(items[index])
                              : canOpen(items[index])
                              ? () => open(items[index])
                              : null,
                          onKeep: storage.book.readable && kind.cleanable
                              ? () => storage.keep(items[index], !items[index].kept)
                              : null,
                          onRemove: kind == StorageKind.app || busy ? null : () => unawaited(removeOne(items[index])),
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      );
    },
  );

  Widget _empty(bool loaded) {
    if (storage.failed(kind)) return InlineNotice(tr('没能读出来，请检查文件夹权限。'), error: true);
    if (!loaded) return const Center(child: CircularProgressIndicator());
    return EmptyState(
      icon: storageKindIcon(kind),
      title: kind == StorageKind.account ? tr('没有登录') : tr('这里是空的'),
      description: switch (kind) {
        StorageKind.music => tr('打开上面的开关，听过的在线歌曲会存在这里。'),
        StorageKind.wallpaper => tr('在外观里换过的随机壁纸会存在这里。'),
        StorageKind.download => tr('下载的歌、视频和云存储文件会列在这里。'),
        StorageKind.account => tr('登录过的账号会列在这里。'),
        _ => tr('没有可以清理的东西。'),
      },
    );
  }

  List<Widget> _cacheSwitch(AudioCache cache) => [
    SettingsSection(
      description: tr('缓存会保留实际音质，没网时也能听。单首最大 256MB。'),
      children: [
        SettingsSwitchTile(
          icon: Icons.offline_pin_outlined,
          title: tr('缓存听过的在线歌曲'),
          subtitle: cache.busy ? tr('正在缓存一首歌曲') : tr('会多用一些流量'),
          value: cache.enabled,
          onChanged: cache.readable && !busy ? (value) => unawaited(cache.setEnabled(value)) : null,
        ),
      ],
    ),
    if (cache.error case final error?) ...[
      InlineNotice(error, error: true),
      const SizedBox(height: NekoSpace.lg),
    ],
  ];

  Widget _rules() {
    final rule = storage.rule(kind);
    final tidied = storage.book.tidied(kind);
    final editable = storage.book.readable;
    return SettingsSection(
      title: tr('自动清理'),
      description: [
        tr('正在用的和标了保留的不会自动删，一天内用过的最后才删。'),
        if (tidied != null)
          tr('上次自动清理：{time}，删了 {count} 项，腾出 {size}。', {
            'time': storageDayLabel(tidied.at, DateTime.now()),
            'count': tidied.count,
            'size': storageSizeLabel(tidied.bytes),
          }),
      ].join('\n'),
      children: [
        SettingsTile(
          icon: Icons.data_usage_rounded,
          title: tr('最多占用'),
          value: storageLimitLabel(rule.limit),
          enabled: editable,
          onTap: editable
              ? () async {
                  final limit = await chooseStorageLimit(context, rule.limit);
                  if (limit != null && mounted) await changeRule(rule.copyWith(limit: limit));
                }
              : null,
        ),
        SettingsTile(
          icon: Icons.sort_rounded,
          title: tr('超出时先删'),
          value: storageOrderLabel(rule.order),
          enabled: editable && rule.limit > 0,
          onTap: editable && rule.limit > 0
              ? () async {
                  final order = await chooseOption(context, tr('超出时先删'), [
                    for (final order in StorageOrder.values) (order, storageOrderLabel(order)),
                  ], rule.order);
                  if (order != null && mounted) await changeRule(rule.copyWith(order: order));
                }
              : null,
        ),
        SettingsTile(
          icon: Icons.history_rounded,
          title: tr('定期删掉很久没用的'),
          value: storageIdleLabel(rule.idleDays),
          enabled: editable,
          onTap: editable
              ? () async {
                  final days = await chooseOption(context, tr('定期删掉很久没用的'), [
                    for (final days in {0, 7, 30, 90, 180, 365, rule.idleDays}) (days, storageIdleLabel(days)),
                  ], rule.idleDays);
                  if (days != null && mounted) await changeRule(rule.copyWith(idleDays: days));
                }
              : null,
        ),
      ],
    );
  }

  Widget _toolbar(List<StorageItem> items) {
    final text = Theme.of(context).textTheme;
    final chosen = selected;
    final free = items.where((item) => !item.inUse).toList();
    final everything = chosen != null && free.isNotEmpty && chosen.length == free.length;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: NekoSpace.md,
      children: [
        Text(
          '${tr('{count} 项', {'count': items.length})} · ${storageSizeLabel(storageSize(items))}',
          style: text.titleMedium,
        ),
        Wrap(
          spacing: NekoSpace.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: chosen == null
              ? [
                  PopupMenuButton<_Sort>(
                    tooltip: tr('排序'),
                    initialValue: sort,
                    onSelected: (value) => setState(() => sort = value),
                    itemBuilder: (context) => [
                      PopupMenuItem(value: _Sort.size, child: Text(tr('最大的在前'))),
                      PopupMenuItem(value: _Sort.oldest, child: Text(tr('最久没用的在前'))),
                    ],
                    icon: const Icon(Icons.swap_vert_rounded),
                  ),
                  TextButton(
                    onPressed: busy ? null : () => setState(() => selected = {}),
                    child: Text(tr('多选')),
                  ),
                  TextButton(onPressed: busy || _clearable.isEmpty ? null : clear, child: Text(tr('清空'))),
                ]
              : [
                  TextButton(
                    onPressed: () => setState(
                      () => selected = everything ? {} : {for (final item in free) item.id},
                    ),
                    child: Text(everything ? tr('取消全选') : tr('全选')),
                  ),
                  TextButton(
                    onPressed: busy || chosen.isEmpty ? null : removeSelected,
                    child: Text(tr('删除所选（{count}）', {'count': chosen.length})),
                  ),
                  TextButton(onPressed: () => setState(() => selected = null), child: Text(tr('完成'))),
                ],
        ),
      ],
    );
  }
}

class _StorageRow extends StatelessWidget {
  const _StorageRow({
    super.key,
    required this.item,
    required this.selected,
    required this.onTap,
    required this.onKeep,
    required this.onRemove,
  });

  final StorageItem item;

  /// 不在多选时是 null。
  final bool? selected;
  final VoidCallback? onTap;
  final VoidCallback? onKeep;
  final VoidCallback? onRemove;

  String get _busyLabel => switch (item.kind) {
    StorageKind.wallpaper => tr('正在用'),
    StorageKind.other => tr('正在用'),
    StorageKind.download when item.path == null => tr('正在下载'),
    _ => tr('正在播放'),
  };

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final small = text.bodySmall;
    final account = item.kind == StorageKind.account;
    final plain = account || item.kind == StorageKind.app;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        borderRadius: BorderRadius.circular(NekoRadius.control),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.sm, NekoSpace.sm, NekoSpace.sm),
          child: Row(
            children: [
              if (selected case final selected?) ...[
                Checkbox(value: selected, onChanged: item.inUse ? null : (_) => onTap?.call()),
                const SizedBox(width: NekoSpace.xs),
              ],
              _picture(context),
              const SizedBox(width: NekoSpace.md),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: text.bodyLarge),
                    if (item.detail.isNotEmpty)
                      Tooltip(
                        message: item.path ?? '',
                        child: Text(item.detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: small),
                      ),
                    Text(
                      plain ? storageSizeLabel(item.size) : storageUsageLabel(item, DateTime.now()),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: small,
                    ),
                  ],
                ),
              ),
              if (item.inUse)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: NekoSpace.sm),
                  child: Text(_busyLabel, style: small?.copyWith(color: NekoPalette.of(context).accent)),
                ),
              if (selected == null) ...[
                if (onKeep != null)
                  IconButton(
                    tooltip: item.kept ? tr('取消保留') : tr('保留，自动清理时不删'),
                    isSelected: item.kept,
                    onPressed: onKeep,
                    color: item.kept ? colors.onSurface : colors.onSurfaceVariant,
                    icon: Icon(item.kept ? Icons.push_pin_rounded : Icons.push_pin_outlined, size: 20),
                  ),
                if (account)
                  TextButton(onPressed: onRemove, child: Text(tr('退出')))
                else if (item.kind != StorageKind.app && !item.inUse)
                  IconButton(
                    tooltip: tr('删除'),
                    onPressed: onRemove,
                    color: colors.onSurfaceVariant,
                    icon: const Icon(Icons.delete_outline_rounded, size: 20),
                  ),
              ] else if (item.kept)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: NekoSpace.sm),
                  child: Icon(Icons.push_pin_rounded, size: 18, color: colors.onSurfaceVariant),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _picture(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    if (item case StorageItem(kind: StorageKind.wallpaper, :final path?)) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(NekoRadius.cover),
        child: Image.file(
          File(path),
          width: 72,
          height: 44,
          cacheWidth: 216,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => ColoredBox(
            color: colors.surfaceContainerHighest,
            child: const SizedBox(width: 72, height: 44, child: Icon(Icons.broken_image_outlined, size: 20)),
          ),
        ),
      );
    }
    if (item.song != null || item.image != null) return Artwork(size: 44, url: item.image, label: item.title);
    final icon = switch ((item.kind, item.id)) {
      (StorageKind.download, _) => switch (item.title.split('.').last.toLowerCase()) {
        'mp4' || 'mkv' || 'webm' || 'mov' => Icons.movie_outlined,
        'mp3' || 'flac' || 'm4a' || 'wav' || 'ogg' => Icons.audio_file_outlined,
        'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' => Icons.image_outlined,
        _ => Icons.insert_drive_file_outlined,
      },
      (_, 'updates') => Icons.system_update_alt_rounded,
      (_, 'logs') => Icons.article_outlined,
      (_, 'web') => Icons.lyrics_outlined,
      (_, 'data') => Icons.library_music_outlined,
      _ => storageKindIcon(item.kind),
    };
    return Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(
        color: colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(NekoRadius.cover),
      ),
      child: Icon(icon, size: 22, color: colors.onSurfaceVariant),
    );
  }
}
