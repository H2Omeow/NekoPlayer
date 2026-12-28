import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../data/library_store.dart';
import 'storage_rules.dart';

class PreferencesStorageStore implements LibraryStore {
  PreferencesStorageStore(this.preferences);
  final SharedPreferencesAsync preferences;
  static const key = 'nekoplayer.flutter.storage.v1';
  @override
  Future<String?> read() => preferences.getString(key);
  @override
  Future<void> write(String value) => preferences.setString(key, value);
}

/// 一项东西用过几次、上次什么时候用、要不要保留。
class StorageMark {
  const StorageMark({this.kept = false, this.uses = 0, this.used = 0});
  final bool kept;
  final int uses;
  final int used;

  bool get blank => !kept && uses == 0 && used == 0;
}

/// 已经存到用户文件夹里的视频和云端文件。下载队列不长期记它们，这里记下来才找得到。
class SavedFile {
  const SavedFile({required this.path, required this.at});
  final String path;
  final int at;
}

/// 上次自动清理删掉了多少。
class TidyRecord {
  const TidyRecord({required this.at, required this.count, required this.bytes});
  final int at;
  final int count;
  final int bytes;
}

/// 存储管理要记住的：每类的规则、每项的标记、存到别处的文件。
class StorageBook {
  StorageBook(this.store, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final LibraryStore store;
  final DateTime Function() _now;

  /// 同一项隔这么久再用才算又一次：暂停、拖进度、重复取地址都不该多算。
  static const _session = Duration(minutes: 30);

  /// 记录读坏了：不覆盖原来的，也不自动删任何东西。
  bool readable = true;
  bool saveFailed = false;
  final Map<StorageKind, StorageRule> _rules = {};
  final Map<StorageKind, Map<String, StorageMark>> _marks = {};
  final Map<StorageKind, TidyRecord> _tidied = {};
  final List<SavedFile> _saved = [];
  Future<void> _writes = Future.value();
  Future<void>? _nextWrite;
  Future<void> get flushed => _writes;

  StorageRule rule(StorageKind kind) => _rules[kind] ?? defaultStorageRules[kind] ?? const StorageRule();
  StorageMark mark(StorageKind kind, String id) => _marks[kind]?[id] ?? const StorageMark();
  TidyRecord? tidied(StorageKind kind) => _tidied[kind];
  List<SavedFile> get saved => List.unmodifiable(_saved);

  Future<void> load() async {
    try {
      final raw = await store.read();
      if (raw == null) return;
      final body = jsonDecode(raw) as Map<String, dynamic>;
      if (body['version'] != 1) throw const FormatException('Unknown storage format');
      final rules = {
        for (final MapEntry(:key, :value) in (body['rules'] as Map<String, dynamic>).entries)
          StorageKind.values.byName(key): StorageRule.fromJson(value as Map<String, dynamic>),
      };
      final marks = {
        for (final MapEntry(:key, :value) in (body['marks'] as Map<String, dynamic>).entries)
          StorageKind.values.byName(key): {
            for (final MapEntry(:key, :value) in (value as Map<String, dynamic>).entries)
              key: StorageMark(
                kept: value['kept'] == true,
                uses: value['uses'] as int? ?? 0,
                used: value['used'] as int? ?? 0,
              ),
          },
      };
      final saved = [
        for (final row in body['saved'] as List? ?? const [])
          SavedFile(path: row['path'] as String, at: row['at'] as int),
      ];
      final tidied = {
        for (final MapEntry(:key, :value) in (body['tidied'] as Map<String, dynamic>? ?? const {}).entries)
          StorageKind.values.byName(key): TidyRecord(
            at: value['at'] as int,
            count: value['count'] as int,
            bytes: value['bytes'] as int,
          ),
      };
      _rules.addAll(rules);
      _tidied.addAll(tidied);
      // 读之前可能已经记了几笔，不能盖掉
      for (final MapEntry(:key, :value) in marks.entries) {
        _marks[key] = {...value, ...?_marks[key]};
      }
      _saved.insertAll(0, saved.where((file) => !_saved.any((known) => known.path == file.path)));
    } catch (_) {
      readable = false;
    }
  }

  void setRule(StorageKind kind, StorageRule rule) {
    if (!readable || this.rule(kind) == rule) return;
    _rules[kind] = rule;
    _save();
  }

  void keep(StorageKind kind, String id, bool kept) {
    final mark = this.mark(kind, id);
    if (!readable || mark.kept == kept) return;
    _set(kind, id, StorageMark(kept: kept, uses: mark.uses, used: mark.used));
    _save();
  }

  void touch(StorageKind kind, String id) {
    if (!readable) return;
    final now = _now().millisecondsSinceEpoch;
    final mark = this.mark(kind, id);
    final again = now - mark.used < _session.inMilliseconds;
    _set(kind, id, StorageMark(kept: mark.kept, uses: again ? mark.uses : mark.uses + 1, used: now));
    _save();
  }

  void _set(StorageKind kind, String id, StorageMark mark) {
    final marks = _marks[kind] ??= {};
    if (mark.blank) {
      marks.remove(id);
    } else {
      marks[id] = mark;
    }
  }

  /// 只留下还在的那些，不然记录会越积越多。标了保留的不清：文件可能只是在没插上的移动硬盘里。
  void prune(StorageKind kind, Set<String> ids) =>
      _dropMarks(kind, (id, mark) => !mark.kept && !ids.contains(id));

  /// 用户自己删掉的，连「保留」一起忘掉。
  void forget(StorageKind kind, Set<String> ids) => _dropMarks(kind, (id, _) => ids.contains(id));

  void _dropMarks(StorageKind kind, bool Function(String id, StorageMark mark) gone) {
    final marks = _marks[kind];
    if (!readable || marks == null) return;
    final before = marks.length;
    marks.removeWhere(gone);
    if (marks.length != before) _save();
  }

  /// 记录读坏以后由用户决定重新开始；规则和标记都回到最初。
  void reset() {
    _rules.clear();
    _marks.clear();
    _tidied.clear();
    _saved.clear();
    readable = true;
    _save();
  }

  void recordTidy(StorageKind kind, int count, int bytes) {
    if (!readable) return;
    _tidied[kind] = TidyRecord(at: _now().millisecondsSinceEpoch, count: count, bytes: bytes);
    _save();
  }

  void addSaved(String path) {
    if (!readable || _saved.any((file) => file.path == path)) return;
    _saved.add(SavedFile(path: path, at: _now().millisecondsSinceEpoch));
    _save();
  }

  void removeSaved(Set<String> paths) {
    if (!readable) return;
    final before = _saved.length;
    _saved.removeWhere((file) => paths.contains(file.path));
    if (_saved.length != before) _save();
  }

  void _save() {
    // 排着队的那次写的时候才编码，后面的改动会一起带上
    _nextWrite ??= _writes = _writes
        .then((_) {
          _nextWrite = null;
          return store.write(_encode());
        })
        .then((_) => saveFailed = false)
        .catchError((Object _) => saveFailed = true);
  }

  String _encode() => jsonEncode({
    'version': 1,
    'rules': {for (final MapEntry(:key, :value) in _rules.entries) key.name: value.toJson()},
    'marks': {
      for (final MapEntry(:key, :value) in _marks.entries)
        if (value.isNotEmpty)
          key.name: {
            for (final MapEntry(:key, :value) in value.entries)
              key: {if (value.kept) 'kept': true, 'uses': value.uses, 'used': value.used},
          },
    },
    'saved': [
      for (final file in _saved) {'path': file.path, 'at': file.at},
    ],
    'tidied': {
      for (final MapEntry(:key, :value) in _tidied.entries)
        key.name: {'at': value.at, 'count': value.count, 'bytes': value.bytes},
    },
  });
}
