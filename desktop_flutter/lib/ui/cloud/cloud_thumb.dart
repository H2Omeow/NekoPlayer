import 'dart:io';

import 'package:flutter/material.dart';

import '../../cloud/cloud_thumb_cache.dart';
import '../../cloud/file_kind.dart';
import '../neko_theme.dart';

/// 每一类的图标和颜色（色相），靠它们一眼分清。
(IconData, double?) _looks(FileKind kind) => switch (kind) {
  FileKind.audio => (Icons.music_note_outlined, 335),
  FileKind.video => (Icons.movie_outlined, 265),
  FileKind.image => (Icons.image_outlined, 190),
  FileKind.apk => (Icons.android_outlined, 135),
  FileKind.program => (Icons.terminal_outlined, 210),
  FileKind.archive => (Icons.folder_zip_outlined, 40),
  FileKind.disc => (Icons.album_outlined, 285),
  FileKind.document => (Icons.description_outlined, 215),
  FileKind.sheet => (Icons.table_chart_outlined, 150),
  FileKind.slides => (Icons.slideshow_outlined, 20),
  FileKind.pdf => (Icons.picture_as_pdf_outlined, 0),
  FileKind.book => (Icons.menu_book_outlined, 30),
  FileKind.text => (Icons.article_outlined, null),
  FileKind.lyrics => (Icons.subtitles_outlined, 315),
  FileKind.code => (Icons.code_outlined, 175),
  FileKind.font => (Icons.text_fields_outlined, 245),
  FileKind.torrent => (Icons.hub_outlined, 100),
  FileKind.other => (Icons.insert_drive_file_outlined, null),
};

/// 文件的缩略图；没有、还没加载好、加载不出来时是类型图标。
class FileThumb extends StatefulWidget {
  const FileThumb({super.key, required this.name, required this.category, required this.thumb, this.size = 44});
  final String name;
  final String category;
  final String thumb;
  final double size;

  @override
  State<FileThumb> createState() => _FileThumbState();
}

class _FileThumbState extends State<FileThumb> {
  late Future<File?>? _file = _find();

  Future<File?>? _find() => widget.thumb.isEmpty ? null : CloudThumbCache.shared.get(widget.thumb);

  @override
  void didUpdateWidget(FileThumb old) {
    super.didUpdateWidget(old);
    if (old.thumb != widget.thumb) _file = _find();
  }

  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: widget.size,
    child: ClipRRect(
      borderRadius: BorderRadius.circular(NekoRadius.cover),
      child: FutureBuilder(
        future: _file,
        builder: (context, snapshot) => switch (snapshot.data) {
          final file? => _picture(file),
          null => _icon(context),
        },
      ),
    ),
  );

  Widget _picture(File file) => Image(
    image: ResizeImage(
      FileImage(file),
      width: (widget.size * MediaQuery.devicePixelRatioOf(context)).round() * 2,
      policy: ResizeImagePolicy.fit,
    ),
    // 照片和视频铺满；图标、文档要看全
    fit: switch (FileKind.of(widget.name, widget.category)) {
      FileKind.image || FileKind.video || FileKind.audio => BoxFit.cover,
      _ => BoxFit.contain,
    },
    frameBuilder: (context, child, frame, loaded) => frame == null && !loaded ? _icon(context) : child,
    errorBuilder: (context, _, _) => _icon(context),
  );

  Widget _icon(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final (icon, hue) = _looks(FileKind.of(widget.name, widget.category));
    final tint = hue == null
        ? colors.onSurfaceVariant
        : HSLColor.fromAHSL(1, hue, 0.55, colors.brightness == Brightness.dark ? 0.72 : 0.4).toColor();
    return ColoredBox(
      color: tint.withValues(alpha: 0.14),
      child: Center(child: Icon(icon, size: widget.size * 0.55, color: tint)),
    );
  }
}
