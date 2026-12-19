/// 决定什么时候向社区报告「正在听」：换歌立刻报，一直在放就每 [heartbeat] 报一次，
/// 停下超过 [pauseGrace] 才说停了（切歌、缓冲时的短暂停顿不算）。只做决定，不发请求。
class SocialListeningReporter {
  static const heartbeat = Duration(seconds: 90);
  static const pauseGrace = Duration(seconds: 30);

  String? _lastKey;
  DateTime? _lastAt;
  DateTime? _pausedSince;

  /// 返回 `report`（报告 [key] 这首歌）、`stop` 或 null（什么都不做）。
  String? update(DateTime now, String? key, bool playing) {
    if (playing && key != null) {
      _pausedSince = null;
      final last = _lastAt;
      if (key == _lastKey &&
          last != null &&
          now.difference(last) < heartbeat) {
        return null;
      }
      _lastKey = key;
      _lastAt = now;
      return 'report';
    }
    if (_lastKey == null) return null;
    final since = _pausedSince ??= now;
    if (now.difference(since) < pauseGrace) return null;
    reset();
    return 'stop';
  }

  /// 退出登录或发送失败后从头来：下次播放立刻再报。
  void reset() {
    _lastKey = null;
    _lastAt = null;
    _pausedSince = null;
  }
}
