import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../domain/library.dart';
import 'festival_clock.dart';
import 'midnight_plan.dart';
import 'new_year.dart';

/// 零点时用哪个播放器放：视频页或音乐播放器。
abstract class MidnightPlayer {
  /// 比该开始的时候早这么多打开；加载好了先停在开头等。
  Duration get early => Duration.zero;
  double get rate;

  /// 现在放到哪里；还没出声、没出画面、卡住了都是 null。
  Duration? get position;

  /// 确定放不了。
  bool get failed;

  /// 用户自己关掉了，或者换成了别的。
  bool get abandoned;

  /// 比该开始的时候早这么多去取要用的东西。
  Duration get prepareAhead => const Duration(minutes: 2);

  /// 提前把要用的东西取好。
  Future<void> prepare();

  /// 从 [start] 开始放；只会从头放的可以不管它，之后会跳过去。
  Future<void> open(Duration start);

  Future<void> hold();
  Future<void> go();
  Future<void> seek(Duration position);

  /// 放不了时换个办法；没有别的办法就返回 false。
  Future<bool> rescue() async => false;
}

/// 踩点跨年：记住选了什么，算好时间，到点打开，和零点对齐一次。
///
/// 窗口收起来时也照样走，所以用自己的定时器，不跟着界面。
class MidnightShow extends ChangeNotifier {
  MidnightShow({
    required this.clock,
    required this.enabled,
    required this.videoPlayer,
    required this.songPlayer,
    this.onTrouble,
  }) {
    clock.addListener(refresh);
  }

  final FestivalClock clock;

  /// 关掉节日主题以后就不放了。
  final bool Function() enabled;
  final MidnightPlayer Function(MidnightVideo video) videoPlayer;
  final MidnightPlayer Function(Track track) songPlayer;

  /// 选的那个放不了。
  final void Function(MidnightPlan plan)? onTrouble;

  static const _key = 'nekoplayer.flutter.festival.midnight.v1';

  /// 时钟中途会重新对，电脑睡着时定时器也停着，所以分很多次走近，醒来最多晚这么久。
  static const _walk = Duration(seconds: 30);

  /// 打开以后这么久还没动静，就当放不了。
  static const _patience = Duration(seconds: 25);

  /// 跳一下要花的时间，对齐时先算进去。
  static const _jump = Duration(milliseconds: 120);

  MidnightPlan? _plan;
  Timer? _timer;
  bool _prepared = false;
  bool _opened = false;
  bool _disposed = false;

  /// 正在打开和对齐的那一次；改了主意就换掉，旧的自己停下。
  Object? _run;

  MidnightPlan? get plan => _plan;

  /// 到点了，已经打开。
  bool get showing => _opened;

  /// 零点那一刻放到哪里；选的是视频而服务器说没有时是 null。
  Duration? get at => switch (_plan) {
    null => null,
    final plan when plan.video => clock.video?.at,
    final plan => plan.at,
  };

  /// 当地几点几分几秒开始放。
  DateTime? get startTime {
    final at = this.at;
    final player = _player();
    return at == null || player == null
        ? null
        : DateTime.utc(_plan!.year).subtract(at * (1 / player.rate));
  }

  Future<void> restore() async {
    try {
      final raw = await SharedPreferencesAsync().getString(_key);
      if (!_disposed && raw != null) _plan ??= MidnightPlan.fromJson(jsonDecode(raw));
    } catch (_) {
      // 读不出来就当没选过
    }
    refresh();
  }

  /// null 是取消。
  void choose(MidnightPlan? plan) {
    if (_disposed) return;
    _run = null;
    _opened = _prepared = false;
    _set(plan);
    refresh();
  }

  void _set(MidnightPlan? plan) {
    _plan = plan;
    unawaited(_save(plan));
  }

  Future<void> _save(MidnightPlan? plan) async {
    try {
      final store = SharedPreferencesAsync();
      await (plan == null ? store.remove(_key) : store.setString(_key, jsonEncode(plan.toJson())));
    } catch (_) {
      // 没存上只影响重启以后
    }
  }

  MidnightPlayer? _player() {
    final plan = _plan;
    if (plan == null) return null;
    if (plan.track case final track?) return songPlayer(track);
    final video = clock.video;
    return video == null ? null : videoPlayer(video);
  }

  /// 时钟、设置变了以后重新算一遍。
  void refresh() {
    _timer?.cancel();
    if (_disposed) return;
    final local = clock.local;
    if (_run == null && clock.started && _plan != null && _over(_plan!, local)) _set(null);
    if (_plan == null) _opened = _prepared = false;
    notifyListeners();
    final player = _player();
    if (!clock.started || player == null || _opened || !enabled()) return;
    final wait =
        MidnightTiming.untilStart(at: at!, left: NewYear.toMidnight(local), rate: player.rate) - player.early;
    if (wait <= Duration.zero) {
      unawaited(_open(_plan!, player, at!));
      return;
    }
    final ahead = player.prepareAhead;
    if (wait <= ahead && !_prepared) {
      _prepared = true;
      // 取到以后倍速可能变了，重新算；取不到也不要紧，到点了会再试
      player.prepare().then((_) => refresh()).ignore();
    }
    final next = wait > ahead ? wait - ahead : wait;
    _timer = Timer(next < _walk ? next : _walk, refresh);
  }

  /// 那一年已经到了，或者早就过了。
  static bool _over(MidnightPlan plan, DateTime local) => !local.isBefore(DateTime.utc(plan.year));

  Future<void> _open(MidnightPlan plan, MidnightPlayer player, Duration at) async {
    final run = _run = Object();
    _opened = true;
    bool gone() => !identical(run, _run);
    var played = false;
    try {
      played = await _play(player, at, gone) || !gone() && await player.rescue();
    } catch (_) {
      // 下面会说放不了
    }
    if (gone()) return;
    _run = null;
    if (!played) {
      _set(null);
      onTrouble?.call(plan);
    }
    refresh();
  }

  /// 打开，停在开头等到该开始的时候，真的动起来以后核对一次。返回 false 是放不了。
  Future<bool> _play(MidnightPlayer player, Duration at, bool Function() gone) async {
    Duration should() => MidnightTiming.position(at: at, left: NewYear.toMidnight(clock.local), rate: player.rate);
    final now = should();
    await player.open(now > Duration.zero ? now : Duration.zero);
    if (!await _moving(player, gone)) return gone() || player.abandoned;
    final early = Duration.zero - should();
    if (early > MidnightTiming.tolerance) {
      await player.hold();
      await player.seek(Duration.zero);
      await Future<void>.delayed(Duration.zero - should() * (1 / player.rate));
      if (gone() || player.abandoned) return true;
      await player.go();
      if (!await _moving(player, gone)) return gone() || player.abandoned;
    }
    // 刚动起来的时候报的位置还不稳
    await Future<void>.delayed(const Duration(milliseconds: 300));
    final position = player.position;
    if (gone() || position == null) return true;
    final target = should();
    if ((target - position).abs() >= MidnightTiming.tolerance) await player.seek(target + _jump * player.rate);
    return true;
  }

  static Future<bool> _moving(MidnightPlayer player, bool Function() gone) async {
    const step = Duration(milliseconds: 40);
    for (var waited = Duration.zero; waited < _patience; waited += step) {
      if (gone()) return false;
      if (player.position != null) return true;
      if (player.failed || player.abandoned) return false;
      await Future<void>.delayed(step);
    }
    return false;
  }

  @override
  void dispose() {
    _disposed = true;
    _run = null;
    _timer?.cancel();
    clock.removeListener(refresh);
    super.dispose();
  }
}
