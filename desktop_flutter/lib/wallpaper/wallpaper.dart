import '../cloud/cloud_public.dart';
import '../i18n/tr.dart';

enum WallpaperKind { image, video }

/// 图从哪来：本站提供的、自己从本机加的、云端的（自己传的或别人分享的）。
enum WallpaperSource { site, local, cloud }

/// 横屏和竖屏各用一张。
enum WallpaperSide {
  wide('横屏'),
  tall('竖屏');

  const WallpaperSide(this._label);
  final String _label;
  String get label => tr(_label);
}

/// 一张壁纸。[id] 也用来当文件名，只含字母、数字、横线和下划线。
class Wallpaper {
  const Wallpaper({
    required this.id,
    required this.source,
    this.kind = WallpaperKind.image,
    this.name = '',
    this.width = 0,
    this.height = 0,
    this.duration = 0,
    this.size = 0,
    this.category = 0,
    this.url = '',
    this.thumb = '',
    this.cloudId = '',
    this.fileId = '',
    this.shared = false,
    this.label = '',
    this.labelId = 0,
    this.newLabel,
  });

  final String id;
  final WallpaperSource source;
  final WallpaperKind kind;
  final String name;
  final int width;
  final int height;

  /// 视频有多长，毫秒。
  final int duration;
  final int size;

  /// 本站分类，0 是没分类。
  final int category;

  /// 本站图片的地址，只有路径。
  final String url;

  /// 小图的地址，只有路径；自己从本机加的没有。
  final String thumb;

  /// 云端那一份的编号，空的就是只在本机。
  final String cloudId;

  /// 云存储里的文件编号，自己传的才有，有它才能分享。
  final String fileId;

  /// 正在分享。
  final bool shared;

  /// 分享时选的分类，编号和 [category] 是同一套；没分类时是空的。
  final String label;
  final int labelId;

  /// 新建的分类还在等审核，或者没通过。只在打开软件后和云端对过才知道，不存在本机。
  final NewCategory? newLabel;

  bool get video => kind == WallpaperKind.video;
  bool get inCloud => cloudId.isNotEmpty;

  /// 别人分享来的。
  bool get fromShare => inCloud && fileId.isEmpty;
  WallpaperSide get side => width > height ? WallpaperSide.wide : WallpaperSide.tall;
  String get title => name.isEmpty ? tr('壁纸') : name;

  Wallpaper copyWith({
    WallpaperSource? source,
    int? size,
    String? thumb,
    String? cloudId,
    String? fileId,
    bool? shared,
  }) => Wallpaper(
    id: id,
    source: source ?? this.source,
    kind: kind,
    name: name,
    width: width,
    height: height,
    duration: duration,
    size: size ?? this.size,
    category: category,
    url: url,
    thumb: thumb ?? this.thumb,
    cloudId: cloudId ?? this.cloudId,
    fileId: fileId ?? this.fileId,
    shared: shared ?? this.shared,
    label: label,
    labelId: labelId,
    newLabel: newLabel,
  );

  /// 云端说的分类，照着更新。
  Wallpaper labeled(String label, int labelId, NewCategory? newLabel) => Wallpaper(
    id: id,
    source: source,
    kind: kind,
    name: name,
    width: width,
    height: height,
    duration: duration,
    size: size,
    category: category,
    url: url,
    thumb: thumb,
    cloudId: cloudId,
    fileId: fileId,
    shared: shared,
    label: label,
    labelId: labelId,
    newLabel: newLabel,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'source': source.name,
    'kind': kind.name,
    'name': name,
    'width': width,
    'height': height,
    if (duration > 0) 'duration': duration,
    if (size > 0) 'size': size,
    if (category > 0) 'category': category,
    if (url.isNotEmpty) 'url': url,
    if (thumb.isNotEmpty) 'thumb': thumb,
    if (cloudId.isNotEmpty) 'cloudId': cloudId,
    if (fileId.isNotEmpty) 'fileId': fileId,
    if (shared) 'shared': true,
    if (label.isNotEmpty) 'label': label,
    if (labelId > 0) 'labelId': labelId,
  };

  /// 认不出来的返回 null。
  static Wallpaper? parse(Object? json) {
    if (json is! Map<String, dynamic>) return null;
    final id = json['id'];
    if (id is! String || !RegExp(r'^[A-Za-z0-9_-]{1,80}$').hasMatch(id)) return null;
    int number(String key) => switch (json[key]) {
      final num value when value.isFinite && value > 0 => value.toInt(),
      _ => 0,
    };
    String text(String key) => json[key] is String ? json[key] as String : '';
    return Wallpaper(
      id: id,
      source: WallpaperSource.values.asNameMap()[json['source']] ?? WallpaperSource.site,
      kind: WallpaperKind.values.asNameMap()[json['kind']] ?? WallpaperKind.image,
      name: text('name'),
      width: number('width'),
      height: number('height'),
      duration: number('duration'),
      size: number('size'),
      category: number('category'),
      url: sitePath(text('url')),
      thumb: sitePath(text('thumb')),
      cloudId: text('cloudId'),
      fileId: text('fileId'),
      shared: json['shared'] == true,
      label: text('label'),
      labelId: number('labelId'),
    );
  }

  /// 只收本站壁纸目录下的路径，别的地址一律不要。
  static String sitePath(String value) =>
      RegExp(r'^/cloud/wallpapers/[A-Za-z0-9_/-]+\.jpg$').hasMatch(value) && !value.contains('//') ? value : '';
}

/// 本站提供的壁纸和分类。
class WallpaperCatalog {
  const WallpaperCatalog(this.categories, this.items);
  static const empty = WallpaperCatalog([], []);

  final List<({int id, String name})> categories;
  final List<Wallpaper> items;

  Map<String, dynamic> toJson() => {
    'categories': [
      for (final item in categories) {'id': item.id, 'name': item.name},
    ],
    'items': [for (final item in items) item.toJson()],
  };

  /// 服务器给的和存在本机的都走这里；服务器给的编号不带前缀。
  static WallpaperCatalog parse(Map<String, dynamic> json) {
    final categories = json['categories'], items = json['items'];
    if (items is! List) throw const FormatException('wallpapers');
    return WallpaperCatalog(
      [
        if (categories is List)
          for (final row in categories.whereType<Map<String, dynamic>>())
            if (row case {'id': final int id, 'name': final String name} when id > 0) (id: id, name: name),
      ],
      [
        for (final row in items.whereType<Map<String, dynamic>>())
          if (Wallpaper.parse({...row, 'id': _siteId('${row['id']}'), 'source': 'site', 'kind': 'image'}) case final item?
              when item.url.isNotEmpty && item.width > 0 && item.height > 0)
            item,
      ],
    );
  }

  static String _siteId(String id) => id.startsWith('site-') ? id : 'site-$id';
}
