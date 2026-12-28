/// 看扩展名认文件是哪一类，选图标和做缩略图用。安卓端 FileKind.kt 里是同一份。
enum FileKind {
  audio('mp3 flac m4a wav ogg opus aac ape wma aiff aif alac dsf dff mid midi'),
  video('mp4 mkv webm mov avi flv wmv m4v ts mpg mpeg 3gp rmvb'),
  image('jpg jpeg png gif webp heic heif avif bmp svg tif tiff ico psd'),
  apk('apk xapk apks apkm aab'),
  program('exe msi appimage deb rpm dmg pkg appx msix ipa'),
  archive('zip 7z rar tar gz xz bz2 zst tgz cab lz4'),
  disc('iso img vhd vhdx vmdk qcow2 nds gba cia nsp xci'),
  document('doc docx odt rtf wps pages'),
  sheet('xls xlsx ods csv et numbers'),
  slides('ppt pptx odp dps key'),
  pdf('pdf'),
  book('epub mobi azw3 azw cbz cbr djvu'),
  text('txt md markdown log nfo tex'),
  lyrics('srt ass ssa vtt lrc ttml krc qrc yrc'),
  code(
    'json xml yml yaml toml ini cfg conf properties html htm css js mjs tsx jsx vue '
    'py java kt kts dart c h cpp hpp cs go rs rb php swift lua sql sh bat cmd ps1 gradle diff patch',
  ),
  font('ttf otf ttc woff woff2'),
  torrent('torrent'),
  other('');

  const FileKind(this._extensions);
  final String _extensions;

  static final _byExtension = {
    for (final kind in values)
      for (final extension in kind._extensions.split(' ')) extension: kind,
  }..remove('');

  /// 直接看得懂的文字，画开头几行。
  bool get readable => this == text || this == lyrics || this == code;

  /// 没有扩展名或者不认识时，看服务器说的大类。
  static FileKind of(String name, [String category = '']) {
    final dot = name.lastIndexOf('.');
    return _byExtension[dot < 0 ? '' : name.substring(dot + 1).toLowerCase()] ??
        switch (category) {
          'audio' => audio,
          'video' => video,
          'image' => image,
          _ => other,
        };
  }
}
