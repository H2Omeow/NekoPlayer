import 'dart:convert';

import '../domain/library.dart';
import '../domain/lyric_source.dart';
import 'library_store.dart';

/// 本机记住的歌词调整：每首歌提前或延后多少，以及还没传到本站的修正。
class LyricFixStore {
  LyricFixStore([this.store]);

  final LibraryStore? store;
  final _entries = <String, Map<String, dynamic>>{};
  Future<void> _writes = Future.value();
  static const _maxEntries = 1000;

  Future<void> initialize() async {
    try {
      final raw = await store?.read();
      final saved = raw == null ? null : jsonDecode(raw);
      if (saved is! Map) return;
      for (final entry in saved.entries) {
        if (entry.value is Map<String, dynamic>) _entries['${entry.key}'] = entry.value as Map<String, dynamic>;
      }
    } catch (_) {
      // 读不出来就从头记，不影响播放
    }
  }

  /// 正数是延后。歌词换了一份，原来的调整就不再适用。
  Duration offset(String key, List<LyricLine> lines) {
    final entry = _entries[key];
    final value = entry?['offset'];
    return entry?['base'] == _fingerprint(lines) && value is int ? Duration(milliseconds: value) : Duration.zero;
  }

  void setOffset(String key, List<LyricLine> lines, Duration offset) => _update(key, {
    ...?_entries[key],
    'offset': offset.inMilliseconds,
    'base': _fingerprint(lines),
  });

  SongLyric? correction(String key) {
    final entry = _entries[key];
    final lyric = entry?['lyric'];
    if (lyric is! String || lyric.isEmpty) return null;
    return SongLyric(lyric: lyric, translation: '${entry?['translation'] ?? ''}', origin: LyricOrigin.mine, owned: true);
  }

  /// 用户给这首歌选的歌词来源。
  LyricChoice? choice(String key) => LyricChoice.values.asNameMap()[_entries[key]?['choice']];

  void setChoice(String key, LyricChoice choice) => _update(key, {...?_entries[key], 'choice': choice.name});

  /// 不再指定来源，按默认的先后来。
  void clearChoice(String key) {
    if (_entries[key]?['choice'] != null) _update(key, {..._entries[key]!}..remove('choice'));
  }

  /// 传 null 就是不要本机的修正了。保存修正时，原来的提前或延后已经算在里面，选过的来源也不再算数。
  void setCorrection(String key, SongLyric? lyric) =>
      _update(key, lyric == null ? const {} : {'lyric': lyric.lyric, 'translation': lyric.translation});

  void _update(String key, Map<String, dynamic> value) {
    _entries.remove(key);
    if (value['offset'] == 0) value = {...value}..remove('offset')..remove('base');
    if (value.isNotEmpty) _entries[key] = value;
    // 只丢最早的时间微调；修正过的歌词是用户一句句改的，不自动删
    while (_entries.length > _maxEntries) {
      final oldest = _entries.entries.where((entry) => entry.value['lyric'] == null).firstOrNull;
      if (oldest == null) break;
      _entries.remove(oldest.key);
    }
    final encoded = jsonEncode(_entries);
    _writes = _writes.then((_) => store?.write(encoded)).catchError((Object _) {});
  }

  static String _fingerprint(List<LyricLine> lines) =>
      lines.isEmpty ? '' : '${lines.length}:${lines.first.time.inMilliseconds}:${lines.last.time.inMilliseconds}';
}
