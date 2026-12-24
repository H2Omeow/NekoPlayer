import 'dart:math' as math;

/// 换声音时的一方：视频播放器或音乐播放器。
abstract interface class SoundSide {
  /// 现在放到哪；要尽量准，两边靠它对齐。
  Duration get position;
  Duration get buffered;
  Duration get duration;
  double get rate;
  bool get playing;

  Future<void> play();
  Future<void> pause();
  Future<void> seek(Duration position);

  /// 在它自己的音量上再乘 0 到 1，按响度算。
  Future<void> setGain(double gain);
}

/// 播放内核隔几十毫秒才报一次进度，两次之间的按时间推算。
class PositionClock {
  static final _watch = Stopwatch()..start();

  /// 微秒；测试里换成测试时钟。
  static int Function() now = () => _watch.elapsedMicroseconds;

  Duration _value = Duration.zero;
  int _at = 0;

  void update(Duration value) {
    _value = value;
    _at = now();
  }

  /// [moving] 为假时（暂停、缓冲）停在最后报的位置。
  Duration read({required bool moving, double rate = 1}) => moving
      ? _value + Duration(microseconds: (math.min(now() - _at, 300000) * rate).round())
      : _value;
}

/// 两边放的是同一段声音，把声音从 [from] 换到 [to] 而听不出来：
/// [to] 先静音跑起来，和 [from] 对齐，再用一瞬间把音量换过去。这期间一直是 [from] 在响。
///
/// 安卓端的 `SoundHandoff.kt` 是同一套做法，改动时两边一起改。
class SoundHandoff {
  SoundHandoff({required this.from, required this.to, required this.cancelled});

  final SoundSide from;
  final SoundSide to;
  final bool Function() cancelled;

  /// 一开始让 [to] 等在多远之后：太近的话还没缓冲好就放过去了。
  static const lead = Duration(milliseconds: 1500);

  static const _tick = Duration(milliseconds: 20);

  /// 差这么一点听不出来。
  static const _tolerance = Duration(milliseconds: 35);

  /// 点播放到真正出声要一点时间，提前这么多开始；多出来的再暂停一下补回来。
  Duration _early = const Duration(milliseconds: 120);

  /// [to] 已经静音停在 [start]。换好了返回 true；[from] 停着、快放完了，
  /// 或者一直对不齐时返回 false，由调用方直接切。
  Future<bool> run(Duration start) async {
    var target = start;
    var margin = const Duration(milliseconds: 600);
    for (var attempt = 0; attempt < 5; attempt++) {
      final took = await _ready(target);
      if (took == null || _unusable) return false;
      if (await _reach(target)) {
        await to.play();
        if (await _align(target)) {
          await _swap();
          return true;
        }
        if (cancelled()) return false;
        await to.pause();
      }
      if (_unusable) return false;
      if (attempt > 0) margin = took * 1.5 + const Duration(milliseconds: 500);
      target = from.position + margin * from.rate + _early;
      if (from.duration > Duration.zero && target > from.duration - const Duration(seconds: 1)) return false;
      await to.seek(target);
    }
    return false;
  }

  bool get _unusable => cancelled() || !from.playing;

  /// 等 [to] 缓冲到 [target] 之后一点；返回等了多久，太久或者不用等了是 null。
  Future<Duration?> _ready(Duration target) async {
    for (var waited = Duration.zero; waited < const Duration(seconds: 60); waited += _tick) {
      if (_unusable) return null;
      final end = to.duration;
      final enough = target + const Duration(milliseconds: 400);
      if (end > Duration.zero && (to.buffered >= enough || to.buffered >= end - const Duration(milliseconds: 500))) {
        return waited;
      }
      await Future<void>.delayed(_tick);
    }
    return null;
  }

  /// 等 [from] 放到 [target] 前一点点。已经放过去了，或者中途被拖到别处时返回 false。
  Future<bool> _reach(Duration target) async {
    for (var waited = Duration.zero; waited < const Duration(seconds: 12) && !_unusable; waited += _tick) {
      final gap = target - from.position;
      if (gap < Duration.zero || gap > const Duration(seconds: 6)) return false;
      if (gap <= _early * from.rate) return true;
      await Future<void>.delayed(_tick);
    }
    return false;
  }

  Future<bool> _align(Duration target) async {
    var waited = Duration.zero;
    while (to.position < target + const Duration(milliseconds: 40)) {
      if (_unusable || waited >= const Duration(milliseconds: 1500)) return false;
      waited += _tick;
      await Future<void>.delayed(_tick);
    }
    // 两边速度不一样时差距一直在变，对了也白对
    if (from.rate != to.rate) return true;
    for (var pass = 0; pass < 3; pass++) {
      await Future<void>.delayed(const Duration(milliseconds: 140));
      if (_unusable) return false;
      final ahead = to.position - from.position;
      if (ahead.abs() <= _tolerance * (pass + 1)) return true;
      if (ahead < Duration.zero) {
        _early += -ahead;
        return false;
      }
      if (ahead > const Duration(seconds: 2)) return false;
      await to.pause();
      await Future<void>.delayed(ahead * (1 / to.rate));
      await to.play();
    }
    return false;
  }

  Future<void> _swap() async {
    const steps = 8;
    for (var step = 1; step <= steps; step++) {
      if (cancelled()) return;
      await (to.setGain(step / steps), from.setGain(1 - step / steps)).wait;
      if (step < steps) await Future<void>.delayed(const Duration(milliseconds: 15));
    }
  }
}

/// 播放内核的音量是按立方换算成响度的，换声音时要按响度平均地换。
double volumeForGain(double volume, double gain) => volume * math.pow(gain.clamp(0, 1), 1 / 3);
