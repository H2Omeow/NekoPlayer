import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_danmaku_send.dart';
import '../neko_theme.dart';
import 'advanced_danmaku_layer.dart';

/// 发弹幕的样式：位置、字号、颜色、大会员渐变色。放在播放器那种深色浮层里。
class DanmakuStylePanel extends StatelessWidget {
  const DanmakuStylePanel({
    super.key,
    required this.style,
    required this.vip,
    required this.onChanged,
    required this.onCustomColor,
    required this.onExplainVip,
    required this.onAdvanced,
  });

  final DanmakuStyle style;
  final bool vip;
  final ValueChanged<DanmakuStyle> onChanged;
  final VoidCallback onCustomColor;

  /// 不是大会员时点了渐变色。
  final VoidCallback onExplainVip;
  final VoidCallback onAdvanced;

  @override
  Widget build(BuildContext context) {
    final label = Theme.of(context).textTheme.labelMedium?.copyWith(color: Colors.white60);
    Widget row(String name, List<Widget> children) => Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: label),
          const SizedBox(height: 6),
          Wrap(spacing: 6, runSpacing: 6, children: children),
        ],
      ),
    );
    final custom = !style.gradient && !danmakuColors.contains(style.color);
    return SizedBox(
      width: 264,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxHeight: 340),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 6),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              row(tr('位置'), [
                for (final (mode, name) in [(1, tr('滚动')), (5, tr('顶部')), (4, tr('底部'))])
                  _Choice(name, style.mode == mode, () => onChanged(style.copyWith(mode: mode))),
              ]),
              row(tr('字号'), [
                for (final (size, name) in [(18, tr('小')), (25, tr('标准')), (36, tr('大'))])
                  _Choice(name, style.size == size, () => onChanged(style.copyWith(size: size))),
              ]),
              row(tr('颜色'), [
                for (final color in danmakuColors)
                  ColorDot(
                    color: color,
                    selected: !style.gradient && style.color == color,
                    onTap: () => onChanged(style.copyWith(color: color, gradient: false)),
                  ),
                ColorDot(color: custom ? style.color : null, selected: custom, onTap: onCustomColor),
              ]),
              Row(
                children: [
                  Semantics(
                    button: true,
                    selected: style.gradient,
                    child: InkWell(
                      borderRadius: BorderRadius.circular(16),
                      onTap: vip ? () => onChanged(style.copyWith(gradient: !style.gradient)) : onExplainVip,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          gradient: const LinearGradient(colors: vipGradient),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: style.gradient ? Colors.white : Colors.transparent, width: 2),
                        ),
                        child: Text(
                          tr('大会员渐变色'),
                          style: Theme.of(context).textTheme.labelMedium?.copyWith(color: const Color(0xFF3A2030)),
                        ),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: TextButton(onPressed: onAdvanced, child: Text(tr('高级弹幕…'), maxLines: 1)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice(this.label, this.selected, this.onTap);

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    selected: selected,
    child: InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected ? Theme.of(context).colorScheme.primary : const Color(0x1FFFFFFF),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.labelMedium?.copyWith(
            color: selected ? Theme.of(context).colorScheme.onPrimary : Colors.white,
          ),
        ),
      ),
    ),
  );
}

/// 一个颜色；[color] 为空时是「自定义」的加号。
class ColorDot extends StatelessWidget {
  const ColorDot({super.key, required this.color, required this.selected, required this.onTap});

  final int? color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = this.color;
    final fill = color == null ? const Color(0x33888888) : Color(0xFF000000 | color);
    return Semantics(
      button: true,
      selected: selected,
      label: color == null ? tr('自定义颜色') : tr('颜色 {name}', {'name': hexColor(color)}),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: fill,
            shape: BoxShape.circle,
            border: Border.all(
              color: selected ? Theme.of(context).colorScheme.primary : const Color(0x66888888),
              width: selected ? 2 : 1,
            ),
          ),
          child: color == null
              ? const Icon(Icons.add, size: 16, color: Color(0xFFAAAAAA))
              : selected
              ? Icon(Icons.check, size: 14, color: fill.computeLuminance() > .45 ? Colors.black : Colors.white)
              : null,
        ),
      ),
    );
  }
}

String hexColor(int color) => '#${(color & 0xFFFFFF).toRadixString(16).toUpperCase().padLeft(6, '0')}';

/// 认 `#66CCFF`、`66ccff`，别的返回 null。
int? parseHexColor(String text) {
  final value = text.trim().replaceFirst('#', '');
  return RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(value) ? int.parse(value, radix: 16) : null;
}

/// 自定义颜色：调色相、鲜艳程度和明暗，或者直接填色号。取消返回 null。
Future<int?> pickDanmakuColor(BuildContext context, int initial) =>
    showDialog<int>(context: context, builder: (_) => _ColorDialog(initial: initial));

class _ColorDialog extends StatefulWidget {
  const _ColorDialog({required this.initial});

  final int initial;

  @override
  State<_ColorDialog> createState() => _ColorDialogState();
}

class _ColorDialogState extends State<_ColorDialog> {
  late HSVColor hsv = HSVColor.fromColor(Color(0xFF000000 | widget.initial));
  late final hex = TextEditingController(text: hexColor(widget.initial));

  @override
  void dispose() {
    hex.dispose();
    super.dispose();
  }

  void _slide(HSVColor next) => setState(() {
    hsv = next;
    hex.text = hexColor(next.toColor().toARGB32());
  });

  @override
  Widget build(BuildContext context) {
    final color = parseHexColor(hex.text);
    Widget slider(String label, double value, ValueChanged<double> onChanged) => Row(
      children: [
        SizedBox(width: 56, child: Text(label, style: Theme.of(context).textTheme.bodySmall)),
        Expanded(child: Slider(value: value.clamp(0.0, 1.0), onChanged: onChanged)),
      ],
    );
    return AlertDialog(
      title: Text(tr('自定义颜色')),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: color == null ? null : Color(0xFF000000 | color),
                      shape: BoxShape.circle,
                      border: Border.all(color: Theme.of(context).colorScheme.outline),
                    ),
                  ),
                  const SizedBox(width: NekoSpace.md),
                  Expanded(
                    child: TextField(
                      controller: hex,
                      decoration: InputDecoration(
                        labelText: tr('色号'),
                        errorText: color == null ? tr('要写成 #66CCFF 这样') : null,
                      ),
                      onChanged: (text) => setState(() {
                        final typed = parseHexColor(text);
                        if (typed != null) hsv = HSVColor.fromColor(Color(0xFF000000 | typed));
                      }),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: NekoSpace.md),
              slider(tr('色相'), hsv.hue / 360, (v) => _slide(hsv.withHue(v * 360))),
              slider(tr('鲜艳'), hsv.saturation, (v) => _slide(hsv.withSaturation(v))),
              slider(tr('明暗'), hsv.value, (v) => _slide(hsv.withValue(v))),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('取消'))),
        FilledButton(
          onPressed: color == null ? null : () => Navigator.of(context).pop(color),
          child: Text(tr('确定')),
        ),
      ],
    );
  }
}
