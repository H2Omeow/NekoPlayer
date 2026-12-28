import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../neko_theme.dart';
import '../video/video_download_dialog.dart' show SubtitleDownloadTile;
import '../widgets/settings_list.dart';

class SettingsGroup {
  const SettingsGroup(this.title, this.icon, this.children);

  final String title;
  final IconData icon;
  final List<Widget> children;
}

/// 点进去才看得到的设置：设置页那一项的名字 → 里面有哪些。搜索靠它找到子页里的东西，
/// 名字要和子页里显示的一字不差，`settings_browser_test.dart` 会核对。
Map<String, List<String>> settingsInside() => {
  tr('音效'): [tr('专业音效'), tr('均衡器'), tr('空间与动态'), tr('母带处理')],
  tr('主题与背景'): [
    tr('颜色模式'),
    tr('节日主题'),
    tr('界面字体'),
    tr('壁纸背景'),
    tr('壁纸库'),
    tr('播放页背景'),
  ],
  tr('环形频谱'): [
    tr('样式'),
    tr('颜色'),
    tr('条数'),
    tr('柔光'),
    tr('最高点'),
    tr('幅度'),
    tr('柔和程度'),
    tr('鼓点'),
    tr('慢慢旋转'),
  ],
  tr('桌面歌词与系统控制'): [
    tr('显示桌面歌词'),
    tr('锁定并允许鼠标穿透'),
    tr('双行显示'),
    tr('显示翻译'),
    tr('显示歌名'),
    tr('显示进度条'),
    tr('显示播放控制'),
    tr('歌词外观'),
    tr('托盘菜单'),
    tr('系统媒体控制'),
    tr('关闭窗口时最小化到托盘'),
  ],
  tr('性能与动态歌词'): [
    tr('界面性能模式'),
    tr('动态歌词画质'),
    tr('渲染比例'),
    tr('帧率上限'),
    tr('减少滤镜和背景动效'),
    tr('图形渲染器'),
    tr('视频兼容模式'),
  ],
  tr('扩展功能'): [tr('生成字幕和歌词'), tr('用哪个模型')],
};

/// 设置页的主体：左边选分类，右边是这一类；搜索时不分类，连子页里的一起找。
class SettingsBrowser extends StatefulWidget {
  const SettingsBrowser({super.key, required this.groups});

  final List<SettingsGroup> groups;

  @override
  State<SettingsBrowser> createState() => _SettingsBrowserState();
}

class _SettingsBrowserState extends State<SettingsBrowser> {
  final search = TextEditingController();
  int selected = 0;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  static (String, String?) _textOf(Widget tile) => switch (tile) {
    SettingsTile() => (tile.title, tile.subtitle),
    SettingsSwitchTile() => (tile.title, tile.subtitle),
    SettingsControlTile() => (tile.title, tile.subtitle),
    SubtitleDownloadTile() => (
      SubtitleDownloadTile.title,
      SubtitleDownloadTile.subtitle,
    ),
    _ => ('', null),
  };

  /// 每个词都要出现，先后不限。
  static bool _matches(List<String> words, String text) {
    final lower = text.toLowerCase();
    return words.every(lower.contains);
  }

  List<Widget> _find(
    SettingsGroup group,
    List<String> words,
    Map<String, List<String>> inside,
  ) => [
    for (final tile in group.children) ...[
      if (_textOf(tile) case (
        final title,
        final subtitle,
      ) when _matches(words, '$title ${subtitle ?? ''}'))
        tile,
      if (tile is SettingsTile && tile.onTap != null)
        for (final name in inside[tile.title] ?? const <String>[])
          if (_matches(words, name))
            SettingsTile(
              icon: tile.icon,
              title: name,
              subtitle: '${group.title} › ${tile.title}',
              onTap: () => SettingsMark.lookFor(name, tile.onTap!),
            ),
    ],
  ];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final groups = [
      for (final group in widget.groups)
        if (group.children.isNotEmpty) group,
    ];
    final current = groups[selected.clamp(0, groups.length - 1)];
    final words = search.text
        .toLowerCase()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    final field = Padding(
      padding: const EdgeInsets.only(bottom: NekoSpace.lg),
      child: TextField(
        controller: search,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          hintText: tr('搜索设置'),
          prefixIcon: const Icon(Icons.search_rounded),
          suffixIcon: search.text.isEmpty
              ? null
              : IconButton(
                  tooltip: tr('清空'),
                  onPressed: () => setState(search.clear),
                  icon: const Icon(Icons.close_rounded, size: 18),
                ),
        ),
      ),
    );
    if (words.isNotEmpty) {
      final inside = settingsInside();
      final found = [
        for (final group in groups)
          if (_find(group, words, inside) case final tiles
              when tiles.isNotEmpty)
            SettingsSection(title: group.title, children: tiles),
      ];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          field,
          if (found.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: NekoSpace.xxl),
              child: Text(
                tr('没有找到相关的设置'),
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
            ),
          ...found,
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, box) {
        final wide = box.maxWidth >= 680;
        final section = SettingsSection(
          key: ValueKey(current.title),
          title: wide ? current.title : null,
          children: current.children,
        );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            field,
            if (wide)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 184,
                    child: Column(
                      children: [
                        for (final (index, group) in groups.indexed)
                          Padding(
                            padding: const EdgeInsets.only(
                              bottom: NekoSpace.xs,
                            ),
                            child: ListTile(
                              dense: true,
                              selected: group == current,
                              selectedTileColor: colors.surfaceContainerHigh,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(
                                  NekoRadius.control,
                                ),
                              ),
                              leading: Icon(group.icon, size: 20),
                              title: Text(
                                group.title,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(
                                      color: group == current
                                          ? colors.primary
                                          : null,
                                    ),
                              ),
                              onTap: () => setState(() => selected = index),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: NekoSpace.xl),
                  Expanded(child: section),
                ],
              )
            else ...[
              Wrap(
                spacing: NekoSpace.sm,
                runSpacing: NekoSpace.sm,
                children: [
                  for (final (index, group) in groups.indexed)
                    ChoiceChip(
                      label: Text(group.title),
                      selected: group == current,
                      showCheckmark: false,
                      onSelected: (_) => setState(() => selected = index),
                    ),
                ],
              ),
              const SizedBox(height: NekoSpace.lg),
              section,
            ],
          ],
        );
      },
    );
  }
}
