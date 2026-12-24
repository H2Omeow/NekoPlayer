import 'dart:io';

import 'package:flutter/material.dart';

import '../appearance_controller.dart';
import '../diagnostics/frame_stats.dart';
import '../i18n/tr.dart';
import '../playback/desktop_renderer.dart';
import '../playback/desktop_video_controller.dart';
import '../performance_profile.dart';
import 'widgets/page_layout.dart';
import 'widgets/settings_list.dart';

class PerformanceSettingsPage extends StatelessWidget {
  const PerformanceSettingsPage({super.key});

  static const _fpsOptions = [30, 45, 60, 75, 90, 120, 144, 0];

  static String tierLabel(LyricsQualityTier tier) => switch (tier) {
    LyricsQualityTier.high => tr('高清'),
    LyricsQualityTier.balanced => tr('均衡'),
    LyricsQualityTier.power => tr('省电'),
    LyricsQualityTier.extreme => tr('极简'),
  };

  static String modeLabel(
    LyricsQualityMode mode,
    AppearanceController appearance,
  ) => switch (mode) {
    LyricsQualityMode.auto =>
      tr('自动（推荐：{tier}）', {
        'tier': tierLabel(appearance.device.recommendedLyricsTier),
      }),
    LyricsQualityMode.high => tr('高清'),
    LyricsQualityMode.balanced => tr('均衡'),
    LyricsQualityMode.power => tr('省电'),
    LyricsQualityMode.extreme => tr('极简'),
    LyricsQualityMode.custom => tr('自定义'),
  };

  static String fpsLabel(int fps) =>
      fps == 0 ? tr('无上限') : '$fps fps';

  static String profileLabel(LyricsQualityProfile profile) => [
    '${(profile.scale * 100).round()}%',
    fpsLabel(profile.fps),
    if (!profile.effects) tr('减少滤镜和背景动效'),
  ].join(' · ');

  Future<T?> choose<T>(
    BuildContext context,
    String title,
    List<(T, String)> options,
    T current,
  ) => showDialog<T>(
    context: context,
    builder: (context) => SimpleDialog(
      title: Text(title),
      children: [
        RadioGroup<T>(
          groupValue: current,
          onChanged: (value) => Navigator.pop(context, value),
          child: Column(
            children: [
              for (final option in options)
                RadioListTile<T>(value: option.$1, title: Text(option.$2)),
            ],
          ),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final appearance = AppearanceScope.maybeOf(context);
    if (appearance == null) {
      return const DetailPage(title: '', children: []);
    }
    final device = appearance.device;
    final profile = appearance.lyricsProfile;
    final performanceLabel = switch (appearance.performanceMode) {
      PerformanceMode.auto => tr('自动'),
      PerformanceMode.on => tr('开启'),
      PerformanceMode.off => tr('关闭'),
    };
    // 从设置推进来的子页，和其他子页一样用带返回按钮的标题栏
    return DetailPage(
      title: tr('性能与动态歌词'),
      children: [
        SettingsSection(
          title: tr('设备检测'),
          description: tr(
            '自动档会根据物理分辨率、显示缩放、屏幕刷新率和显卡选择；手动档可随时覆盖。',
          ),
          children: [
            SettingsTile(
              icon: Icons.monitor_rounded,
              title: tr('物理分辨率'),
              value: device.resolutionLabel,
            ),
            SettingsTile(
              icon: Icons.aspect_ratio_rounded,
              title: tr('显示缩放'),
              value: '${(device.devicePixelRatio * 100).round()}%',
            ),
            SettingsTile(
              icon: Icons.speed_rounded,
              title: tr('屏幕刷新率'),
              value: '${device.refreshRate.round()} Hz',
            ),
            if (device.gpu.isNotEmpty)
              SettingsTile(
                icon: Icons.memory_rounded,
                title: tr('显卡'),
                // 名字长，放在右边会被截断
                subtitle: [
                  device.gpu,
                  if (device.displayGpu.isNotEmpty && device.displayGpu != device.gpu)
                    tr('显示器接在 {gpu} 上，每一帧都要先传过去才能显示。', {'gpu': device.displayGpu}),
                ].join('\n'),
              ),
            if (FrameStats.summary case final frames?)
              SettingsTile(
                icon: Icons.timer_outlined,
                title: tr('画一帧的时间'),
                value: '${(frames.build + frames.raster).toStringAsFixed(1)} ms',
                subtitle: tr('最近 {count} 帧：界面 {build} ms，绘制 {raster} ms，较慢的 5% 超过 {slow} ms', {
                  'count': frames.count,
                  'build': frames.build.toStringAsFixed(1),
                  'raster': frames.raster.toStringAsFixed(1),
                  'slow': frames.slow.toStringAsFixed(1),
                }),
              ),
            SettingsTile(
              icon: Icons.auto_awesome_rounded,
              title: tr('自动建议'),
              value: tierLabel(device.recommendedLyricsTier),
            ),
          ],
        ),
        SettingsSection(
          title: tr('界面性能模式'),
          description: tr(
            '自动：4K 屏、显示缩放 200% 以上，或者核显带 2K 屏时打开。打开后模糊变弱，唱片不转，没有页面转场和歌词渐隐。',
          ),
          children: [
            SettingsTile(
              icon: Icons.tune_rounded,
              title: tr('界面性能模式'),
              value: performanceLabel,
              subtitle: appearance.performanceUiEnabled
                  ? tr('当前已降低模糊和转场开销')
                  : tr('当前使用完整界面效果'),
              onTap: () async {
                final value = await choose<PerformanceMode>(
                  context,
                  tr('界面性能模式'),
                  [
                    (PerformanceMode.auto, tr('自动')),
                    (PerformanceMode.on, tr('开启')),
                    (PerformanceMode.off, tr('关闭')),
                  ],
                  appearance.performanceMode,
                );
                if (value != null) appearance.updatePerformance(mode: value);
              },
            ),
          ],
        ),
        SettingsSection(
          title: tr('动态歌词画质'),
          description: tr(
            '渲染比例相对当前物理分辨率计算，100% 为原生。帧率是上限，实际帧率仍受显卡和屏幕刷新率限制。',
          ),
          children: [
            SettingsTile(
              icon: Icons.auto_fix_high_rounded,
              title: tr('动态歌词画质'),
              value: modeLabel(appearance.lyricsQualityMode, appearance),
              subtitle: profileLabel(profile),
              onTap: () async {
                final value = await choose<LyricsQualityMode>(
                  context,
                  tr('动态歌词画质'),
                  [
                    (
                      LyricsQualityMode.auto,
                      tr('自动（推荐：{tier}）', {
                        'tier': tierLabel(
                          device.recommendedLyricsTier,
                        ),
                      }),
                    ),
                    (LyricsQualityMode.high, tr('高清')),
                    (LyricsQualityMode.balanced, tr('均衡')),
                    (LyricsQualityMode.power, tr('省电')),
                    (LyricsQualityMode.extreme, tr('极简')),
                    (LyricsQualityMode.custom, tr('自定义')),
                  ],
                  appearance.lyricsQualityMode,
                );
                if (value != null) {
                  appearance.updateLyricsQuality(mode: value);
                }
              },
            ),
            if (appearance.lyricsQualityMode == LyricsQualityMode.custom) ...[
              SettingsControlTile(
                title: tr('渲染比例'),
                value: '${(appearance.lyricsScale * 100).round()}%',
                child: Slider(
                  min: .25,
                  max: 1.5,
                  divisions: 25,
                  value: appearance.lyricsScale,
                  onChanged: (value) =>
                      appearance.updateLyricsQuality(renderScale: value),
                ),
              ),
              SettingsTile(
                icon: Icons.speed_rounded,
                title: tr('帧率上限'),
                value: fpsLabel(appearance.lyricsFps),
                onTap: () async {
                  final value = await choose<int>(
                    context,
                    tr('帧率上限'),
                    [
                      for (final fps in _fpsOptions) (fps, fpsLabel(fps)),
                    ],
                    appearance.lyricsFps,
                  );
                  if (value != null) {
                    appearance.updateLyricsQuality(fps: value);
                  }
                },
              ),
              SettingsSwitchTile(
                icon: Icons.blur_off_rounded,
                title: tr('减少滤镜和背景动效'),
                subtitle: tr('关闭高成本模糊、阴影和装饰动画，适合低性能显卡'),
                value: !appearance.lyricsEffects,
                onChanged: (value) =>
                    appearance.updateLyricsQuality(effects: !value),
              ),
            ],
          ],
        ),
        if (Platform.isWindows)
          SettingsSection(
            title: tr('视频输出'),
            description: tr('播放视频卡顿、显卡占用高时可以调整这里。'),
            children: [
              ValueListenableBuilder<DesktopRenderer>(
                valueListenable: desktopRenderer,
                builder: (context, renderer, _) {
                  String label(DesktopRenderer value) => switch (value) {
                    DesktopRenderer.impeller => tr('Impeller（显卡负担更大）'),
                    DesktopRenderer.skia => tr('Skia（默认）'),
                  };
                  return SettingsTile(
                    icon: Icons.memory_rounded,
                    title: tr('图形渲染器'),
                    value: renderer == runningRenderer
                        ? label(renderer)
                        : '${label(renderer)} · ${tr('重启后生效')}',
                    onTap: () async {
                      final value = await choose<DesktopRenderer>(
                        context,
                        tr('图形渲染器'),
                        [
                          for (final option in DesktopRenderer.values)
                            (option, label(option)),
                        ],
                        renderer,
                      );
                      if (value != null) await setDesktopRenderer(value);
                    },
                  );
                },
              ),
              ValueListenableBuilder<bool>(
                valueListenable: videoOutputCompat,
                builder: (context, value, _) => SettingsSwitchTile(
                  icon: Icons.display_settings_outlined,
                  title: tr('视频兼容模式'),
                  subtitle: tr('仅在视频有声音但黑屏时打开。仍使用硬件解码，但画面会多绕一次内存，更耗资源；对之后打开的视频生效'),
                  value: value,
                  onChanged: (next) => setVideoOutputCompat(next),
                ),
              ),
            ],
          ),
      ],
    );
  }
}
