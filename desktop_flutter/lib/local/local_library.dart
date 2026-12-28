import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as paths;
import 'package:path_provider/path_provider.dart';

import '../cloud/cloud_transfers.dart';
import '../data/library_store.dart';
import '../data/media_probe.dart';
import '../data/preferences_file.dart';
import '../diagnostics/crash_log.dart';
import '../domain/library.dart';
import '../domain/local_media.dart';
import '../player_controller.dart';
import 'media_walker.dart';

/// 扫描到或导入的一个文件。
class LocalFile {
  const LocalFile({required this.path, required this.modified, required this.media});

  final String path;

  /// 修改时间（毫秒）。大小和它都没变，再扫描时就不重新读。
  final int modified;
  final LocalMedia media;

  factory LocalFile.fromJson(Map<String, dynamic> json) => LocalFile(
    path: json['path'] as String,
    modified: json['modified'] as int,
    media: LocalMedia.fromJson(json),
  );

  Map<String, dynamic> toJson() => {'path': path, 'modified': modified, ...media.toJson()};
}

/// 扫描到哪了：先找文件，再读有变化的。
class ScanProgress {
  const ScanProgress({this.found = 0, this.done = 0, this.total});

  final int found;
  final int done;

  /// 要读多少个；还在找文件时是 null。
  final int? total;
}

class ScanResult {
  const ScanResult({this.added = 0, this.removed = 0, this.matched = 0, this.unreadable = const []});

  final int added;
  final int removed;

  /// 歌单里原来找不到、这次找到了的歌。
  final int matched;

  /// 打不开的文件夹。
  final List<String> unreadable;
}

/// 这台电脑上的音乐和视频。文件都留在原来的位置，这里只记它们在哪、是什么。
class LocalLibrary extends ChangeNotifier {
  LocalLibrary({
    required this.store,
    this.probe = probeMedia,
    List<String> Function()? diskRoots,
    this.saveEvery = const Duration(seconds: 15),
  }) : diskRoots = diskRoots ?? wholeDiskRoots;

  final LibraryStore store;
  final MediaProbe probe;
  final List<String> Function() diskRoots;

  /// 扫描到一半软件可能被关掉，隔这么久存一次，下次接着读剩下的。
  final Duration saveEvery;

  /// 全盘扫描时，比这短的多半是游戏和软件的音效，不收。自己选的文件夹不受影响。
  static const shortest = Duration(seconds: 30);

  static const _bigIndex = 200 * 1024;

  /// 自己选的文件夹。
  List<String> folders = [];
  bool wholeDisk = false;
  Map<String, LocalFile> _files = {};

  /// 全盘扫描时略过的短音频，值是大小和修改时间；没变就不用再读一遍。
  Map<String, String> _short = {};

  /// 文件改了标签以后标识会变，歌单里记的还是旧的：旧标识对应的新标识。
  Map<String, String> _renamed = {};

  /// 已经问过要不要扫描的歌，不反复问。
  Set<String> _asked = {};

  ScanProgress? progress;
  PlayerController? _player;
  MediaWalker? _walker;
  int _run = 0;
  bool _disposed = false;
  Future<void>? _loading;
  Future<void> _writes = Future.value();

  bool get scanning => progress != null;
  bool get hasSources => wholeDisk || folders.isNotEmpty;

  List<LocalFile>? _music;
  List<LocalFile>? _videos;
  Map<String, String>? _paths;

  List<LocalFile> get music => _music ??= _sorted(false);
  List<LocalFile> get videos => _videos ??= _sorted(true);

  List<LocalFile> _sorted(bool video) {
    final seen = <String>{};
    return _files.values.where((file) => file.media.video == video && seen.add(file.media.fingerprint)).toList()
      ..sort((a, b) => a.media.title.toLowerCase().compareTo(b.media.title.toLowerCase()));
  }

  /// 这首歌在这台电脑上的文件；没有就是 null。
  LocalFile? fileOf(Track track) =>
      _files[track.path] ?? _files[pathOf(track.local?.fingerprint ?? '')];

  Map<String, String> get _known {
    if (_paths case final known?) return known;
    final known = <String, String>{};
    for (final file in _files.values) {
      known.putIfAbsent(file.media.fingerprint, () => file.path);
    }
    return _paths = known;
  }

  /// 标识是 [fingerprint] 的文件在哪；这台电脑上没有就是 null。
  String? pathOf(String fingerprint) {
    final known = _known;
    for (var wanted = fingerprint, step = 0; step < 8; step++) {
      if (known[wanted] case final path?) return path;
      final next = _renamed[wanted];
      if (next == null) return null;
      wanted = next;
    }
    return null;
  }

  Future<void> load() => _loading ??= () async {
    try {
      final text = await store.read();
      if (text != null) {
        // 几千个文件时有几 MB，在界面线程解析会卡一下
        final json = text.length < _bigIndex
            ? jsonDecode(text) as Map<String, dynamic>
            : await Isolate.run(() => jsonDecode(text) as Map<String, dynamic>);
        folders = (json['folders'] as List).cast<String>();
        wholeDisk = json['wholeDisk'] == true;
        _short = (json['short'] as Map<String, dynamic>).cast<String, String>();
        _renamed = (json['renamed'] as Map<String, dynamic>).cast<String, String>();
        _asked = (json['asked'] as List).cast<String>().toSet();
        _files = {
          for (final item in json['files'] as List)
            if (LocalFile.fromJson(item as Map<String, dynamic>) case final file) file.path: file,
        };
      }
    } catch (failure) {
      // 只是一份索引，重新扫描就有
      CrashLog.warn('local', 'Local media index unavailable: ${failure.runtimeType}');
    }
    _changed();
  }();

  /// 和播放器连起来：按标识找文件，新导入的和以前导入的文件也读出内容。
  Future<void> connect(PlayerController player) async {
    _player = player;
    player.locate = pathOf;
    player.onFilesImported = (files) => unawaited(identify(files));
    await load();
    if (_disposed) return;
    player.learnLocal({for (final file in _files.values) file.path: file.media});
    await identify([
      for (final track in player.tracks)
        if (track.online == null && track.local == null && !LocalMedia.isKey(track.path)) track.path,
    ]);
  }

  Track trackOf(LocalFile file) => _player?.trackFor(file.media) ?? Track.fromLocal(file.media);

  // ---- 扫描 ----

  Future<ScanResult?> addFolder(String folder) {
    final path = paths.normalize(paths.absolute(folder));
    if (!folders.contains(path)) {
      // 已经包含在里面的小文件夹不用再单独记
      folders = [...folders.where((other) => !paths.isWithin(path, other)), path];
    }
    return scan();
  }

  Future<ScanResult?> addWholeDisk() {
    wholeDisk = true;
    return scan();
  }

  /// 不再扫描这个文件夹；里面的文件从列表里拿掉，不动文件本身。
  void removeFolder(String folder) {
    folders = folders.where((other) => other != folder).toList();
    if (!wholeDisk) _forget([folder]);
    _save();
    _changed();
  }

  void removeWholeDisk() {
    wholeDisk = false;
    _short = {};
    _forget(diskRoots());
    _save();
    _changed();
  }

  /// 从列表里拿掉 [roots] 里的文件；别的文件夹里也有的、单独导入过的留着。
  void _forget(List<String> roots) {
    final imported = {for (final track in _player?.tracks ?? const <Track>[]) track.path};
    _files.removeWhere(
      (path, _) =>
          !imported.contains(path) && !_chosen(path) && roots.any((root) => paths.isWithin(root, path)),
    );
    _paths = null;
  }

  /// 在自己选的文件夹里。
  bool _chosen(String path) => folders.any((folder) => paths.isWithin(folder, path));

  /// 扫描所有选过的地方，只读新的和改过的。取消了是 null，已经读好的留着。
  Future<ScanResult?> scan() async {
    if (scanning || _disposed || !hasSources) return null;
    final run = ++_run;
    final missing = _player?.missing.length ?? 0;
    progress = const ScanProgress();
    _changed();
    try {
      final roots = [
        for (final root in {if (wholeDisk) ...diskRoots(), ...folders}) root,
      ];
      final walker = _walker = MediaWalker(
        roots,
        onFound: (count) {
          if (run != _run) return;
          progress = ScanProgress(found: count);
          _changed();
        },
      );
      final found = await walker.run();
      if (found == null || run != _run || _disposed) return null;
      final files = {for (final file in found.files) file.path: file};
      final gone = [
        for (final path in _files.keys)
          if (!files.containsKey(path) &&
              roots.any((root) => paths.isWithin(root, path)) &&
              !found.unreadable.any((folder) => paths.isWithin(folder, path)))
            path,
      ];
      final fresh = [
        for (final file in files.values)
          if (_files[file.path] case final known
              when (known == null || known.modified != file.modified || known.media.size != file.size) &&
                  (_short[file.path] != _stamp(file) || _chosen(file.path)))
            file,
      ];
      final before = _files.length;
      gone.forEach(_files.remove);
      if (gone.isNotEmpty) _paths = null;
      _changed();
      if (!await _read(fresh, run: run)) return null;
      return ScanResult(
        added: max(0, _files.length - before + gone.length),
        removed: gone.length,
        matched: max(0, missing - (_player?.missing.length ?? 0)),
        unreadable: found.unreadable.where(roots.contains).toList(),
      );
    } finally {
      if (run == _run) {
        progress = null;
        _walker = null;
        _save();
        _changed();
      }
    }
  }

  static String _stamp(FoundMedia file) => '${file.size}:${file.modified}';

  void cancel() {
    if (!scanning) return;
    _run++;
    _walker?.cancel();
    _walker = null;
    progress = null;
    _save();
    _changed();
  }

  /// 单独读几个文件（导入的、从云存储下载的），不影响正在进行的扫描。
  Future<void> identify(List<String> files) async {
    await load();
    final fresh = <FoundMedia>[];
    for (final path in files) {
      try {
        final stat = await File(path).stat();
        if (stat.type != FileSystemEntityType.file) continue;
        final known = _files[path];
        final modified = stat.modified.millisecondsSinceEpoch;
        if (known?.modified == modified && known?.media.size == stat.size) continue;
        fresh.add((path: path, size: stat.size, modified: modified));
      } on FileSystemException {
        // 打不开的先不管，播放时会说明
      }
    }
    if (_disposed) return;
    await _read(fresh);
    _player?.learnLocal({
      for (final path in files)
        if (_files[path] case final file?) path: file.media,
    });
    if (fresh.isNotEmpty) _save();
  }

  /// 读这些文件的内容；取消了返回 false。
  Future<bool> _read(List<FoundMedia> files, {int? run}) async {
    bool stopped() => _disposed || run != null && run != _run;
    var next = 0;
    var done = 0;
    var learned = <String, LocalMedia>{};
    var shown = DateTime.now();
    var stored = shown;
    void tell() {
      _player?.learnLocal(learned);
      learned = {};
      if (run != null && run == _run) {
        progress = ScanProgress(found: progress?.found ?? 0, done: done, total: files.length);
      }
      _changed();
    }

    Future<void> worker() async {
      while (next < files.length && !stopped()) {
        final file = files[next++];
        final media = await _open(file);
        if (stopped()) return;
        done++;
        if (media != null) {
          if (run != null && !media.video && _tooShort(file.path, media.duration)) {
            _short[file.path] = _stamp(file);
          } else {
            _remember(file, media);
            learned[file.path] = media;
          }
        }
        // 几千个文件时不用每个都刷新一遍界面
        if (DateTime.now().difference(shown) > const Duration(milliseconds: 250)) {
          shown = DateTime.now();
          tell();
        }
        if (run != null && DateTime.now().difference(stored) >= saveEvery) {
          stored = DateTime.now();
          _save();
        }
      }
    }

    if (files.isNotEmpty) tell();
    await Future.wait([for (var i = 0; i < min(4, max(1, Platform.numberOfProcessors ~/ 2)); i++) worker()]);
    if (!_disposed) tell();
    return !stopped();
  }

  bool _tooShort(String path, Duration duration) =>
      duration > Duration.zero && duration < shortest && !_chosen(path);

  Future<LocalMedia?> _open(FoundMedia file) async {
    try {
      final fingerprint = await mediaFingerprint(File(file.path));
      final media = await probe(file.path, file.size);
      return media.copyWith(fingerprint: fingerprint, cloudId: _cloudIdOf(fingerprint));
    } on FileSystemException {
      return null;
    }
  }

  /// 同一个文件换了位置，传过云存储的记录还在。
  String? _cloudIdOf(String fingerprint) => _files[_known[fingerprint]]?.media.cloudId;

  void _remember(FoundMedia file, LocalMedia media) {
    final old = _files[file.path]?.media.fingerprint;
    _files[file.path] = LocalFile(path: file.path, modified: file.modified, media: media);
    if (old != null && old != media.fingerprint) {
      _renamed[old] = media.fingerprint;
      _paths = null;
    } else {
      _paths?.putIfAbsent(media.fingerprint, () => file.path);
    }
  }

  // ---- 云存储 ----

  CloudTransfers? _transfers;

  /// 正在传到云存储的任务，值是文件的标识。
  final Map<CloudTransfer, String> _sending = {};

  /// 正在从云存储取回来的任务，值是歌曲的标识。
  final Map<CloudTransfer, String> _fetching = {};

  bool isSending(String fingerprint) => _sending.containsValue(fingerprint);
  bool isFetching(String fingerprint) => _fetching.containsValue(fingerprint);

  void _watch(CloudTransfers transfers) {
    if (identical(_transfers, transfers)) return;
    _transfers?.removeListener(_transferred);
    _transfers = transfers..addListener(_transferred);
  }

  /// 传到自己的云存储，返回加进队列的个数；正在传的不会再加一遍。
  Future<int> sendToCloud(CloudTransfers transfers, Iterable<LocalFile> files) async {
    _watch(transfers);
    var count = 0;
    for (final file in files) {
      if (isSending(file.media.fingerprint)) continue;
      try {
        _sending[await transfers.upload(file.path, file.media.name)] = file.media.fingerprint;
        count++;
      } on FileSystemException {
        // 文件刚被移走了，跳过它
      }
    }
    _changed();
    return count;
  }

  /// 把这台电脑上没有、但传过云存储的歌取回来，存到 [directory]，返回加进队列的个数。
  int fetchFromCloud(CloudTransfers transfers, Iterable<Track> tracks, String directory) {
    _watch(transfers);
    var count = 0;
    for (final track in tracks) {
      final media = track.local;
      if (media == null || media.cloudId.isEmpty || isFetching(media.fingerprint)) continue;
      final task = transfers.download(
        name: media.name,
        size: media.size,
        directory: directory,
        fileId: media.cloudId,
      );
      _fetching[task] = media.fingerprint;
      count++;
    }
    _changed();
    return count;
  }

  void _transferred() {
    final tasks = _transfers!.tasks.toSet();
    void settle(Map<CloudTransfer, String> waiting, void Function(CloudTransfer task, String fingerprint) done) {
      for (final MapEntry(key: task, value: fingerprint) in waiting.entries.toList()) {
        final finished = task.phase == TransferPhase.done;
        // 从传输列表里删掉的就是不要了
        if (!finished && tasks.contains(task)) continue;
        waiting.remove(task);
        if (finished) done(task, fingerprint);
        _changed();
      }
    }

    settle(_sending, (task, fingerprint) => setCloudId(fingerprint, task.fileId ?? ''));
    settle(_fetching, (task, _) => unawaited(identify([task.path])));
  }

  /// 标识是 [fingerprint] 的文件传到了自己的云存储。
  void setCloudId(String fingerprint, String cloudId) {
    if (cloudId.isEmpty) return;
    LocalMedia? media;
    for (final file in _files.values.toList()) {
      if (file.media.fingerprint != fingerprint) continue;
      media = file.media.copyWith(cloudId: cloudId);
      _files[file.path] = LocalFile(path: file.path, modified: file.modified, media: media);
    }
    if (media == null) return;
    _player?.learnLocal({media.key: media});
    _save();
    _changed();
  }

  // ---- 新设备提醒 ----

  /// 歌单里找不到文件、还没问过的歌；问过以后不再重复问。
  List<Track> takeUnasked() {
    final fresh = [
      for (final track in _player?.missing ?? const <Track>[])
        if (_asked.add(track.local!.fingerprint)) track,
    ];
    if (fresh.isNotEmpty) _save();
    return fresh;
  }

  void _changed() {
    _music = null;
    _videos = null;
    if (!_disposed) notifyListeners();
  }

  void _save() {
    final snapshot = {
      'folders': [...folders],
      'wholeDisk': wholeDisk,
      'short': {..._short},
      'renamed': {..._renamed},
      'asked': _asked.toList(),
      'files': [for (final file in _files.values) file.toJson()],
    };
    final big = _files.length > 500;
    _writes = _writes
        .then((_) async => store.write(big ? await _encodeAway(snapshot) : jsonEncode(snapshot)))
        .catchError((Object failure) {
          CrashLog.warn('local', 'Local media index was not saved: ${failure.runtimeType}');
        });
  }

  static Future<String> _encodeAway(Map<String, Object> snapshot) => Isolate.run(() => jsonEncode(snapshot));

  Future<void> get saved => _writes;

  @override
  void dispose() {
    _run++;
    _walker?.cancel();
    _disposed = true;
    _transfers?.removeListener(_transferred);
    if (_player case final player?) {
      player.locate = null;
      player.onFilesImported = null;
    }
    super.dispose();
  }
}

/// 文件可能有几千个，单独存一份，不和设置挤在一起：设置每存一次都要整个重写。
class LocalLibraryFile implements LibraryStore {
  Future<File> get _file async => File(paths.join((await getApplicationSupportDirectory()).path, 'local-media.json'));

  @override
  Future<String?> read() async {
    final file = await _file;
    return await file.exists() ? file.readAsString() : null;
  }

  @override
  Future<void> write(String value) async {
    final path = (await _file).path;
    await Isolate.run(() => replaceFile(path, value));
  }
}
