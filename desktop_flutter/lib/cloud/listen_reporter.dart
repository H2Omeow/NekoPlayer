import 'dart:async';

import '../playback/playback_engine.dart';

/// 给「听歌」任务计时：每真正播放满 2 分钟报一次，今天听够了就不再报。
/// 没登录、没绑定森空岛或连不上时安静跳过，不影响播放。
class ListenReporter {
  ListenReporter({
    required this.engine,
    required this.signedIn,
    required this.send,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    engine.addListener(_changed);
    _changed();
  }

  final PlaybackEngine engine;
  final bool Function() signedIn;

  /// 报 2 分钟；返回今天是不是听够了。
  final Future<bool> Function(int seconds) send;
  final DateTime Function() _now;

  static const _tick = Duration(seconds: 5);
  static const _step = Duration(minutes: 2);
  Timer? _timer;
  Duration _heard = Duration.zero;
  String _doneDay = '';
  DateTime? _quietUntil;

  void _changed() {
    final playing = engine.playing && !engine.buffering;
    if (playing == (_timer != null)) return;
    _timer?.cancel();
    _timer = playing ? Timer.periodic(_tick, (_) => _listen()) : null;
  }

  void _listen() {
    _heard += _tick;
    if (_heard < _step) return;
    _heard = Duration.zero;
    unawaited(_report());
  }

  /// 北京时间的日期，和服务器一致。
  String get _today => _now().toUtc().add(const Duration(hours: 8)).toIso8601String().substring(0, 10);

  Future<void> _report() async {
    final quiet = _quietUntil;
    if (!signedIn() || _doneDay == _today || (quiet != null && _now().isBefore(quiet))) return;
    try {
      if (await send(_step.inSeconds)) _doneDay = _today;
    } catch (_) {
      _quietUntil = _now().add(const Duration(minutes: 10));
    }
  }

  void dispose() {
    _timer?.cancel();
    engine.removeListener(_changed);
  }
}
