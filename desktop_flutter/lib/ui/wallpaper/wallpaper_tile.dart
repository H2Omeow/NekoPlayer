import 'dart:io';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../wallpaper/wallpaper.dart';
import '../../wallpaper/wallpaper_library.dart';
import '../neko_theme.dart';

/// 显示一个本机文件，读不出来时留空。
Widget wallpaperPicture(File file, {required int width, BoxFit fit = BoxFit.cover}) => Image(
  image: ResizeImage(FileImage(file), width: width, policy: ResizeImagePolicy.fit),
  fit: fit,
  gaplessPlayback: true,
  errorBuilder: (_, _, _) => const SizedBox(),
);

/// 小图；没有时留一块底色。
class WallpaperThumb extends StatefulWidget {
  const WallpaperThumb({super.key, required this.library, required this.wallpaper, this.fit = BoxFit.cover});
  final WallpaperLibrary library;
  final Wallpaper wallpaper;
  final BoxFit fit;

  @override
  State<WallpaperThumb> createState() => _WallpaperThumbState();
}

class _WallpaperThumbState extends State<WallpaperThumb> {
  late Future<File?> _file = widget.library.thumb(widget.wallpaper);

  @override
  void didUpdateWidget(WallpaperThumb old) {
    super.didUpdateWidget(old);
    if (old.wallpaper.id != widget.wallpaper.id) _file = widget.library.thumb(widget.wallpaper);
  }

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: Theme.of(context).colorScheme.surfaceContainerHigh,
    child: FutureBuilder(
      future: _file,
      builder: (context, snapshot) => switch (snapshot.data) {
        final file? => wallpaperPicture(file, width: 480, fit: widget.fit),
        null => const SizedBox.expand(),
      },
    ),
  );
}

/// 图上的小标记，深色底，放在哪张图上都看得清。
class _Badge extends StatelessWidget {
  const _Badge({this.icon, this.text});
  final IconData? icon;
  final String? text;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(NekoRadius.cover)),
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) Icon(icon, size: 14, color: Colors.white),
          if (icon != null && text != null) const SizedBox(width: NekoSpace.xs),
          if (text != null)
            Text(text!, style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.white)),
        ],
      ),
    ),
  );
}

String wallpaperDuration(int milliseconds) {
  final seconds = (milliseconds / 1000).round();
  return '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
}

class WallpaperGrid extends StatelessWidget {
  const WallpaperGrid({
    super.key,
    required this.library,
    required this.side,
    required this.items,
    required this.onOpen,
  });
  final WallpaperLibrary library;
  final WallpaperSide side;
  final List<Wallpaper> items;
  final ValueChanged<Wallpaper> onOpen;

  @override
  Widget build(BuildContext context) => GridView.builder(
    shrinkWrap: true,
    physics: const NeverScrollableScrollPhysics(),
    gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
      maxCrossAxisExtent: side == WallpaperSide.wide ? 260 : 170,
      mainAxisSpacing: NekoSpace.md,
      crossAxisSpacing: NekoSpace.md,
      childAspectRatio: side == WallpaperSide.wide ? 16 / 10 : 10 / 16,
    ),
    itemCount: items.length,
    itemBuilder: (context, index) => _tile(context, items[index]),
  );

  Widget _tile(BuildContext context, Wallpaper wallpaper) {
    final colors = Theme.of(context).colorScheme;
    final using = WallpaperSide.values.any((side) => library.current(side)?.id == wallpaper.id);
    final uploading = library.uploading(wallpaper);
    return Semantics(
      button: true,
      selected: using,
      label: wallpaper.title,
      child: Material(
        key: ValueKey(wallpaper.id),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(NekoRadius.control),
          side: using ? BorderSide(color: colors.primary, width: 2) : BorderSide.none,
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            WallpaperThumb(library: library, wallpaper: wallpaper),
            PositionedDirectional(
              start: NekoSpace.sm,
              bottom: NekoSpace.sm,
              child: Wrap(
                spacing: NekoSpace.xs,
                children: [
                  if (wallpaper.video)
                    _Badge(icon: Icons.play_arrow_rounded, text: wallpaperDuration(wallpaper.duration)),
                  if (wallpaper.fromShare)
                    const _Badge(icon: Icons.people_alt_outlined)
                  else if (wallpaper.inCloud)
                    const _Badge(icon: Icons.cloud_done_outlined),
                ],
              ),
            ),
            if (using)
              PositionedDirectional(
                end: NekoSpace.sm,
                top: NekoSpace.sm,
                child: CircleAvatar(
                  radius: 11,
                  backgroundColor: colors.primary,
                  child: Icon(Icons.check_rounded, size: 15, color: colors.onPrimary),
                ),
              ),
            if (uploading != null)
              Align(alignment: Alignment.bottomCenter, child: LinearProgressIndicator(value: uploading)),
            Material(
              type: MaterialType.transparency,
              child: InkWell(onTap: () => onOpen(wallpaper)),
            ),
          ],
        ),
      ),
    );
  }
}

/// 横屏或竖屏现在用的那张。
class CurrentWallpaper extends StatelessWidget {
  const CurrentWallpaper({super.key, required this.library, required this.side, this.onTap});
  final WallpaperLibrary library;
  final WallpaperSide side;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final wallpaper = library.current(side);
    final active = library.side == side;
    final narrow = MediaQuery.sizeOf(context).width < 600;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Material(
          color: colors.surfaceContainerHigh,
          clipBehavior: Clip.antiAlias,
          borderRadius: BorderRadius.circular(NekoRadius.control),
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              // 窄窗口里小一点，横竖两张才能并排
              height: narrow ? 112 : 144,
              width: side == WallpaperSide.wide ? (narrow ? 192 : 256) : (narrow ? 72 : 88),
              child: wallpaper == null
                  ? Center(child: Icon(Icons.wallpaper_rounded, color: colors.onSurfaceVariant))
                  : Stack(
                      fit: StackFit.expand,
                      children: [
                        WallpaperThumb(library: library, wallpaper: wallpaper),
                        if (wallpaper.video)
                          PositionedDirectional(
                            start: NekoSpace.sm,
                            bottom: NekoSpace.sm,
                            child: _Badge(icon: Icons.play_arrow_rounded, text: wallpaperDuration(wallpaper.duration)),
                          ),
                      ],
                    ),
            ),
          ),
        ),
        const SizedBox(height: NekoSpace.sm),
        Text(
          active ? tr('{side}（当前窗口）', {'side': side.label}) : side.label,
          style: text.bodySmall?.copyWith(color: active ? colors.onSurface : colors.onSurfaceVariant),
        ),
      ],
    );
  }
}
