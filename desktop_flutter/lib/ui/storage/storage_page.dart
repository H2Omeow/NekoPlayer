import 'dart:async';

import 'package:flutter/material.dart';

import '../../appearance_controller.dart';
import '../../data/audio_cache.dart';
import '../../i18n/tr.dart';
import '../../player_controller.dart';
import '../../storage/storage_controller.dart';
import '../../storage/storage_rules.dart';
import '../neko_theme.dart';
import '../widgets/page_layout.dart';
import '../widgets/settings_list.dart';
import 'storage_kind_page.dart';
import 'storage_labels.dart';

/// 存储管理：一共占了多少、哪一类占得多。点进去看单项和设置自动清理。
class StoragePage extends StatefulWidget {
  const StoragePage({super.key, required this.storage, required this.player, this.cache, this.appearance});
  final StorageController storage;
  final PlayerController player;
  final AudioCache? cache;
  final AppearanceController? appearance;

  @override
  State<StoragePage> createState() => _StoragePageState();
}

class _StoragePageState extends State<StoragePage> {
  StorageController get storage => widget.storage;

  @override
  void initState() {
    super.initState();
    unawaited(storage.refresh());
  }

  void open(StorageKind kind) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => StorageKindPage(
        storage: storage,
        kind: kind,
        player: widget.player,
        cache: widget.cache,
        appearance: widget.appearance,
      ),
    ),
  );

  String summary(StorageKind kind) {
    if (storage.failed(kind)) return tr('没能读出来');
    final items = storage.items(kind);
    if (items == null) return tr('正在统计…');
    if (kind == StorageKind.app) return tr('软件和你存的数据');
    if (kind == StorageKind.account) {
      return items.isEmpty ? tr('没有登录') : items.map((item) => item.title).join(tr('、'));
    }
    return '${tr('{count} 项', {'count': items.length})} · ${storageRuleLabel(storage.rule(kind))}';
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: storage,
    builder: (context, _) {
      final text = Theme.of(context).textTheme;
      final colors = Theme.of(context).colorScheme;
      final brightness = Theme.of(context).brightness;
      final counting = storage.kinds.any((kind) => storage.items(kind) == null && !storage.failed(kind));
      return DetailPage(
        title: tr('存储管理'),
        children: [
          StorageNotice(storage),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(NekoSpace.xl),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(tr('一共占用'), style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant)),
                  Text(storageSizeLabel(storage.total), style: text.displaySmall),
                  const SizedBox(height: NekoSpace.lg),
                  StorageBar({for (final kind in storage.kinds) kind: storage.size(kind)}),
                  if (counting) ...[
                    const SizedBox(height: NekoSpace.sm),
                    Text(tr('正在统计…'), style: text.bodySmall),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: NekoSpace.xl),
          SettingsSection(
            children: [
              for (final kind in storage.kinds)
                ListTile(
                  shape: const RoundedRectangleBorder(),
                  contentPadding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg, vertical: 2),
                  leading: SizedBox(
                    width: 24,
                    child: Center(
                      child: Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(color: storageKindColor(kind, brightness), shape: BoxShape.circle),
                      ),
                    ),
                  ),
                  title: Text(storageKindLabel(kind), style: text.bodyLarge),
                  subtitle: Text(summary(kind), maxLines: 2, overflow: TextOverflow.ellipsis),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (storage.items(kind) != null)
                        Text(
                          storageSizeLabel(storage.size(kind)),
                          style: text.bodyMedium?.copyWith(
                            color: colors.onSurfaceVariant,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      const SizedBox(width: NekoSpace.xs),
                      Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
                    ],
                  ),
                  onTap: () => open(kind),
                ),
            ],
          ),
        ],
      );
    },
  );
}

/// 各类各占多少的分段条；名字和数字在下面的列表里，鼠标停在上面也会显示。
class StorageBar extends StatelessWidget {
  const StorageBar(this.sizes, {super.key});
  final Map<StorageKind, int> sizes;

  static const _height = 8.0, _gap = 2.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final total = sizes.values.fold(0, (total, size) => total + size);
    final shown = [
      for (final MapEntry(:key, :value) in sizes.entries)
        if (value > 0) (key, value),
    ];
    return ClipRRect(
      borderRadius: BorderRadius.circular(_height / 2),
      child: SizedBox(
        height: _height,
        child: shown.isEmpty
            ? ColoredBox(color: theme.colorScheme.onSurface.withValues(alpha: 0.08))
            : LayoutBuilder(
                builder: (context, constraints) {
                  // 再小的一段也留一个点，不然看不出有这一类
                  const least = 3.0;
                  final room = constraints.maxWidth - _gap * (shown.length - 1) - least * shown.length;
                  return Row(
                    children: [
                      for (final (index, (kind, size)) in shown.indexed) ...[
                        if (index > 0) const SizedBox(width: _gap),
                        Tooltip(
                          message:
                              '${storageKindLabel(kind)} ${storageSizeLabel(size)}'
                              ' (${(size / total * 100).toStringAsFixed(size * 100 < total ? 1 : 0)}%)',
                          child: ColoredBox(
                            color: storageKindColor(kind, theme.brightness),
                            child: SizedBox(
                              width: least + (room > 0 ? room * (size / total) : 0),
                              height: _height,
                            ),
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
      ),
    );
  }
}

/// 存储管理自己的记录出了问题时的提示。
class StorageNotice extends StatelessWidget {
  const StorageNotice(this.storage, {super.key});
  final StorageController storage;

  @override
  Widget build(BuildContext context) {
    if (storage.book.readable && !storage.book.saveFailed) return const SizedBox();
    return Padding(
      padding: const EdgeInsets.only(bottom: NekoSpace.lg),
      child: storage.book.readable
          ? InlineNotice(tr('设置没能存下来，请检查磁盘空间。'), error: true)
          : InlineNotice(
              tr('自动清理的设置读不出来，已经停下，不会自动删东西。'),
              error: true,
              action: TextButton(onPressed: storage.restart, child: Text(tr('重新开始'))),
            ),
    );
  }
}
