import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as paths;

import '../../cloud/cloud_files_client.dart';
import '../../cloud/cloud_public.dart';
import '../../i18n/tr.dart';
import '../../wallpaper/wallpaper.dart';
import '../../wallpaper/wallpaper_library.dart';
import '../cloud/new_category.dart';
import '../neko_theme.dart';
import 'wallpaper_tile.dart';

/// 从本机添加时，问要不要同时存到云端。返回选了没有。
class AddWallpaperDialog extends StatefulWidget {
  const AddWallpaperDialog({super.key, required this.paths});
  final List<String> paths;

  @override
  State<AddWallpaperDialog> createState() => _AddWallpaperDialogState();
}

class _AddWallpaperDialogState extends State<AddWallpaperDialog> {
  bool _cloud = false;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('添加壁纸')),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.paths.length == 1
                ? paths.basename(widget.paths.first)
                : tr('已选 {count} 个文件', {'count': widget.paths.length}),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: NekoSpace.sm),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(tr('同时存到云端')),
            subtitle: Text(tr('占用你的云存储空间，换设备也能用，还能分享给别人。')),
            value: _cloud,
            onChanged: (value) => setState(() => _cloud = value ?? false),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
      FilledButton(onPressed: () => Navigator.pop(context, _cloud), child: Text(tr('添加'))),
    ],
  );
}

/// 贴上别人给的链接。返回里面的口令。
class OpenWallpaperShareDialog extends StatefulWidget {
  const OpenWallpaperShareDialog({super.key});

  @override
  State<OpenWallpaperShareDialog> createState() => _OpenWallpaperShareDialogState();
}

class _OpenWallpaperShareDialogState extends State<OpenWallpaperShareDialog> {
  final _text = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _submit() {
    final token = cloudShareToken(_text.text.trim());
    if (token == null) return setState(() => _error = tr('这不是 NekoPlayer 的分享链接'));
    Navigator.pop(context, token);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(tr('打开分享')),
    content: SizedBox(
      width: 420,
      child: TextField(
        controller: _text,
        autofocus: true,
        decoration: InputDecoration(labelText: tr('粘贴壁纸的分享链接'), errorText: _error),
        onChanged: (_) => _error == null ? null : setState(() => _error = null),
        onSubmitted: (_) => _submit(),
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
      FilledButton(onPressed: _submit, child: Text(tr('打开'))),
    ],
  );
}

String _facts(Wallpaper wallpaper, [int bytes = 0]) => [
  if (wallpaper.width > 0) '${wallpaper.width} × ${wallpaper.height}',
  if (wallpaper.video) wallpaperDuration(wallpaper.duration),
  if (bytes > 0) formatCloudBytes(bytes),
].join(' · ');

/// 大图留多高：小窗口里要给下面的文字和按钮留地方。
double _previewHeight(BuildContext context) =>
    math.min(360, math.max(140, MediaQuery.sizeOf(context).height - 380));

/// 别人分享来的，存之前看一眼。
class SharedWallpaperDialog extends StatelessWidget {
  const SharedWallpaperDialog({super.key, required this.library, required this.file});
  final WallpaperLibrary library;
  final SharedCloudFile file;

  @override
  Widget build(BuildContext context) {
    final info = file.wallpaper!;
    final preview = Wallpaper(
      // 只用来取小图，不进壁纸库
      id: 'share-${file.token}',
      source: WallpaperSource.cloud,
      kind: info.video ? WallpaperKind.video : WallpaperKind.image,
      name: paths.basenameWithoutExtension(file.name),
      width: info.width,
      height: info.height,
      duration: info.duration,
      thumb: Wallpaper.sitePath(info.thumb),
    );
    return AlertDialog(
      title: Text(tr('分享的壁纸')),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (preview.thumb.isNotEmpty) ...[
                ClipRRect(
                  borderRadius: BorderRadius.circular(NekoRadius.control),
                  child: SizedBox(
                    height: _previewHeight(context),
                    width: double.infinity,
                    child: WallpaperThumb(library: library, wallpaper: preview, fit: BoxFit.contain),
                  ),
                ),
                const SizedBox(height: NekoSpace.md),
              ],
              Text(preview.title, style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 2),
              Text(_facts(preview, file.size), style: Theme.of(context).textTheme.bodySmall),
              if (info.label.isNotEmpty)
                Text(tr('分类：{name}', {'name': tr(info.label)}), style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: NekoSpace.md),
              Text(tr('存进我的壁纸库，不占你的云存储空间。用的时候才下载，会用你自己的下载额度。')),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
        FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('存进壁纸库'))),
      ],
    );
  }
}

/// 一张壁纸的大图和能做的事。
class WallpaperDialog extends StatefulWidget {
  const WallpaperDialog({
    super.key,
    required this.library,
    required this.wallpaper,
    required this.onUpload,
    required this.onMessage,
  });
  final WallpaperLibrary library;
  final Wallpaper wallpaper;

  /// 存到云端，返回成功没有；提示由页面来说，关了这个窗口也能看到。
  final Future<bool> Function(Wallpaper wallpaper) onUpload;
  final ValueChanged<String> onMessage;

  @override
  State<WallpaperDialog> createState() => _WallpaperDialogState();
}

class _WallpaperDialogState extends State<WallpaperDialog> {
  bool _working = false;
  String? _error;

  WallpaperLibrary get _library => widget.library;

  /// 云端编号之类随时会变，每次都取最新的。
  Wallpaper get _now =>
      _library.mine.where((item) => item.id == widget.wallpaper.id).firstOrNull ??
      _library.cache[widget.wallpaper.id]?.wallpaper ??
      widget.wallpaper;

  Future<void> _use() async {
    setState(() => _working = true);
    final done = await _library.use(_now);
    if (!mounted) return;
    setState(() {
      _working = false;
      _error = done ? null : _library.error;
    });
    if (done) Navigator.pop(context);
  }

  Future<void> _run(Future<void> Function() work) async {
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      await work();
    } on Object catch (failure) {
      if (mounted) setState(() => _error = wallpaperError(failure));
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _share({bool again = false}) async {
    CategoryChoice? label;
    // 正在分享的只是再复制一次链接，不用再说明
    if (!_now.shared || again) {
      final accepted = await showDialog<({CategoryChoice? label})>(
        context: context,
        builder: (_) => ShareWallpaperDialog(wallpaper: _now, labels: _library.labels()),
      );
      if (accepted == null || !mounted) return;
      label = accepted.label;
    }
    await _run(() async {
      if (!_now.inCloud && !await widget.onUpload(_now)) return;
      await Clipboard.setData(ClipboardData(text: await _library.share(_now, label)));
      widget.onMessage(tr('分享链接已复制，取消分享前一直有效'));
    });
  }

  Future<void> _unshare() => _run(() async {
    await _library.unshare(_now);
    widget.onMessage(tr('已取消分享，链接失效了'));
  });

  Future<void> _remove() async {
    final now = _now;
    if (now.source != WallpaperSource.site) {
      final accepted = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(tr('删除壁纸')),
          content: Text(
            now.fromShare
                ? tr('从你的壁纸库里去掉「{name}」，分享的人那份不受影响。', {'name': now.title})
                : now.inCloud
                ? tr('本机和云端的「{name}」都会删掉，删了找不回来。分享出去的链接会失效，别人存的也看不到了。', {'name': now.title})
                : tr('确定删除「{name}」？只有本机这一份，删了找不回来。', {'name': now.title}),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('删除'))),
          ],
        ),
      );
      if (accepted != true || !mounted) return;
    }
    setState(() => _working = true);
    try {
      await _library.removeFromMine(now, cloud: now.inCloud);
      if (mounted) Navigator.pop(context);
    } on Object catch (failure) {
      if (!mounted) return;
      setState(() {
        _working = false;
        _error = wallpaperError(failure);
      });
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _library,
    builder: (context, _) {
      final text = Theme.of(context).textTheme;
      final wallpaper = _now;
      final entry = _library.cache[wallpaper.id];
      final own = _library.inMine(wallpaper.id);
      final using = WallpaperSide.values.any((side) => _library.current(side)?.id == wallpaper.id);
      final uploading = _library.uploading(wallpaper);
      final still = entry?.still;
      return AlertDialog(
        title: Text(wallpaper.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(NekoRadius.control),
                  child: SizedBox(
                    height: _previewHeight(context),
                    width: double.infinity,
                    child: still == null
                        ? WallpaperThumb(library: _library, wallpaper: wallpaper, fit: BoxFit.contain)
                        : ColoredBox(
                            color: Theme.of(context).colorScheme.surfaceContainerHigh,
                            child: wallpaperPicture(File(still), width: 1120, fit: BoxFit.contain),
                          ),
                  ),
                ),
                const SizedBox(height: NekoSpace.md),
                Text(_facts(wallpaper, entry?.bytes ?? wallpaper.size), style: text.bodySmall),
                if (_where(wallpaper) case final where?) Text(where, style: text.bodySmall),
                if (wallpaper.label.isNotEmpty)
                  Text(tr('分类：{name}', {'name': tr(wallpaper.label)}), style: text.bodySmall),
                if (wallpaper.newLabel case final note?) NewCategoryNote(note),
                if (_working || uploading != null) ...[
                  const SizedBox(height: NekoSpace.md),
                  LinearProgressIndicator(value: uploading ?? _library.progress),
                ],
                if (_error case final error?) ...[
                  const SizedBox(height: NekoSpace.md),
                  Text(error, style: text.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.error)),
                ],
                const SizedBox(height: NekoSpace.md),
                Wrap(
                  spacing: NekoSpace.sm,
                  runSpacing: NekoSpace.sm,
                  children: [
                    if (!own && wallpaper.source == WallpaperSource.site)
                      OutlinedButton.icon(
                        onPressed: () => _library.addToMine(wallpaper),
                        icon: const Icon(Icons.bookmark_add_outlined, size: 18),
                        label: Text(tr('加入我的壁纸库')),
                      ),
                    if (own && wallpaper.source == WallpaperSource.local && !wallpaper.inCloud && _library.signedIn)
                      OutlinedButton.icon(
                        onPressed: _working || uploading != null ? null : () => unawaited(widget.onUpload(wallpaper)),
                        icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                        label: Text(tr('存到云端')),
                      ),
                    if (own && wallpaper.source != WallpaperSource.site && !wallpaper.fromShare && _library.signedIn)
                      OutlinedButton.icon(
                        onPressed: _working || uploading != null ? null : _share,
                        icon: Icon(wallpaper.shared ? Icons.link_rounded : Icons.share_outlined, size: 18),
                        label: Text(wallpaper.shared ? tr('复制分享链接') : tr('分享')),
                      ),
                    if (own && wallpaper.shared && _library.signedIn) ...[
                      OutlinedButton.icon(
                        onPressed: _working ? null : () => _share(again: true),
                        icon: const Icon(Icons.sell_outlined, size: 18),
                        label: Text(tr('改分类')),
                      ),
                      OutlinedButton.icon(
                        onPressed: _working ? null : _unshare,
                        icon: const Icon(Icons.link_off_rounded, size: 18),
                        label: Text(tr('取消分享')),
                      ),
                    ],
                    if (own)
                      TextButton.icon(
                        onPressed: _working ? null : _remove,
                        icon: Icon(
                          wallpaper.source == WallpaperSource.site
                              ? Icons.bookmark_remove_outlined
                              : Icons.delete_outline_rounded,
                          size: 18,
                        ),
                        label: Text(wallpaper.source == WallpaperSource.site ? tr('移出我的壁纸库') : tr('删除')),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('关闭'))),
          FilledButton(
            onPressed: _working || using ? null : _use,
            child: Text(using ? tr('正在使用') : tr('设为壁纸')),
          ),
        ],
      );
    },
  );

  static String? _where(Wallpaper wallpaper) => wallpaper.source == WallpaperSource.site
      ? null
      : wallpaper.fromShare
      ? tr('别人分享的，不占你的云存储空间')
      : wallpaper.shared
      ? tr('已存到云端，正在分享')
      : wallpaper.inCloud
      ? tr('已存到云端')
      : tr('只存在本机');
}

/// 分享前说明对方存下来会怎样，顺便选分类。返回选的分类，里面是空的就是不改。
class ShareWallpaperDialog extends StatefulWidget {
  const ShareWallpaperDialog({super.key, required this.wallpaper, required this.labels});
  final Wallpaper wallpaper;

  /// 服务器还没有分类时是空的，不问。
  final Future<WallpaperLabels?> labels;

  @override
  State<ShareWallpaperDialog> createState() => _ShareWallpaperDialogState();
}

class _ShareWallpaperDialogState extends State<ShareWallpaperDialog> {
  late CategoryChoice _choice = CategoryChoice('${widget.wallpaper.labelId}');
  WallpaperLabels? _labels;

  @override
  void initState() {
    super.initState();
    unawaited(
      widget.labels.then((labels) {
        if (mounted) setState(() => _labels = labels);
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wallpaper = widget.wallpaper;
    final upload = !wallpaper.inCloud;
    final labels = _labels;
    final quota = labels?.quota;
    // 还在等审核的，没改动就别动它
    final same = !_choice.fresh && wallpaper.newLabel?.refused == false && _choice.id == '${wallpaper.labelId}';
    return AlertDialog(
      title: Text(tr('分享壁纸')),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: NekoSpace.md,
            children: [
              Text(tr('对方存进壁纸库后，用的是你云端的同一份文件，不占对方的空间。你删掉它，对方那份也会没有。')),
              Text(tr('链接一直有效，可以随时取消分享。')),
              if (upload) Text(tr('要先存到云端，占用你的云存储空间 {size}。', {'size': formatCloudBytes(wallpaper.size)})),
              if (labels != null) ...[
                Text(tr('分类'), style: Theme.of(context).textTheme.labelLarge),
                if (wallpaper.newLabel case final note?) NewCategoryNote(note),
                Wrap(
                  spacing: NekoSpace.sm,
                  runSpacing: NekoSpace.sm,
                  children: [
                    for (final (id, name) in [(0, tr('不分类')), for (final item in labels.items) (item.id, tr(item.name))])
                      ChoiceChip(
                        label: Text(name),
                        selected: !_choice.fresh && _choice.id == '$id',
                        onSelected: (_) => setState(() => _choice = CategoryChoice('$id')),
                      ),
                    if (quota != null)
                      ChoiceChip(
                        label: Text(tr('新建分类')),
                        selected: _choice.fresh,
                        onSelected: (_) =>
                            _choice.fresh ? null : setState(() => _choice = const CategoryChoice.create('')),
                      ),
                  ],
                ),
                if (_choice.fresh && quota != null)
                  NewCategoryFields(
                    choice: _choice,
                    onChanged: (choice) => setState(() => _choice = choice),
                    quota: quota,
                    hint: tr('审核通过后自动归过去，之前算不分类。'),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('取消'))),
        FilledButton(
          onPressed: _choice.fresh && (_choice.newName.isEmpty || (quota?.left ?? 0) <= 0)
              ? null
              : () => Navigator.pop(context, (label: labels == null || same ? null : _choice)),
          child: Text(upload ? tr('存到云端并复制链接') : tr('复制链接')),
        ),
      ],
    );
  }
}
