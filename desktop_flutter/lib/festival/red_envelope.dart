import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 新年红包弹过没有、拆了没有，按年份记。
class RedEnvelope extends ChangeNotifier {
  static const _key = 'nekoplayer.flutter.festival.envelope.v1';

  int _shown = 0;
  int _opened = 0;
  bool _ready = false;
  bool _disposed = false;

  /// [year] 年的还没弹过。记录没读出来之前不弹，免得弹第二次。
  bool isNew(int year) => _ready && _shown != year;

  /// 弹过了但没拆，卡片上留个入口。
  bool isWaiting(int year) => _shown == year && _opened != year;

  Future<void> restore() async {
    try {
      final raw = await SharedPreferencesAsync().getString(_key);
      if (raw != null) {
        final body = jsonDecode(raw) as Map<String, dynamic>;
        _shown = body['shown'] as int;
        _opened = body['opened'] as int;
      }
    } catch (_) {
      // 读不出来就当没弹过
    }
    _ready = true;
    if (!_disposed) notifyListeners();
  }

  void show(int year) => _set(shown: year);
  void open(int year) => _set(shown: year, opened: year);

  void _set({required int shown, int? opened}) {
    _shown = shown;
    _opened = opened ?? _opened;
    notifyListeners();
    unawaited(_save());
  }

  Future<void> _save() async {
    try {
      await SharedPreferencesAsync().setString(_key, jsonEncode({'shown': _shown, 'opened': _opened}));
    } catch (_) {
      // 没存上，下次启动会再弹一次
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
