import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../i18n/tr.dart';
import '../../storage/storage_rules.dart';
import '../neko_theme.dart';
import '../settings/settings_page.dart' show chooseOption;
import 'storage_labels.dart';

ButtonStyle _danger(BuildContext context) => FilledButton.styleFrom(
  backgroundColor: Theme.of(context).colorScheme.error,
  foregroundColor: Theme.of(context).colorScheme.onError,
);

Future<bool> confirmStorage(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: Text(body)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('取消'))),
          FilledButton(style: _danger(context), onPressed: () => Navigator.pop(context, true), child: Text(action)),
        ],
      ),
    ) ??
    false;

/// 整类清空。返回保留的要不要一起删；null 是不清了。
Future<bool?> confirmStorageClear(BuildContext context, {required StorageKind kind, required int kept}) {
  var all = false;
  return showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(tr('清空{name}？', {'name': storageKindLabel(kind)})),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(storageLossLabel(kind)),
              if (kept > 0) ...[
                const SizedBox(height: NekoSpace.sm),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: Text(tr('标了保留的 {count} 项也一起删', {'count': kept})),
                  value: all,
                  onChanged: (value) => setState(() => all = value == true),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
          FilledButton(
            style: _danger(context),
            onPressed: () => Navigator.pop(context, all),
            child: Text(tr('清空')),
          ),
        ],
      ),
    ),
  );
}

const _limits = [100, 256, 512, 1024, 2048, 5120, 10240];

/// 选上限（字节），0 是不限；null 是没改。
Future<int?> chooseStorageLimit(BuildContext context, int current) async {
  const custom = -1;
  final presets = {0, for (final limit in _limits) limit * storageMegabyte, current};
  final chosen = await chooseOption(context, tr('最多占用'), [
    for (final limit in presets.toList()..sort()) (limit, storageLimitLabel(limit)),
    (custom, tr('自定义')),
  ], current);
  if (chosen != custom || !context.mounted) return chosen;
  return showDialog<int>(context: context, builder: (_) => _LimitDialog(current));
}

class _LimitDialog extends StatefulWidget {
  const _LimitDialog(this.current);
  final int current;

  @override
  State<_LimitDialog> createState() => _LimitDialogState();
}

class _LimitDialogState extends State<_LimitDialog> {
  late bool gigabytes = widget.current >= 1024 * storageMegabyte;
  late final input = TextEditingController(text: _initial());

  String _initial() {
    if (widget.current <= 0) return '';
    final value = widget.current / _unit;
    return value == value.roundToDouble() ? '${value.round()}' : value.toStringAsFixed(1);
  }

  int get _unit => gigabytes ? 1024 * storageMegabyte : storageMegabyte;

  int? get _value {
    final number = double.tryParse(input.text.trim());
    if (number == null || !number.isFinite) return null;
    final bytes = (number * _unit).round();
    // 再小就什么也存不下，再大也没有意义
    return bytes < 10 * storageMegabyte || bytes > 10 * 1024 * 1024 * storageMegabyte ? null : bytes;
  }

  void _submit() {
    if (_value case final value?) Navigator.pop(context, value);
  }

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('最多占用')),
    content: SizedBox(
      width: 320,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextField(
              controller: input,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
              decoration: InputDecoration(
                errorText: input.text.isNotEmpty && _value == null ? tr('最少 10MB') : null,
              ),
              onChanged: (_) => setState(() {}),
              onSubmitted: (_) => _submit(),
            ),
          ),
          const SizedBox(width: NekoSpace.md),
          SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(value: false, label: Text('MB')),
              ButtonSegment(value: true, label: Text('GB')),
            ],
            selected: {gigabytes},
            onSelectionChanged: (value) => setState(() => gigabytes = value.single),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
      FilledButton(onPressed: _value == null ? null : _submit, child: Text(tr('确定'))),
    ],
  );
}

/// 看一张缓存的壁纸；[onUse] 为 null 时不能换上（已经在用）。
Future<void> showStorageWallpaper(BuildContext context, {required StorageItem item, VoidCallback? onUse}) =>
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(item.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(NekoRadius.card),
            child: Image.file(
              File(item.path!),
              cacheWidth: 1440,
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => Text(tr('这张图打不开了。')),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('关闭'))),
          if (onUse != null)
            FilledButton(
              onPressed: () {
                Navigator.pop(context);
                onUse();
              },
              child: Text(tr('设为背景')),
            ),
        ],
      ),
    );
