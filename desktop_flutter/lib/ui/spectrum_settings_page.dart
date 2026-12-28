import 'package:flutter/material.dart';

import '../appearance_controller.dart';
import '../i18n/tr.dart';
import '../player_controller.dart';
import '../spectrum/spectrum_settings.dart';
import 'neko_theme.dart';
import 'now_playing/spectrum_ring.dart';
import 'widgets/artwork.dart';
import 'widgets/color_picker.dart';
import 'widgets/page_layout.dart';
import 'widgets/settings_list.dart';

/// 环形频谱的设置，上面一直看得到效果。
class SpectrumSettingsPage extends StatelessWidget {
  const SpectrumSettingsPage({super.key, required this.player});
  final PlayerController player;

  @override
  Widget build(BuildContext context) {
    final appearance = AppearanceScope.maybeOf(context);
    if (appearance == null) return const DetailPage(title: '', children: []);
    final spectrum = appearance.spectrum;
    return ListenableBuilder(
      listenable: Listenable.merge([spectrum, player]),
      builder: (context, _) {
        final settings = spectrum.settings;
        final reduced = MediaQuery.disableAnimationsOf(context);
        final hidden = appearance.performanceUiEnabled || reduced;
        final preview = SizedBox(
          height: 240,
          child: Center(
            child: settings.enabled && !hidden
                ? SpectrumRing(
                    engine: player.engine,
                    settings: settings,
                    size: 230,
                    track: player.current,
                    demo: true,
                    cover: (size) => Artwork(size: size, track: player.current, radius: size),
                  )
                : Artwork(size: 170, track: player.current, radius: 170),
          ),
        );
        return Scaffold(
          appBar: AppBar(title: Text(tr('环形频谱'))),
          body: Column(
            children: [
              preview,
              Expanded(
                child: PanelPage(
                  maxWidth: 760,
                  children: [
                    const SizedBox(height: NekoSpace.sm),
                    SettingsSection(
                      description: hidden
                          ? (reduced ? tr('系统设置了减少动画，频谱不会显示。') : tr('性能模式开着，频谱不会显示。可以在「性能与动态歌词」里关掉性能模式。'))
                          : tr('在播放页的封面周围，跟着音乐跳动。'),
                      children: [
                        SettingsSwitchTile(
                          title: tr('显示环形频谱'),
                          value: settings.enabled,
                          onChanged: (value) => spectrum.update(settings.copyWith(enabled: value)),
                        ),
                      ],
                    ),
                    if (settings.enabled) ..._details(context, spectrum, settings),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  List<Widget> _details(BuildContext context, SpectrumController spectrum, SpectrumSettings settings) {
    void set(SpectrumSettings next) => spectrum.update(next);
    Widget chips<T>(List<T> values, T selected, String Function(T) name, ValueChanged<T> onSelected) => Wrap(
      spacing: NekoSpace.sm,
      runSpacing: NekoSpace.sm,
      children: [
        for (final value in values)
          ChoiceChip(label: Text(name(value)), selected: value == selected, onSelected: (_) => onSelected(value)),
      ],
    );
    return [
      SettingsSection(
        title: tr('样子'),
        children: [
          SettingsControlTile(
            title: tr('样式'),
            child: chips(SpectrumStyle.values, settings.style, spectrumStyleName, (value) => set(settings.copyWith(style: value))),
          ),
          SettingsControlTile(
            title: tr('颜色'),
            child: chips(SpectrumTheme.values, settings.theme, spectrumThemeName, (value) => set(settings.copyWith(theme: value))),
          ),
          if (settings.theme == SpectrumTheme.custom) ...[
            ColorTile(
              title: tr('低音的颜色'),
              color: settings.color,
              onChanged: (color) => set(spectrum.settings.copyWith(color: color)),
            ),
            ColorTile(
              title: tr('高音的颜色'),
              color: settings.colorEnd,
              onChanged: (color) => set(spectrum.settings.copyWith(colorEnd: color)),
            ),
          ],
          SettingsControlTile(
            title: tr('条数'),
            value: '${settings.bars * 2}',
            child: Slider(
              min: SpectrumSettings.minBars.toDouble(),
              max: SpectrumSettings.maxBars.toDouble(),
              divisions: 22,
              value: settings.bars.toDouble(),
              onChanged: (value) => set(settings.copyWith(bars: value.round())),
            ),
          ),
          SettingsSwitchTile(title: tr('柔光'), value: settings.glow, onChanged: (value) => set(settings.copyWith(glow: value))),
          SettingsSwitchTile(
            title: tr('最高点'),
            subtitle: tr('在刚才跳到的最高处停一下再落下'),
            value: settings.peaks,
            onChanged: (value) => set(settings.copyWith(peaks: value)),
          ),
        ],
      ),
      SettingsSection(
        title: tr('动作'),
        children: [
          SettingsControlTile(
            title: tr('幅度'),
            value: '${(settings.height * 100).round()}%',
            child: Slider(
              min: SpectrumSettings.minHeight,
              max: SpectrumSettings.maxHeight,
              divisions: 14,
              value: settings.height,
              onChanged: (value) => set(settings.copyWith(height: value)),
            ),
          ),
          SettingsControlTile(
            title: tr('柔和程度'),
            subtitle: tr('越小越灵敏，越大落得越慢'),
            value: '${(settings.smooth * 100).round()}%',
            child: Slider(divisions: 20, value: settings.smooth, onChanged: (value) => set(settings.copyWith(smooth: value))),
          ),
          SettingsSwitchTile(
            title: tr('鼓点'),
            subtitle: tr('鼓点来时整圈一起跳一下'),
            value: settings.beat,
            onChanged: (value) => set(settings.copyWith(beat: value)),
          ),
          SettingsSwitchTile(title: tr('慢慢旋转'), value: settings.rotate, onChanged: (value) => set(settings.copyWith(rotate: value))),
        ],
      ),
      SettingsSection(
        children: [
          SettingsSwitchTile(
            title: tr('在线歌曲也跟着真实的声音'),
            subtitle: tr('没有缓存的歌会多下载一遍，多用一份流量；关掉后改成柔和的起伏'),
            value: settings.online,
            onChanged: (value) => set(settings.copyWith(online: value)),
          ),
          SettingsTile(
            icon: Icons.restart_alt_rounded,
            title: tr('恢复默认'),
            onTap: () => set(const SpectrumSettings()),
          ),
        ],
      ),
    ];
  }
}
