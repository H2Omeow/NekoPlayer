import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'bili_client.dart';
import 'bili_danmaku_send.dart';

/// 只记在这台电脑上的：不想看的视频、UP 主、评论，和上次发弹幕用的样式。
class VideoLocalStore extends ChangeNotifier {
  VideoLocalStore() {
    ready = _load();
  }

  static const _key = 'video_local_v1';

  /// 每样最多记这么多，满了去掉最早的。
  static const limit = 2000;

  late final Future<void> ready;
  SharedPreferences? _prefs;
  bool _disposed = false;

  final Set<String> videos = {};
  final Set<int> ups = {};
  final Set<int> comments = {};
  DanmakuStyle danmakuStyle = const DanmakuStyle();

  int get hiddenCount => videos.length + ups.length + comments.length;

  bool hides(BiliVideo video) => videos.contains(video.bvid) || (video.upMid > 0 && ups.contains(video.upMid));

  /// 去掉不想看的。
  List<BiliVideo> visible(List<BiliVideo> list) =>
      videos.isEmpty && ups.isEmpty ? list : list.where((video) => !hides(video)).toList();

  Future<void> _load() async {
    try {
      final prefs = _prefs = await SharedPreferences.getInstance();
      final json = jsonDecode(prefs.getString(_key) ?? '{}');
      if (json is! Map) return;
      videos.addAll((json['videos'] as List? ?? const []).whereType<String>());
      ups.addAll((json['ups'] as List? ?? const []).whereType<int>());
      comments.addAll((json['comments'] as List? ?? const []).whereType<int>());
      if (json['danmaku'] case final Map style) danmakuStyle = DanmakuStyle.fromJson(style);
    } catch (_) {
      // 读不出来就当没有记录
    }
    if (!_disposed) notifyListeners();
  }

  void hideVideo(String bvid) => _add(videos, bvid);
  void hideUp(int mid) => _add(ups, mid);
  void hideComment(int rpid) => _add(comments, rpid);

  void _add<T>(Set<T> set, T value) {
    set.remove(value);
    set.add(value);
    while (set.length > limit) {
      set.remove(set.first);
    }
    _save();
  }

  void clearHidden() {
    videos.clear();
    ups.clear();
    comments.clear();
    _save();
  }

  void saveDanmakuStyle(DanmakuStyle style) {
    danmakuStyle = style;
    _save();
  }

  void _save() {
    notifyListeners();
    unawaited(
      _prefs?.setString(
        _key,
        jsonEncode({
          'videos': videos.toList(),
          'ups': ups.toList(),
          'comments': comments.toList(),
          'danmaku': danmakuStyle.toJson(),
        }),
      ),
    );
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
