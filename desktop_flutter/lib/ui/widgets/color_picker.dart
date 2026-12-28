import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../i18n/tr.dart';
import '../neko_theme.dart';

/// 常用颜色，取色窗口最上面那几排。
const pickerSwatches = [
  0xFFFFFFFF, 0xFFCAC2DC, 0xFF8A8894, 0xFF000000, 0xFFF0546E, 0xFFFF8C96, 0xFFFF7A45, 0xFFFFB03A, //
  0xFFFFE08A, 0xFF8BD450, 0xFF5EF0C0, 0xFF39E8FF, 0xFF4CA3FF, 0xFF82B1FF, 0xFFB388FF, 0xFFFF5FD2,
];

String colorHex(Color color) => '#${(color.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

/// 认「#F0546E」「f0546e」「#F56」；不像颜色就是 null。
Color? parseHex(String text) {
  var digits = text.trim().replaceFirst('#', '');
  if (digits.length == 3) digits = digits.split('').map((digit) => '$digit$digit').join();
  if (!RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(digits)) return null;
  return Color(0xFF000000 | int.parse(digits, radix: 16));
}

/// 选一个颜色。拖动时就通过 [onChanged] 告诉外面，好边看边调；取消时会再报一次原来的颜色。
Future<void> pickColor(BuildContext context, {required String title, required Color initial, required ValueChanged<Color> onChanged}) async {
  final kept = await showDialog<bool>(
    context: context,
    // 要能看到后面的预览
    barrierColor: Colors.black26,
    builder: (_) => _ColorDialog(title: title, initial: initial, onChanged: onChanged),
  );
  if (kept != true) onChanged(initial);
}

class _ColorDialog extends StatefulWidget {
  const _ColorDialog({required this.title, required this.initial, required this.onChanged});
  final String title;
  final Color initial;
  final ValueChanged<Color> onChanged;

  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late HSVColor color = HSVColor.fromColor(widget.initial.withValues(alpha: 1));
  late final hex = TextEditingController(text: colorHex(widget.initial));

  void _set(HSVColor next, {bool typed = false}) {
    setState(() => color = next);
    if (!typed) hex.text = colorHex(next.toColor());
    widget.onChanged(next.toColor());
  }

  @override
  void dispose() {
    hex.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final value = color.toColor();
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: NekoSpace.sm,
              runSpacing: NekoSpace.sm,
              children: [
                for (final argb in pickerSwatches)
                  Semantics(
                    button: true,
                    label: colorHex(Color(argb)),
                    selected: value.toARGB32() == argb,
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () => _set(HSVColor.fromColor(Color(argb))),
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: Color(argb),
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: value.toARGB32() == argb ? colors.primary : colors.outlineVariant,
                            width: value.toARGB32() == argb ? 3 : 1,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: NekoSpace.lg),
            _GradientSlider(
              label: tr('色相'),
              value: color.hue / 360,
              colors: [for (var hue = 0; hue <= 360; hue += 60) HSVColor.fromAHSV(1, hue % 360.0, 1, 1).toColor()],
              onChanged: (value) => _set(color.withHue((value * 360).clamp(0, 359.9))),
            ),
            _GradientSlider(
              label: tr('鲜艳'),
              value: color.saturation,
              colors: [color.withSaturation(0).toColor(), color.withSaturation(1).toColor()],
              onChanged: (value) => _set(color.withSaturation(value)),
            ),
            _GradientSlider(
              label: tr('明亮'),
              value: color.value,
              colors: [Colors.black, color.withValue(1).toColor()],
              onChanged: (value) => _set(color.withValue(value)),
            ),
            const SizedBox(height: NekoSpace.sm),
            Row(
              children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: value,
                    borderRadius: BorderRadius.circular(NekoRadius.control),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                ),
                const SizedBox(width: NekoSpace.md),
                Expanded(
                  child: TextField(
                    controller: hex,
                    decoration: InputDecoration(labelText: tr('颜色代码'), hintText: '#F0546E'),
                    inputFormatters: [LengthLimitingTextInputFormatter(7)],
                    onChanged: (text) {
                      final parsed = parseHex(text);
                      if (parsed != null) _set(HSVColor.fromColor(parsed), typed: true);
                    },
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('确定'))),
      ],
    );
  }
}

class _GradientSlider extends StatelessWidget {
  const _GradientSlider({required this.label, required this.value, required this.colors, required this.onChanged});
  final String label;
  final double value;
  final List<Color> colors;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(width: 52, child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
      Expanded(
        child: Stack(
          alignment: Alignment.center,
          children: [
            Container(
              height: 12,
              margin: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: colors),
                borderRadius: BorderRadius.circular(6),
              ),
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                activeTrackColor: Colors.transparent,
                inactiveTrackColor: Colors.transparent,
                thumbColor: Colors.white,
                overlayColor: Colors.white24,
                trackHeight: 12,
              ),
              child: Slider(value: value.clamp(0, 1), onChanged: onChanged, semanticFormatterCallback: (value) => '$label ${(value * 100).round()}%'),
            ),
          ],
        ),
      ),
    ],
  );
}

/// 设置里的一行颜色：点开取色。给了 [onEnd] 就能再加一个颜色变成渐变。
class ColorTile extends StatelessWidget {
  const ColorTile({super.key, required this.title, required this.color, required this.onChanged, this.end, this.onEnd, this.subtitle});
  final String title;
  final String? subtitle;
  final Color color;
  final ValueChanged<Color> onChanged;
  final Color? end;
  final ValueChanged<Color?>? onEnd;

  @override
  Widget build(BuildContext context) => ListTile(
    shape: const RoundedRectangleBorder(),
    contentPadding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg, vertical: 2),
    title: Text(title, style: Theme.of(context).textTheme.bodyLarge),
    subtitle: subtitle == null ? null : Text(subtitle!),
    onTap: () => pickColor(context, title: title, initial: color, onChanged: onChanged),
    trailing: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _Dot(color: color, label: title, onTap: () => pickColor(context, title: title, initial: color, onChanged: onChanged)),
        if (onEnd != null) ...[
          const SizedBox(width: NekoSpace.sm),
          if (end case final end?) ...[
            Icon(Icons.arrow_forward_rounded, size: 16, color: Theme.of(context).colorScheme.onSurfaceVariant),
            const SizedBox(width: NekoSpace.sm),
            _Dot(
              color: end,
              label: tr('渐变到'),
              onTap: () => pickColor(context, title: tr('渐变到'), initial: end, onChanged: onEnd!),
            ),
            IconButton(
              tooltip: tr('去掉渐变'),
              visualDensity: VisualDensity.compact,
              onPressed: () => onEnd!(null),
              icon: const Icon(Icons.close_rounded, size: 18),
            ),
          ] else
            TextButton(
              onPressed: () {
                final hsv = HSVColor.fromColor(color);
                onEnd!(hsv.withHue((hsv.hue + 40) % 360).toColor());
              },
              child: Text(tr('加渐变')),
            ),
        ],
      ],
    ),
  );
}

class _Dot extends StatelessWidget {
  const _Dot({required this.color, required this.label, required this.onTap});
  final Color color;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: '$label ${colorHex(color)}',
    child: InkWell(
      customBorder: const CircleBorder(),
      onTap: onTap,
      child: Container(
        width: 30,
        height: 30,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(color: Theme.of(context).colorScheme.outlineVariant, width: 1.5),
        ),
      ),
    ),
  );
}
