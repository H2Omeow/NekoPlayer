import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/library.dart';
import '../i18n/tr.dart';

/// 抽到的一签：[index] 是签文，配一首自己的歌；一首歌也没有时 [track] 是 null。
class Fortune {
  const Fortune(this.index, this.track);
  final int index;
  final Track? track;

  String get level => _words[index].$1;
  String get words => _words[index].$2;

  static List<(String, String)> get _words => [
    (tr('上上签'), tr('宜单曲循环，忌切歌')),
    (tr('上上签'), tr('今天点的每首歌都好听')),
    (tr('上签'), tr('宜把旧歌重听一遍')),
    (tr('上签'), tr('会遇见一首新的心头好')),
    (tr('上签'), tr('宜开大音量，记得关门')),
    (tr('中签'), tr('宜早睡，睡前只听三首')),
    (tr('中签'), tr('歌单该整理了')),
    (tr('中签'), tr('宜跟着唱，跑调也没关系')),
    (tr('小签'), tr('先听完这首再说')),
    (tr('小签'), tr('耳机记得充电')),
  ];
  static int get count => _words.length;
}

/// 新年歌签，一天一签，抽过的当天不变。
class FortuneBox extends ChangeNotifier {
  FortuneBox({Random? random}) : _random = random ?? Random();

  final Random _random;
  static const _key = 'nekoplayer.flutter.festival.fortune.v1';

  String _day = '';
  Fortune? _fortune;
  bool _disposed = false;

  static String _name(DateTime local) => '${local.year}-${local.month}-${local.day}';

  /// 当地 [local] 这天抽的，还没抽是 null。
  Fortune? of(DateTime local) => _day == _name(local) ? _fortune : null;

  Future<void> restore() async {
    try {
      final raw = await SharedPreferencesAsync().getString(_key);
      if (raw == null || _fortune != null) return;
      final body = jsonDecode(raw) as Map<String, dynamic>;
      final index = body['index'] as int;
      if (index < 0 || index >= Fortune.count) return;
      final track = body['track'];
      _fortune = Fortune(index, track == null ? null : Track.fromJson(track as Map<String, dynamic>));
      _day = '${body['day']}';
    } catch (_) {
      // 读不出来就当今天还没抽
    }
    if (!_disposed) notifyListeners();
  }

  /// 从 [songs] 里抽一首；今天抽过了就还是那一签。
  Fortune draw(DateTime local, List<Track> songs) {
    if (of(local) case final drawn?) return drawn;
    final drawn = _fortune = Fortune(
      _random.nextInt(Fortune.count),
      songs.isEmpty ? null : songs[_random.nextInt(songs.length)],
    );
    _day = _name(local);
    notifyListeners();
    unawaited(_save(drawn));
    return drawn;
  }

  Future<void> _save(Fortune drawn) async {
    try {
      await SharedPreferencesAsync().setString(
        _key,
        jsonEncode({'day': _day, 'index': drawn.index, 'track': drawn.track?.toJson()}),
      );
    } catch (_) {
      // 没存上，重启以后会再抽一次
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
