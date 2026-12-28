import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../video/bili_live.dart';

/// 直播自己的小设置，只存在本机。
class LivePrefs extends ChangeNotifier {
  LivePrefs._();

  static final instance = LivePrefs._();
  static const _maxHidden = 500;

  /// 聊天里显示进场和礼物。
  bool showActivity = true;

  /// 点过「不感兴趣」的主播。
  Set<int> hidden = const {};
  SharedPreferences? _prefs;
  Future<void>? _loading;

  Future<void> load() => _loading ??= () async {
    final prefs = _prefs = await SharedPreferences.getInstance();
    showActivity = prefs.getBool('video_live_activity') ?? true;
    hidden = {for (final id in prefs.getStringList('video_live_hidden') ?? const <String>[]) ?int.tryParse(id)};
    notifyListeners();
  }();

  void setActivity(bool shown) {
    showActivity = shown;
    _prefs?.setBool('video_live_activity', shown);
    notifyListeners();
  }

  void hide(int uid) => _saveHidden({...hidden, uid});
  void unhide(int uid) => _saveHidden({...hidden}..remove(uid));

  void _saveHidden(Set<int> next) {
    hidden = next.length > _maxHidden ? next.skip(next.length - _maxHidden).toSet() : next;
    _prefs?.setStringList('video_live_hidden', [for (final id in hidden) '$id']);
    notifyListeners();
  }

  List<LiveCard> visible(List<LiveCard> rooms) =>
      hidden.isEmpty ? rooms : rooms.where((room) => !hidden.contains(room.uid)).toList();
}
