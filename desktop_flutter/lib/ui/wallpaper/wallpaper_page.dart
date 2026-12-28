import 'dart:async';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../../appearance_controller.dart';
import '../../cloud/cloud_files_client.dart';
import '../../i18n/tr.dart';
import '../../wallpaper/wallpaper.dart';
import '../../wallpaper/wallpaper_library.dart';
import '../neko_theme.dart';
import '../widgets/empty_state.dart';
import '../widgets/page_layout.dart';
import '../widgets/settings_list.dart';
import 'wallpaper_dialogs.dart';
import 'wallpaper_tile.dart';

/// 壁纸库：正在用的、随机怎么换、本站的和自己的。
class WallpaperPage extends StatefulWidget {
  const WallpaperPage({super.key, required this.appearance, this.pick, this.onPublicLibrary});
  final AppearanceController appearance;

  /// 选文件；测试里换掉。
  final Future<List<String>> Function()? pick;

  /// 去公开文件库下载；空的就不显示入口。
  final VoidCallback? onPublicLibrary;

  @override
  State<WallpaperPage> createState() => _WallpaperPageState();
}

class _WallpaperPageState extends State<WallpaperPage> {
  WallpaperLibrary get _library => widget.appearance.wallpapers;
  late WallpaperSide _side = _library.side;
  bool _mine = false;

  /// 本站分类，0 是全部。
  int _category = 0;
  bool _adding = false;

  @override
  void initState() {
    super.initState();
    unawaited(_open());
  }

  Future<void> _open() async {
    await _library.start();
    if (!mounted) return;
    if (_library.mine.isNotEmpty && _library.range == WallpaperLibrary.rangeMine) setState(() => _mine = true);
    unawaited(_library.loadCatalog().catchError((Object _) {}));
    if (!_library.signedIn) return;
    try {
      await _library.syncCloud();
    } on Object catch (failure) {
      // 没绑定、没网都不影响用本机的；只在看「我的」时说一声
      if (mounted && _mine) _snack(wallpaperError(failure));
    }
  }

  void _snack(String text) {
    if (!mounted) return;
    // 新的直接顶掉旧的：刚复制完链接就取消分享，不该还排着「已复制」
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  Future<List<String>> _pickFiles() async {
    final files = await openFiles(
      acceptedTypeGroups: [
        XTypeGroup(
          label: tr('图片和视频'),
          extensions: const [...WallpaperLibrary.imageTypes, ...WallpaperLibrary.videoTypes],
        ),
      ],
    );
    return [for (final file in files) file.path];
  }

  Future<void> _add() async {
    final List<String> files;
    try {
      files = await (widget.pick ?? _pickFiles)();
    } on Object {
      return _snack(tr('无法选择文件，请检查文件权限。'));
    }
    if (files.isEmpty || !mounted) return;
    var cloud = false;
    if (_library.signedIn) {
      final choice = await showDialog<bool>(
        context: context,
        builder: (context) => AddWallpaperDialog(paths: files),
      );
      if (choice == null || !mounted) return;
      cloud = choice;
    }
    setState(() => _adding = true);
    Wallpaper? last;
    String? problem;
    for (final path in files) {
      try {
        final added = last = await _library.importFile(path);
        if (cloud && !added.inCloud) unawaited(_upload(added));
      } on Object catch (failure) {
        problem = wallpaperError(failure);
      }
    }
    if (!mounted) return;
    setState(() {
      _adding = false;
      if (last != null) {
        _mine = true;
        _side = last.side;
      }
    });
    if (problem != null) _snack(problem);
  }

  Future<bool> _upload(Wallpaper wallpaper) async {
    try {
      await _library.upload(wallpaper);
      _snack(tr('「{name}」已存到云端', {'name': wallpaper.title}));
      return true;
    } on Object catch (failure) {
      _snack(tr('没存到云端：{reason}', {'reason': wallpaperError(failure)}));
      return false;
    }
  }

  Future<void> _openShare() async {
    final token = await showDialog<String>(context: context, builder: (_) => const OpenWallpaperShareDialog());
    if (token == null || !mounted) return;
    final saved = await saveSharedWallpaper(context, _library, token);
    if (saved == null || !mounted) return;
    setState(() {
      _mine = true;
      _side = saved.side;
    });
  }

  Future<void> _details(Wallpaper wallpaper) => showDialog<void>(
    context: context,
    builder: (_) => WallpaperDialog(library: _library, wallpaper: wallpaper, onUpload: _upload, onMessage: _snack),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([_library, widget.appearance]),
    builder: (context, _) {
      final narrow = MediaQuery.sizeOf(context).width < 720;
      return DetailPage(
        title: tr('壁纸库'),
        maxWidth: 1080,
        actions: [
          if (_library.signedIn)
            narrow
                ? IconButton(onPressed: _openShare, tooltip: tr('打开分享'), icon: const Icon(Icons.link_rounded))
                : TextButton.icon(
                    onPressed: _openShare,
                    icon: const Icon(Icons.link_rounded, size: 18),
                    label: Text(tr('打开分享')),
                  ),
          const SizedBox(width: NekoSpace.xs),
          FilledButton.icon(
            onPressed: _adding ? null : _add,
            icon: const Icon(Icons.add_rounded, size: 18),
            label: Text(tr('从本机添加')),
          ),
        ],
        children: [
          _current(),
          _rules(),
          if (_library.mine.any((item) => item.video) || widget.appearance.wallpaperVideo != null) _videoRules(),
          _browse(),
        ],
      );
    },
  );

  Widget _current() {
    final busy = _library.busy || _adding;
    return SettingsSection(
      title: tr('正在使用'),
      description: tr('横屏和竖屏各一张，按窗口的形状自动选；只有一张时两边都用它。'),
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(NekoSpace.lg),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: NekoSpace.lg,
                runSpacing: NekoSpace.md,
                children: [
                  for (final side in WallpaperSide.values)
                    CurrentWallpaper(
                      library: _library,
                      side: side,
                      onTap: switch (_library.current(side)) {
                        final wallpaper? => () => _details(wallpaper),
                        null => null,
                      },
                    ),
                ],
              ),
              const SizedBox(height: NekoSpace.lg),
              Wrap(
                spacing: NekoSpace.sm,
                runSpacing: NekoSpace.sm,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: busy ? null : _library.next,
                    icon: const Icon(Icons.shuffle_rounded, size: 18),
                    label: Text(tr('随机换一张')),
                  ),
                  if (_library.showing != null)
                    TextButton(onPressed: _library.stop, child: Text(tr('恢复纯色背景'))),
                ],
              ),
              if (_library.error case final error?) ...[
                const SizedBox(height: NekoSpace.md),
                InlineNotice(error, error: true),
              ],
            ],
          ),
        ),
        if (busy) LinearProgressIndicator(value: _adding ? null : _library.progress),
      ],
    );
  }

  Widget _chips<T>(List<(T, String)> options, T selected, ValueChanged<T> onSelected) => Wrap(
    spacing: NekoSpace.sm,
    runSpacing: NekoSpace.sm,
    children: [
      for (final (value, label) in options)
        ChoiceChip(label: Text(label), selected: value == selected, onSelected: (_) => onSelected(value)),
    ],
  );

  Widget _rules() {
    final ranges = [
      (WallpaperLibrary.rangeAll, tr('纯随机')),
      for (final category in _library.catalog.categories) ('c${category.id}', category.name),
      (WallpaperLibrary.rangeMine, tr('我的壁纸库')),
    ];
    final known = ranges.any((item) => item.$1 == _library.range);
    return SettingsSection(
      title: tr('随机换壁纸'),
      children: [
        SettingsControlTile(
          title: tr('从哪里选'),
          subtitle: tr('先用本机存着的，每天最多再下一张新的。'),
          child: _chips(
            ranges,
            known ? _library.range : WallpaperLibrary.rangeAll,
            (value) => _library.configure(range: value),
          ),
        ),
        SettingsControlTile(
          title: tr('自动更换'),
          subtitle: _library.change == WallpaperChange.off ? null : tr('自己选定一张后会变回「不换」。'),
          child: _chips(
            [
              (WallpaperChange.off, tr('不换')),
              (WallpaperChange.open, tr('每次打开')),
              (WallpaperChange.daily, tr('每天')),
            ],
            _library.change,
            (value) => _library.configure(change: value),
          ),
        ),
      ],
    );
  }

  Widget _videoRules() {
    final video = _library.video;
    return SettingsSection(
      title: tr('视频壁纸'),
      description: tr('窗口看不见、系统开着省电模式、正在看视频时会自动停下。播放视频壁纸会多用一些显卡。'),
      children: [
        SettingsSwitchTile(
          icon: Icons.movie_outlined,
          title: tr('播放视频壁纸'),
          subtitle: tr('关掉后只显示一帧静止的画面'),
          value: video.play,
          onChanged: (value) => _library.configure(video: _library.video.copyWith(play: value)),
        ),
        if (video.play) ...[
          SettingsControlTile(
            title: tr('最高帧率'),
            child: _chips(
              [for (final fps in WallpaperVideoOptions.fpsChoices) (fps, tr('{count} 帧', {'count': fps}))],
              video.fps,
              (value) => _library.configure(video: _library.video.copyWith(fps: value)),
            ),
          ),
          SettingsControlTile(
            title: tr('最高清晰度'),
            child: _chips(
              [for (final height in WallpaperVideoOptions.heightChoices) (height, '${height}p')],
              video.height,
              (value) => _library.configure(video: _library.video.copyWith(height: value)),
            ),
          ),
        ],
      ],
    );
  }

  Widget _browse() {
    final library = _library;
    final site = library.catalog.items.where((item) => _category == 0 || item.category == _category);
    final shown = (_mine ? library.mine : site).where((item) => item.side == _side).toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          spacing: NekoSpace.lg,
          runSpacing: NekoSpace.md,
          children: [
            SegmentedButton<bool>(
              segments: [
                ButtonSegment(value: false, label: Text(tr('本站提供'))),
                ButtonSegment(value: true, label: Text(tr('我的壁纸库'))),
              ],
              selected: {_mine},
              showSelectedIcon: false,
              onSelectionChanged: (value) => setState(() => _mine = value.first),
            ),
            SegmentedButton<WallpaperSide>(
              segments: [
                for (final side in WallpaperSide.values)
                  ButtonSegment(
                    value: side,
                    icon: Icon(
                      side == WallpaperSide.wide ? Icons.crop_landscape_rounded : Icons.crop_portrait_rounded,
                      size: 18,
                    ),
                    label: Text(side.label),
                  ),
              ],
              selected: {_side},
              showSelectedIcon: false,
              onSelectionChanged: (value) => setState(() => _side = value.first),
            ),
          ],
        ),
        if (!_mine && library.catalog.categories.isNotEmpty) ...[
          const SizedBox(height: NekoSpace.md),
          _chips(
            [(0, tr('全部')), for (final item in library.catalog.categories) (item.id, item.name)],
            _category,
            (value) => setState(() => _category = value),
          ),
        ],
        const SizedBox(height: NekoSpace.lg),
        if (shown.isEmpty) _empty() else WallpaperGrid(library: library, side: _side, items: shown, onOpen: _details),
      ],
    );
  }

  Widget _empty() {
    final library = _library;
    if (_mine) {
      final other = library.mine.isNotEmpty;
      return EmptyState(
        icon: Icons.wallpaper_rounded,
        title: other ? tr('没有{side}壁纸', {'side': _side.label}) : tr('还没有壁纸'),
        description: [
          tr('可以从本站提供的里选，也可以用自己的图片和视频。'),
          if (widget.onPublicLibrary != null) tr('公开文件库里也有大家分享的图，下载会消耗流量和你的下载额度。'),
        ].join('\n'),
        action: Wrap(
          alignment: WrapAlignment.center,
          spacing: NekoSpace.sm,
          runSpacing: NekoSpace.sm,
          children: [
            FilledButton.tonal(onPressed: () => setState(() => _mine = false), child: Text(tr('从本站选'))),
            OutlinedButton(onPressed: _adding ? null : _add, child: Text(tr('从本机添加'))),
            if (widget.onPublicLibrary case final open?)
              OutlinedButton(onPressed: open, child: Text(tr('去公开文件库下载'))),
          ],
        ),
      );
    }
    if (library.catalogLoading) {
      return const Padding(
        padding: EdgeInsets.all(NekoSpace.xxl),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (library.catalogError case final error?) {
      return EmptyState(
        icon: Icons.cloud_off_rounded,
        title: tr('没有加载出来'),
        description: error,
        action: FilledButton.tonal(
          onPressed: () => unawaited(library.loadCatalog(force: true).catchError((Object _) {})),
          child: Text(tr('重试')),
        ),
      );
    }
    return EmptyState(
      icon: Icons.wallpaper_rounded,
      title: tr('没有{side}壁纸', {'side': _side.label}),
      description: tr('换个分类，或者看看另一个方向的。'),
    );
  }
}

/// 收下别人分享的壁纸：先给看一眼，点了才存。返回存好的那张。
Future<Wallpaper?> saveSharedWallpaper(BuildContext context, WallpaperLibrary library, String token) async {
  void say(String text) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  try {
    final SharedCloudFile file = await library.peek(token);
    if (!context.mounted) return null;
    if (file.wallpaper == null) {
      say(tr('这个分享不是壁纸'));
      return null;
    }
    final accepted = await showDialog<bool>(
      context: context,
      builder: (_) => SharedWallpaperDialog(library: library, file: file),
    );
    if (accepted != true) return null;
    final saved = await library.save(token);
    say(tr('已存进我的壁纸库'));
    return saved;
  } on Object catch (failure) {
    say(wallpaperError(failure));
    return null;
  }
}
