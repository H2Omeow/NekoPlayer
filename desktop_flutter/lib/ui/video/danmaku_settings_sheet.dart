import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/video_settings.dart';
import '../neko_theme.dart';

/// 弹幕设置，从底部弹出。改动立即生效。
class DanmakuSettingsSheet extends StatefulWidget {
  const DanmakuSettingsSheet({super.key, required this.settings, required this.onChange, required this.onReset});

  final DanmakuSettings settings;
  final ValueChanged<DanmakuSettings> onChange;
  final VoidCallback onReset;

  @override
  State<DanmakuSettingsSheet> createState() => _SheetState();
}

class _SheetState extends State<DanmakuSettingsSheet> {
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
            style: Theme.of(
              context,
            ).textTheme.labelSmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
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
      labelStyle: TextStyle(fontSize: 12, color: selected ? colors.primary : colors.onSurfaceVariant),
    );
  }
}
