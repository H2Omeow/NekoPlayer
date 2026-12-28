import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as paths;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/library_store.dart';
import 'wallpaper.dart';

/// 本机存着的一张壁纸。
class CachedWallpaper {
  const CachedWallpaper({
    required this.wallpaper,
    required this.path,
    required this.bytes,
    required this.usedAt,
    this.poster,
    this.kept = false,
    this.inUse = false,
  });

  final Wallpaper wallpaper;
  final String path;

  /// 视频不能放的时候显示的那一帧。
  final String? poster;
  final int bytes;
  final DateTime usedAt;

  /// 用户说过要留着，清空和自动清理都不删。
  final bool kept;

  /// 现在横屏或竖屏正用着它。
  final bool inUse;

  String get id => wallpaper.id;
  String get name => wallpaper.title;

  /// 只有本机这一份，删了就找不回来。
  bool get onlyCopy => wallpaper.source == WallpaperSource.local && !wallpaper.inCloud;

  /// 静止时显示的图。
  String? get still => wallpaper.video ? poster : path;

  CachedWallpaper _with({Wallpaper? wallpaper, DateTime? usedAt, bool? kept, bool? inUse}) => CachedWallpaper(
    wallpaper: wallpaper ?? this.wallpaper,
    path: path,
    poster: poster,
    bytes: bytes,
    usedAt: usedAt ?? this.usedAt,
    kept: kept ?? this.kept,
    inUse: inUse ?? this.inUse,
  );
}

/// 壁纸在本机的文件。随机到的、从云端下的放缓存目录，从本机加的放数据目录（系统清缓存时不会丢）。
///
/// 存储管理页用这四个：[list]、[remove]、[clear]、[setKept]。
class WallpaperCache extends ChangeNotifier {
  WallpaperCache({
    LibraryStore? store,
    Future<Directory> Function()? cacheRoot,
    Future<Directory> Function()? dataRoot,
    this.maxBytes,
  }) : _store = store ?? const _PreferencesStore(),
      _cacheRoot = cacheRoot ?? getApplicationCacheDirectory,
      _dataRoot = dataRoot ?? getApplicationSupportDirectory;

  /// 下载来的壁纸最多占这么多，超过就从最久没用的开始删。默认不限，由存储管理按用户的规则删。
  final int? maxBytes;

  final LibraryStore _store;
  final Future<Directory> Function() _cacheRoot;
  final Future<Directory> Function() _dataRoot;
  late final Directory _downloads;
  late final Directory _own;
  final _entries = <String, CachedWallpaper>{};
  final _thumbs = <String, Future<File?>>{};
  Set<String> _inUse = const {};
  Future<void>? _loading;
  Future<void> _writes = Future.value();
  bool _disposed = false;

  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    _downloads = Directory(paths.join((await _cacheRoot()).path, 'nekoplayer-wallpapers'));
    _own = Directory(paths.join((await _dataRoot()).path, 'wallpapers'));
    await Directory(paths.join(_downloads.path, 'thumbs')).create(recursive: true);
    await _own.create(recursive: true);
    try {
      final rows = jsonDecode(await _store.read() ?? '[]');
      for (final row in (rows as List).whereType<Map<String, dynamic>>()) {
        final wallpaper = Wallpaper.parse(row['wallpaper']);
        if (wallpaper == null) continue;
        final file = _file(wallpaper), poster = _posterFile(wallpaper);
        final stat = await file.stat();
        if (stat.type != FileSystemEntityType.file || stat.size == 0) continue;
        _entries[wallpaper.id] = CachedWallpaper(
          wallpaper: wallpaper,
          path: file.path,
          poster: wallpaper.video && await poster.exists() ? poster.path : null,
          bytes: stat.size,
          usedAt: DateTime.fromMillisecondsSinceEpoch((row['usedAt'] as num?)?.toInt() ?? 0),
          kept: row['kept'] == true,
        );
      }
    } on Object {
      // 清单坏了：下载过的重新下就好，用户自己加的文件还在目录里，不去动它
    }
    await _sweep();
    if (!_disposed) notifyListeners();
  }

  /// 下到一半的、清单里没有的下载文件，用不上了。
  Future<void> _sweep() async {
    final known = {
      for (final entry in _entries.values) ...[entry.path, ?entry.poster],
    };
    try {
      await for (final file in _downloads.list(followLinks: false)) {
        if (file is File && !known.contains(file.path) && _ours.hasMatch(paths.basename(file.path))) await file.delete();
      }
    } on FileSystemException {
      // 占用着的下次再清
    }
  }

  static final _ours = RegExp(r'^(site|cloud|local)-[A-Za-z0-9_-]+\.(image|video|poster|part)$');

  File _file(Wallpaper wallpaper) => File(
    paths.join(
      (wallpaper.source == WallpaperSource.local ? _own : _downloads).path,
      '${wallpaper.id}.${wallpaper.video ? 'video' : 'image'}',
    ),
  );
  File _posterFile(Wallpaper wallpaper) => File(paths.setExtension(_file(wallpaper).path, '.poster'));
  File _thumbFile(Wallpaper wallpaper) => wallpaper.source == WallpaperSource.local
      ? File(paths.setExtension(_file(wallpaper).path, '.thumb'))
      : File(paths.join(_downloads.path, 'thumbs', '${wallpaper.id}.jpg'));

  // ---------- 给存储管理页 ----------

  /// 每一张和它的大小，最近用过的在前。
  Future<List<CachedWallpaper>> list() async {
    await load();
    return items;
  }

  List<CachedWallpaper> get items =>
      _entries.values.toList()..sort((a, b) => b.usedAt.compareTo(a.usedAt));

  /// 下载来的一共占多少，不算用户自己从本机加的。
  int get downloadedBytes => _entries.values
      .where((entry) => entry.wallpaper.source != WallpaperSource.local)
      .fold(0, (sum, entry) => sum + entry.bytes);

  /// 删一张。正在用的也能删，壁纸会换成别的或变回纯色。
  Future<bool> remove(String id) async {
    await load();
    final entry = _entries[id];
    if (entry == null) return false;
    await _delete(entry);
    _changed();
    return true;
  }

  /// 清空，返回空出多少字节。留着的（[CachedWallpaper.kept]）、正在用的、只有本机这一份的不删。
  Future<int> clear() async {
    await load();
    var freed = 0;
    for (final entry in _entries.values.toList()) {
      if (entry.kept || entry.inUse || entry.onlyCopy) continue;
      await _delete(entry);
      freed += entry.bytes;
    }
    _thumbs.clear();
    await for (final file in Directory(paths.join(_downloads.path, 'thumbs')).list(followLinks: false)) {
      if (file is! File) continue;
      freed += await file.length();
      await file.delete();
    }
    _changed();
    return freed;
  }

  /// 标记要不要留着。
  Future<void> setKept(String id, bool kept) async {
    await load();
    final entry = _entries[id];
    if (entry == null || entry.kept == kept) return;
    _entries[id] = entry._with(kept: kept);
    _changed();
  }

  // ---------- 给壁纸库 ----------

  CachedWallpaper? operator [](String id) => _entries[id];
  bool has(String id) => _entries.containsKey(id);

  /// 没下完的先写在这里。
  File partFile(Wallpaper wallpaper) => File(paths.setExtension(_file(wallpaper).path, '.part'));

  /// 收下写好的文件；[from] 会被移走。
  Future<CachedWallpaper> put(Wallpaper wallpaper, File from, {Uint8List? poster, Uint8List? thumb}) async {
    await load();
    final file = _file(wallpaper);
    if (paths.equals(from.parent.path, file.parent.path)) {
      await from.rename(file.path);
    } else {
      // 别的盘不能直接改名；先复制成别的名字，断电也不会留下半张
      final part = partFile(wallpaper);
      await from.copy(part.path);
      await part.rename(file.path);
    }
    if (poster != null) await _posterFile(wallpaper).writeAsBytes(poster);
    if (thumb != null) {
      await _thumbFile(wallpaper).writeAsBytes(thumb);
      _thumbs.remove(wallpaper.id);
    }
    final bytes = await file.length();
    final entry = _entries[wallpaper.id] = CachedWallpaper(
      wallpaper: wallpaper.copyWith(size: bytes),
      path: file.path,
      poster: poster == null ? null : _posterFile(wallpaper).path,
      bytes: bytes,
      usedAt: DateTime.now(),
      kept: _entries[wallpaper.id]?.kept ?? false,
      inUse: _inUse.contains(wallpaper.id),
    );
    await _trim(entry.id);
    _changed();
    return entry;
  }

  /// 云端那份没了，本机这份就成了唯一一份，挪到不会被系统清掉的地方。
  Future<Wallpaper?> adopt(String id) async {
    final entry = _entries[id];
    if (entry == null) return null;
    final own = entry.wallpaper.copyWith(source: WallpaperSource.local, cloudId: '', fileId: '', shared: false);
    if (entry.wallpaper.source == WallpaperSource.local) {
      _entries[id] = entry._with(wallpaper: own);
      _changed();
      return own;
    }
    final poster = entry.poster == null ? null : await File(entry.poster!).readAsBytes();
    final thumb = _thumbFile(entry.wallpaper);
    final moved = await put(own, File(entry.path), poster: poster, thumb: await thumb.exists() ? await thumb.readAsBytes() : null);
    await _deleteFiles([entry.path, ?entry.poster]);
    return moved.wallpaper;
  }

  /// 云端编号之类变了，文件不动。
  void describe(Wallpaper wallpaper) {
    final entry = _entries[wallpaper.id];
    if (entry == null || entry.wallpaper.source != wallpaper.source) return;
    _entries[wallpaper.id] = entry._with(wallpaper: wallpaper);
    _changed();
  }

  /// 现在横屏、竖屏用的是哪几张。
  void use(Set<String> ids) {
    if (setEquals(ids, _inUse)) return;
    _inUse = ids;
    final now = DateTime.now();
    for (final entry in _entries.values.toList()) {
      final used = ids.contains(entry.id);
      if (used != entry.inUse) _entries[entry.id] = entry._with(inUse: used, usedAt: used ? now : null);
    }
    _changed();
  }

  /// 小图，看过一次就留在本机。拿不到时是 null。
  Future<File?> thumb(Wallpaper wallpaper, Future<void> Function(String url, File target) fetch) =>
      _thumbs[wallpaper.id] ??= () async {
        try {
          await load();
          final file = _thumbFile(wallpaper);
          if (await file.exists()) return file;
          if (wallpaper.thumb.isEmpty) {
            final still = _entries[wallpaper.id]?.still;
            return still == null ? null : File(still);
          }
          final part = File('${file.path}.part');
          await fetch(wallpaper.thumb, part);
          return await part.rename(file.path);
        } on Object {
          // 下次打开再试
          unawaited(Future(() => _thumbs.remove(wallpaper.id)));
          return null;
        }
      }();

  /// 下载来的超过上限时，从最久没用的开始删。
  Future<void> _trim(String except) async {
    final limit = maxBytes;
    if (limit == null) return;
    final old = items.reversed.where(
      (entry) =>
          entry.wallpaper.source != WallpaperSource.local && !entry.kept && !entry.inUse && entry.id != except,
    );
    for (final entry in old.toList()) {
      if (downloadedBytes <= limit) return;
      await _delete(entry);
    }
  }

  Future<void> _delete(CachedWallpaper entry) async {
    await _deleteFiles([
      entry.path,
      ?entry.poster,
      if (entry.wallpaper.source == WallpaperSource.local) _thumbFile(entry.wallpaper).path,
    ]);
    _entries.remove(entry.id);
    _thumbs.remove(entry.id);
  }

  Future<void> _deleteFiles(Iterable<String> files) async {
    for (final path in files) {
      final file = File(path);
      if (await file.exists()) await file.delete();
    }
  }

  void _changed() {
    final text = jsonEncode([
      for (final entry in _entries.values)
        {
          'wallpaper': entry.wallpaper.toJson(),
          'usedAt': entry.usedAt.millisecondsSinceEpoch,
          if (entry.kept) 'kept': true,
        },
    ]);
    _writes = _writes.then((_) => _store.write(text)).catchError((Object _) {});
    if (!_disposed) notifyListeners();
  }

  /// 测试里等写完。
  @visibleForTesting
  Future<void> get settled => _writes;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

class _PreferencesStore implements LibraryStore {
  const _PreferencesStore();
  static const _key = 'nekoplayer.flutter.wallpaper-cache.v1';

  @override
  Future<String?> read() => SharedPreferencesAsync().getString(_key);

  @override
  Future<void> write(String value) => SharedPreferencesAsync().setString(_key, value);
}
