import 'package:flutter/material.dart';

import '../desktop_integration.dart';
import '../domain/library.dart';
import '../i18n/tr.dart';
import '../overlay/overlay_painter.dart';
import '../overlay/overlay_style.dart';
import 'neko_theme.dart';
import 'widgets/color_picker.dart';
import 'widgets/page_layout.dart';
import 'widgets/settings_list.dart';

/// 桌面歌词的外观：上面一直看得到效果，下面随便调。
class OverlayStylePage extends StatelessWidget {
  const OverlayStylePage({super.key, required this.integration});
  final DesktopIntegration integration;

  OverlayStyle get _style => integration.overlayStyle;

  /// 自己动过颜色和形状就不再算某一套配色了。
  void _change(OverlayStyle style, {bool look = true}) =>
      integration.configureOverlay(style: look ? style.copyWith(preset: '') : style);

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([integration, integration.player]),
    builder: (context, _) {
      final style = _style;
      return Scaffold(
        appBar: AppBar(title: Text(tr('桌面歌词外观'))),
        body: Column(
          children: [
            Padding(
              padding: EdgeInsets.symmetric(horizontal: pageGutter(context), vertical: NekoSpace.sm),
              child: OverlayPreview(integration: integration),
            ),
            Expanded(
              child: PanelPage(
                maxWidth: 760,
                children: [
                  const SizedBox(height: NekoSpace.sm),
                  SettingsSection(
                    title: tr('现成配色'),
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(NekoSpace.lg),
                        child: Wrap(
                          spacing: NekoSpace.md,
                          runSpacing: NekoSpace.md,
                          children: [
                            for (final preset in OverlayPreset.all)
                              _PresetCard(
                                preset: preset,
                                selected: style.preset == preset.id,
                                onTap: () => _change(style.withPreset(preset), look: false),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  SettingsSection(
                    title: tr('颜色'),
                    children: [
                      ColorTile(
                        title: tr('唱到的字'),
                        color: style.sung,
                        end: style.sungEnd,
                        onChanged: (color) => _change(_style.copyWith(sung: color)),
                        onEnd: (color) => _change(_style.copyWith(sungEnd: () => color)),
                      ),
                      ColorTile(
                        title: tr('没唱到的字'),
                        subtitle: tr('歌名和第二行也用这个颜色'),
                        color: style.idle,
                        end: style.idleEnd,
                        onChanged: (color) => _change(_style.copyWith(idle: color)),
                        onEnd: (color) => _change(_style.copyWith(idleEnd: () => color)),
                      ),
                      _slider(tr('描边粗细'), style.strokeWidth, 0, OverlayStyle.maxStroke, 12, (value) => _change(_style.copyWith(strokeWidth: value)), off: true),
                      if (style.strokeWidth > 0)
                        ColorTile(title: tr('描边颜色'), color: style.stroke, onChanged: (color) => _change(_style.copyWith(stroke: color))),
                      _slider(tr('阴影'), style.shadow, 0, OverlayStyle.maxShadow, 16, (value) => _change(_style.copyWith(shadow: value)), off: true),
                      if (style.shadow > 0)
                        ColorTile(title: tr('阴影颜色'), color: style.shadowColor, onChanged: (color) => _change(_style.copyWith(shadowColor: color))),
                    ],
                  ),
                  SettingsSection(
                    title: tr('背景'),
                    children: [
                      ColorTile(title: tr('背景颜色'), color: style.background, onChanged: (color) => _change(_style.copyWith(background: color))),
                      _slider(tr('背景浓度'), style.backgroundAlpha, 0, 1, 20, (value) => _change(_style.copyWith(backgroundAlpha: value)), percent: true, off: true),
                      _slider(tr('圆角'), style.radius, 0, OverlayStyle.maxRadius, 20, (value) => _change(_style.copyWith(radius: value))),
                    ],
                  ),
                  SettingsSection(
                    title: tr('文字'),
                    children: [
                      _slider(
                        tr('字号'), integration.fontSize, 18, DesktopIntegration.maxFontSize, 78, //
                        (value) => integration.configureOverlay(size: value),
                      ),
                      _slider(
                        tr('字体粗细'), style.weight / 100, 3, 9, 6, //
                        (value) => _change(_style.copyWith(weight: (value * 100).round()), look: false),
                        label: '${style.weight}',
                      ),
                      SettingsControlTile(
                        title: tr('字体'),
                        subtitle: tr('电脑上没有选中的字体时，用默认字体代替'),
                        child: _chips(OverlayFont.values, style.font, (font) => _change(_style.copyWith(font: font), look: false), {
                          OverlayFont.app: tr('跟随软件'),
                          OverlayFont.sans: tr('黑体'),
                          OverlayFont.serif: tr('宋体'),
                          OverlayFont.kai: tr('楷体'),
                        }),
                      ),
                      SettingsControlTile(
                        title: tr('对齐'),
                        child: _chips(OverlayAlign.values, style.align, (align) => _change(_style.copyWith(align: align), look: false), {
                          OverlayAlign.left: tr('靠左'),
                          OverlayAlign.center: tr('居中'),
                          OverlayAlign.right: tr('靠右'),
                        }),
                      ),
                    ],
                  ),
                  SettingsSection(
                    title: tr('窗口'),
                    children: [
                      _slider(tr('宽度'), style.width, OverlayStyle.minWidth, OverlayStyle.maxWidth, 64, (value) => _change(_style.copyWith(width: value), look: false)),
                      _slider(tr('整体不透明度'), integration.opacity, .25, 1, 15, (value) => integration.configureOverlay(alpha: value), percent: true),
                      if (integration.positioningAvailable)
                        SettingsTile(
                          icon: Icons.center_focus_strong_outlined,
                          title: tr('回到默认位置'),
                          subtitle: tr('歌词窗口找不到了，点这里放回来'),
                          onTap: integration.resetOverlayPosition,
                        ),
                      SettingsTile(
                        icon: Icons.restart_alt_rounded,
                        title: tr('恢复默认外观'),
                        onTap: () => integration.configureOverlay(style: const OverlayStyle(), size: 30, alpha: .9),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    },
  );

  static Widget _slider(
    String title,
    double value,
    double min,
    double max,
    int divisions,
    ValueChanged<double> onChanged, {
    bool percent = false,
    bool off = false,
    String? label,
  }) => SettingsControlTile(
    title: title,
    value: label ?? (off && value <= 0 ? tr('没有') : percent ? '${(value * 100).round()}%' : value == value.roundToDouble() ? '${value.round()}' : value.toStringAsFixed(1)),
    child: Slider(min: min, max: max, divisions: divisions, value: value.clamp(min, max), onChanged: onChanged),
  );

  static Widget _chips<T>(List<T> values, T selected, ValueChanged<T> onSelected, Map<T, String> names) => Wrap(
    spacing: NekoSpace.sm,
    runSpacing: NekoSpace.sm,
    children: [
      for (final value in values)
        ChoiceChip(label: Text(names[value]!), selected: value == selected, onSelected: (_) => onSelected(value)),
    ],
  );
}

/// 看效果用的例子：不放歌时也有逐字变色。
OverlayContent overlaySample(DesktopIntegration integration) => OverlayContent(
  title: tr('歌名 · 歌手'),
  line: '',
  words: [
    LyricWord(tr('这一句'), Duration.zero, const Duration(seconds: 1)),
    LyricWord(tr('正好唱到这里'), const Duration(seconds: 1), const Duration(seconds: 2)),
  ],
  second: integration.player.showTranslation ? tr('这里是翻译或者下一句') : tr('这里是下一句'),
  position: const Duration(milliseconds: 1900),
  duration: const Duration(seconds: 4),
  playing: true,
  twoLines: integration.player.doubleLyrics,
  showTitle: integration.overlayTitle,
  showProgress: integration.overlayProgress,
  showControls: integration.overlayControls,
);

/// 和真正的歌词窗口用同一份绘制代码，垫一张半明半暗的底，深色浅色背景上都看得出效果。
class OverlayPreview extends StatelessWidget {
  const OverlayPreview({super.key, required this.integration});
  final DesktopIntegration integration;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final painter = OverlayPainter(
        content: overlaySample(integration),
        style: integration.overlayStyle,
        fontSize: integration.fontSize,
        width: integration.overlayStyle.width,
        fontFamily: DefaultTextStyle.of(context).style.fontFamily,
        fallback: DesktopIntegration.overlayFallback,
      );
      return Semantics(
        label: tr('歌词效果预览'),
        image: true,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(NekoRadius.card),
          child: Container(
            height: 210,
            width: double.infinity,
            padding: const EdgeInsets.all(NekoSpace.md),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFFE9EEF6), Color(0xFF9DB4D6), Color(0xFF39456B), Color(0xFF14172A)],
                stops: [0, .35, .7, 1],
              ),
            ),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Opacity(
                opacity: integration.opacity,
                child: CustomPaint(size: Size(painter.width, painter.height), painter: _PreviewPainter(painter)),
              ),
            ),
          ),
        ),
      );
    },
  );
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter(this.overlay);
  final OverlayPainter overlay;

  @override
  void paint(Canvas canvas, Size size) {
    final edge = overlay.fillAt(overlay.content.position);
    final row = overlay.lineRow;
    void part(Path clip, {required bool sung}) {
      canvas
        ..save()
        // 两块要正好接上：边缘一柔化，半透明的背景上就会留一道缝
        ..clipPath(clip, doAntiAlias: false);
      overlay.paint(canvas, sung: sung);
      canvas.restore();
    }

    final lit = Path()..addRect(Rect.fromLTRB(0, row.top, edge, row.bottom));
    part(Path.combine(PathOperation.difference, Path()..addRect(Offset.zero & size), lit), sung: false);
    part(lit, sung: true);
  }

  @override
  bool shouldRepaint(_PreviewPainter old) => true;
}

class _PresetCard extends StatelessWidget {
  const _PresetCard({required this.preset, required this.selected, required this.onTap});
  final OverlayPreset preset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final painter = OverlayPainter(
      content: OverlayContent(
        words: [
          LyricWord(tr('唱到'), Duration.zero, const Duration(seconds: 1)),
          LyricWord(tr('这里'), const Duration(seconds: 1), const Duration(seconds: 1)),
        ],
        position: const Duration(seconds: 1),
        twoLines: false,
        showTitle: false,
        showProgress: false,
        showControls: false,
      ),
      style: preset.style,
      fontSize: 20,
      width: 124,
      fontFamily: DefaultTextStyle.of(context).style.fontFamily,
      fallback: DesktopIntegration.overlayFallback,
    );
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        borderRadius: BorderRadius.circular(NekoRadius.control),
        onTap: onTap,
        child: Container(
          width: 144,
          padding: const EdgeInsets.all(NekoSpace.sm),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(NekoRadius.control),
            border: Border.all(color: selected ? colors.primary : colors.outlineVariant, width: selected ? 2 : 1),
          ),
          child: Column(
            children: [
              Container(
                alignment: Alignment.center,
                height: 64,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(6),
                  gradient: const LinearGradient(colors: [Color(0xFF8FA6CC), Color(0xFF4A5680)]),
                ),
                child: CustomPaint(size: Size(painter.width, painter.height), painter: _PreviewPainter(painter)),
              ),
              const SizedBox(height: NekoSpace.xs),
              Text(preset.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelMedium),
            ],
          ),
        ),
      ),
    );
  }
}
