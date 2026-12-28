import 'stats_data.dart';

/// 算一首歌（一个视频）真正放了多久：暂停、缓冲、拖动都不算，倍速按真实过去的时间算。
///
/// 不到 [least] 的当作划过去了，不记。放着的时候每 [part] 记一段，软件突然被关掉也只丢最后几分钟。
/// 安卓端的 PlayRecorder.kt 是同一套算法。
class PlayRecorder {
  PlayRecorder({required this.save, required this.clock, DateTime Function()? now}) : _now = now ?? DateTime.now;

  final void Function(StatItem item, DateTime start, int seconds, int plays, int finished) save;

  /// 只往前走的时钟。
  final Duration Function() clock;
  final DateTime Function() _now;

  static const least = Duration(seconds: 10);
  static const part = Duration(minutes: 5);
  static const tickEvery = Duration(minutes: 1);

  /// 电脑睡眠再醒来，中间那段不算。
  static const _longestStep = Duration(seconds: 150);

  StatItem? _item;
  bool _playing = false;
  double _speed = 1;
  Duration _length = Duration.zero;

  Duration _last = Duration.zero;
  DateTime _partStart = DateTime(0);
  Duration _part = Duration.zero;

  /// 这一遍一共放了多久，和走过了多少内容。
  Duration _heard = Duration.zero;
  Duration _content = Duration.zero;
  bool _counted = false;

  /// 放到了头；[_finished] 是已经记下来了。
  bool _done = false;
  bool _finished = false;

  /// 现在放的是什么、在不在出声。每次有变化时叫一下。
  void update(StatItem? next, {required bool playing, double speed = 1, Duration length = Duration.zero}) {
    _settle();
    if (next?.key != _item?.key) {
      _flush();
      _fresh();
      _length = Duration.zero;
    }
    // 名字可能后来才知道
    _item = next;
    if (length > Duration.zero) _length = length;
    _speed = speed;
    final on = playing && next != null;
    if (_playing && !on) _flush();
    if (on && !_playing) _partStart = _now().subtract(_part);
    _playing = on;
    _last = clock();
  }

  /// 放到了头，接下来不管是不是同一首都算新的一遍。
  void ended() {
    _settle();
    // 拖到最后放完的不算听完
    _done = _length > Duration.zero ? _content * 2 >= _length : _heard >= least;
    _flush();
    _fresh();
  }

  /// 放着的时候隔一会儿叫一次。
  void tick() {
    _settle();
    if (_part >= part || _part > Duration.zero && _now().hour != _partStart.hour) _flush();
  }

  void _settle() {
    final now = clock();
    if (_playing) {
      var passed = now - _last;
      if (passed < Duration.zero) passed = Duration.zero;
      if (passed > _longestStep) passed = _longestStep;
      if (_part == Duration.zero) _partStart = _now().subtract(passed);
      _part += passed;
      _heard += passed;
      _content += passed * _speed;
    }
    _last = now;
  }

  void _flush() {
    final item = _item;
    if (item == null) return;
    final finishing = !_finished && (_done || _length > Duration.zero && _content >= _length * .9);
    if (_heard < least && !finishing) return;
    final seconds = _part.inSeconds;
    if (seconds <= 0 && _counted && !finishing) return;
    save(item, _partStart, seconds, _counted ? 0 : 1, finishing ? 1 : 0);
    _part -= Duration(seconds: seconds);
    _partStart = _now().subtract(_part);
    _counted = true;
    if (finishing) _finished = true;
  }

  void _fresh() {
    _part = _heard = _content = Duration.zero;
    _counted = _done = _finished = false;
  }
}
