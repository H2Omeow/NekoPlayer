import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../cloud/cloud_transfers.dart';
import '../data/audio_cache.dart';
import '../diagnostics/crash_log.dart';
import '../player_controller.dart';
import '../video/bili_download.dart';
import '../wallpaper/wallpaper_cache.dart';
import 'storage_book.dart';
import 'storage_rules.dart';
import 'storage_shelves.dart';

/// 存储管理：每类占了多少、手动删、按规则自动清理。
class StorageController extends ChangeNotifier {
  StorageController({required this.book, required List<StorageShelf> shelves, this.cache, DateTime Function()? now})
    : _now = now ?? DateTime.now,
      _shelves = {for (final shelf in shelves) shelf.kind: shelf};

  final StorageBook book;

  /// 音乐缓存的上限要告诉它，太大的歌就不用存。
  final AudioCache? cache;
  final DateTime Function() _now;
  final Map<StorageKind, StorageShelf> _shelves;
  final Map<StorageKind, List<StorageItem>> _items = {};
  final Set<StorageKind> _failed = {};
  late final Future<void> _ready = _load();
  Future<void> _queue = Future.value();
  Timer? _first, _later;
  bool _disposed = false;

  Iterable<StorageKind> get kinds => StorageKind.values.where(_shelves.containsKey);

  /// 从大到小；还没数过时是 null。
  List<StorageItem>? items(StorageKind kind) => _items[kind];
  int size(StorageKind kind) => storageSize(_items[kind] ?? const []);
  int get total => kinds.fold(0, (total, kind) => total + size(kind));

  /// 这一类没数出来。
  bool failed(StorageKind kind) => _failed.contains(kind);
  StorageRule rule(StorageKind kind) => book.rule(kind);

  Future<void> _load() async {
    await book.load();
    _applyCapacity();
  }

  void _applyCapacity() => cache?.capacity = rule(StorageKind.music).limit;

  /// 一件一件来：正在删的时候不能又去数，两次清理也不能删同一批。
  Future<T> _serial<T>(Future<T> Function() work) {
    final result = _queue.then((_) async {
      await _ready;
      return work();
    });
    _queue = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<void> get settled => _queue;

  Future<void> refresh([Iterable<StorageKind>? only]) => _serial(() async {
    for (final kind in only ?? kinds) {
      if (_shelves.containsKey(kind)) await _count(kind);
      _notify();
    }
  });

  Future<void> _count(StorageKind kind) async {
    final List<StorageItem> found;
    try {
      found = await _shelves[kind]!.list();
    } catch (failure, stack) {
      CrashLog.error('storage', 'Cannot list ${kind.name}', error: failure, stack: stack);
      _failed.add(kind);
      return;
    }
    _failed.remove(kind);
    if (kind.cleanable) book.prune(kind, {for (final item in found) item.id});
    _items[kind] = [
      for (final item in found)
        if (book.mark(kind, item.id) case final mark)
          item.marked(kept: item.kept || mark.kept, uses: mark.uses, used: max(item.used, mark.used)),
    ]..sort((first, second) => second.size.compareTo(first.size));
  }

  /// 用户手动删；正在用的会跳过。返回没删掉的有几项。
  Future<int> remove(StorageKind kind, Set<String> ids) => _serial(() async {
    final chosen = [
      for (final item in _items[kind] ?? const <StorageItem>[])
        if (ids.contains(item.id) && !item.inUse) item,
    ];
    if (chosen.isEmpty) return 0;
    final left = await _remove(kind, chosen);
    book.forget(kind, {
      for (final item in chosen)
        if (!left.contains(item.id)) item.id,
    });
    _notify();
    return left.length;
  });

  /// 删完重新数一遍，返回还在的那些。
  Future<Set<String>> _remove(StorageKind kind, List<StorageItem> chosen) async {
    try {
      await _shelves[kind]!.remove(chosen);
    } catch (failure, stack) {
      CrashLog.error('storage', 'Cannot remove some of ${kind.name}', error: failure, stack: stack);
    }
    await _count(kind);
    final now = {for (final item in _items[kind] ?? const <StorageItem>[]) item.id};
    return {
      for (final item in chosen)
        if (now.contains(item.id)) item.id,
    };
  }

  void keep(StorageItem item, bool kept) {
    if (!book.readable) return;
    if (_shelves[item.kind]?.keep(item, kept) != true) book.keep(item.kind, item.id, kept);
    final items = _items[item.kind];
    if (items == null) return;
    _items[item.kind] = [
      for (final other in items)
        other.id == item.id ? other.marked(kept: kept, uses: other.uses, used: other.used) : other,
    ];
    _notify();
  }

  /// 改完规则马上按新的清一次。
  Future<void> setRule(StorageKind kind, StorageRule rule) async {
    await _ready;
    book.setRule(kind, rule);
    _applyCapacity();
    _notify();
    await tidy([kind]);
  }

  /// 按规则自动清理。
  Future<void> tidy([Iterable<StorageKind>? only]) => _serial(() async {
    for (final kind in (only ?? kinds).where((kind) => kind.cleanable && _shelves.containsKey(kind))) {
      if (_disposed || !book.readable || !rule(kind).active) continue;
      await _count(kind);
      if (failed(kind)) continue;
      final plan = cleanupPlan(_items[kind]!, rule(kind), _now());
      if (plan.isEmpty) continue;
      final left = await _remove(kind, plan);
      final removed = plan.where((item) => !left.contains(item.id)).toList();
      if (removed.isEmpty) continue;
      book.recordTidy(kind, removed.length, storageSize(removed));
      CrashLog.info('storage', 'Tidied ${removed.length} ${kind.name} items, ${storageSize(removed)} bytes');
    }
    _notify();
  });

  void touch(StorageKind kind, String id) => unawaited(_serial(() async => book.touch(kind, id)));

  /// 有页面开着才重新数。
  void changed(StorageKind kind) {
    if (hasListeners) unawaited(refresh([kind]));
  }

  void restart() {
    book.reset();
    _applyCapacity();
    unawaited(refresh());
  }

  /// 刚启动时忙着别的，等一会儿再清；之后每隔几小时一次。
  void schedule({Duration first = const Duration(seconds: 20), Duration every = const Duration(hours: 6)}) {
    unawaited(_ready);
    _first = Timer(first, () => unawaited(tidy()));
    _later = Timer.periodic(every, (_) => unawaited(tidy()));
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _first?.cancel();
    _later?.cancel();
    super.dispose();
  }
}

/// 盯着播放器、背景和下载：谁被用到了记一笔，多了东西就看看要不要清。
class StorageWatch {
  StorageWatch({
    required this.storage,
    required this.player,
    this.cache,
    this.wallpapers,
    this.videos,
    this.cloud,
    this.tidies = true,
  }) {
    _files = _cachedFiles;
    _tasks = _downloads;
    cache?.addListener(_cacheChanged);
    player.addListener(_played);
    player.downloads?.addListener(_downloaded);
    videos?.addListener(_videoSaved);
    cloud?.addListener(_cloudSaved);
    wallpapers?.addListener(_wallpaperChanged);
    _wallpaperChanged();
    if (tidies) {
      storage.schedule();
      unawaited(cloud?.load());
    }
  }

  final StorageController storage;
  final PlayerController player;
  final AudioCache? cache;
  final WallpaperCache? wallpapers;
  final BiliDownloads? videos;
  final CloudTransfers? cloud;

  /// 到点自动清理；界面测试里不要。
  final bool tidies;

  late Set<String> _files;
  late Set<String> _tasks;
  final Set<String> _savedVideos = {}, _savedCloud = {};
  (String?, String?)? _playing;
  Set<String> _wallpapersUsed = const {};
  int _wallpaperCount = 0;

  Set<String> get _cachedFiles => {for (final entry in cache?.entries ?? const <CachedAudio>[]) entry.file};
  Set<String> get _downloads => {for (final task in player.downloads?.tasks ?? const []) '${task.id}:${task.phase.name}'};

  void _added(StorageKind kind) {
    if (tidies && storage.rule(kind).active) {
      unawaited(storage.tidy([kind]));
    } else {
      storage.changed(kind);
    }
  }

  void _cacheChanged() {
    final now = _cachedFiles;
    if (setEquals(now, _files)) return;
    final added = now.difference(_files);
    _files = now;
    for (final file in added) {
      storage.touch(StorageKind.music, file);
    }
    if (added.isNotEmpty) _added(StorageKind.music);
  }

  void _played() {
    if (player.sessionPending || !player.playing) return;
    final cache = this.cache;
    final file = cache == null ? null : MusicShelf.playingCacheFile(player, cache);
    final path = player.current?.path;
    if (_playing == (path, file)) return;
    _playing = (path, file);
    if (file != null) storage.touch(StorageKind.music, file);
    for (final task in player.downloads?.tasks ?? const []) {
      if (path != null && task.path == path) storage.touch(StorageKind.download, DownloadShelf.songId(task));
    }
    for (final saved in storage.book.saved) {
      if (saved.path == path) storage.touch(StorageKind.download, DownloadShelf.fileId(saved.path));
    }
    // 「正在播放」换到了另一首上
    storage.changed(StorageKind.music);
    storage.changed(StorageKind.download);
  }

  void _downloaded() {
    final now = _downloads;
    if (setEquals(now, _tasks)) return;
    _tasks = now;
    _added(StorageKind.download);
  }

  void _videoSaved() => _saved(_savedVideos, [
    for (final task in videos!.tasks)
      if (task.phase == BiliDownloadPhase.completed) ...task.files,
  ]);

  void _cloudSaved() => _saved(_savedCloud, [
    for (final task in cloud!.tasks)
      if (!task.upload && task.phase == TransferPhase.done) task.path,
  ]);

  void _saved(Set<String> known, List<String> files) {
    final added = files.where(known.add).toList();
    if (added.isEmpty) return;
    unawaited(
      storage._serial(() async => added.forEach(storage.book.addSaved)).then((_) => _added(StorageKind.download)),
    );
  }

  /// 壁纸多了、换了背景，都从缓存里看得出来。
  void _wallpaperChanged() {
    final entries = wallpapers?.items;
    if (entries == null) return;
    final used = {
      for (final entry in entries)
        if (entry.inUse) entry.id,
    };
    for (final id in used.difference(_wallpapersUsed)) {
      storage.touch(StorageKind.wallpaper, id);
    }
    final more = entries.length > _wallpaperCount;
    _wallpapersUsed = used;
    _wallpaperCount = entries.length;
    more ? _added(StorageKind.wallpaper) : storage.changed(StorageKind.wallpaper);
  }

  void dispose() {
    cache?.removeListener(_cacheChanged);
    player.removeListener(_played);
    player.downloads?.removeListener(_downloaded);
    videos?.removeListener(_videoSaved);
    cloud?.removeListener(_cloudSaved);
    wallpapers?.removeListener(_wallpaperChanged);
  }
}
