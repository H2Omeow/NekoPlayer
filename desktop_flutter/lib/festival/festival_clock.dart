import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'festival_zones.dart';
import 'new_year.dart';

/// 零点推荐看的视频，[at] 是正好该唱到零点的那一刻。
class MidnightVideo {
  const MidnightVideo({required this.bvid, required this.title, required this.artist, required this.at});

  final String bvid;
  final String title;
  final String artist;
  final Duration at;

  /// 服务器上可以换成别的；没连上时用这个。
  static const builtIn = MidnightVideo(
    bvid: 'BV1ad4y1V7wb',
    title: '恭喜发财',
    artist: '刘德华',
    at: Duration(milliseconds: 25400),
  );

  /// 明确写着没有才是 null；没提到、看不懂都用内置的。
  static MidnightVideo? parse(Map<Object?, Object?> body) {
    if (!body.containsKey('video')) return builtIn;
    final video = body['video'];
    if (video == null) return null;
    if (video case {
      'bvid': final String bvid,
      'title': final String title,
      'artist': final String artist,
      'at': final num at,
    } when RegExp(r'^BV[0-9A-Za-z]{10}$').hasMatch(bvid) && title.isNotEmpty && at >= 0) {
      return MidnightVideo(bvid: bvid, title: title, artist: artist, at: Duration(milliseconds: at.round()));
    }
    return builtIn;
  }
}

/// 问一次准确时间得到的回答。
class FestivalAnswer {
  const FestivalAnswer({required this.ahead, this.offset, this.video = MidnightVideo.builtIn});

  /// 准确时间比本机时钟快多少，慢就是负的。
  final Duration ahead;

  /// 按网络位置猜的时区，和 UTC 差多少分钟；猜不出来是 null。
  final int? offset;

  final MidnightVideo? video;

  /// [trip] 是请求一来一回花的时间，[received] 是收到回答时的本机时间。
  factory FestivalAnswer.parse(String text, {required Duration trip, required DateTime received}) {
    final body = jsonDecode(text);
    if (body is! Map || body['code'] != 0) throw const FormatException();
    final now = body['now'];
    if (now is! num || now <= 0) throw const FormatException();
    final offset = (body['offset'] as num?)?.toInt();
    final exact = DateTime.fromMillisecondsSinceEpoch(now.toInt()).add(trip ~/ 2);
    return FestivalAnswer(
      ahead: exact.difference(received),
      offset: offset != null && FestivalZone.valid(offset) ? offset : null,
      video: MidnightVideo.parse(body),
    );
  }
}

typedef FestivalFetch = Future<FestivalAnswer> Function();

Future<FestivalAnswer> fetchFestivalTime() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
  Future<FestivalAnswer> ask() async {
    final request = await client.getUrl(Uri.https('player.nekoh2o.top', '/festival/time'));
    request.followRedirects = false;
    // 连上之后才开始掐表：建立连接要来回好几趟，算进去就偏了
    final trip = Stopwatch()..start();
    final response = await request.close();
    trip.stop();
    final received = DateTime.now();
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 4096) throw const FormatException();
      bytes.addAll(chunk);
    }
    if (response.statusCode != HttpStatus.ok) throw const HttpException('');
    return FestivalAnswer.parse(utf8.decode(bytes), trip: trip.elapsed, received: received);
  }

  try {
    return await ask().timeout(const Duration(seconds: 10));
  } finally {
    client.close(force: true);
  }
}

enum FestivalSource { network, device }

/// 元旦倒计时按哪个时间、哪个时区走。问到一次准确时间，之后就用本机时钟加上差值。
///
/// 时间来源、时区或日子变了会通知。[start] 之前没有节日（[moment] 是 null），也不联网。
class FestivalClock extends ChangeNotifier {
  FestivalClock({FestivalFetch? fetch, DateTime Function()? now, int Function(DateTime utc)? deviceOffset})
    : _fetch = fetch ?? fetchFestivalTime,
      _now = now ?? DateTime.now,
      _deviceOffset = deviceOffset ?? ((utc) => utc.toLocal().timeZoneOffset.inMinutes);

  final FestivalFetch _fetch;
  final DateTime Function() _now;
  final int Function(DateTime utc) _deviceOffset;

  static const _key = 'nekoplayer.flutter.festival.v1';

  /// 窗口重新打开时，超过这么久就再问一次。
  static const _resumed = Duration(minutes: 10);

  /// 一直开着的话多久问一次。
  static const _open = Duration(hours: 1);

  /// 没问到，过一会儿再试。
  static const _retry = Duration(minutes: 5);

  /// 电脑睡着时定时器也停着，醒来接着数剩下的。所以节日前后每分钟看一眼，不一口气等到底。
  static const _look = Duration(minutes: 1);

  /// 本机的钟差了这么多，多半是时区设错了、钟是手动拨的，这时本机时区不能信。
  static const _wrong = Duration(minutes: 10);

  FestivalSource _source = FestivalSource.network;
  String _zone = FestivalZone.auto;
  FestivalAnswer? _answer;
  DateTime? _askedAt;
  bool _asking = false;
  bool _started = false;
  bool _disposed = false;

  /// 上次通知时是节日的哪一天，不在节日里是 null。
  int? _day;
  AppLifecycleListener? _window;
  Timer? _timer;

  /// 选择已经读出来，可以按它算时间了。
  bool get started => _started;

  FestivalSource get source => _source;

  /// 见 [FestivalZone]。
  String get zone => _zone;

  /// 用的是本机时间：自己选的，或者准确时间没问到。
  bool get fromDevice => _source == FestivalSource.device || _answer == null;

  /// 零点推荐看的视频；服务器说没有时是 null，相关的入口都不显示。
  MidnightVideo? get video => _answer == null ? MidnightVideo.builtIn : _answer!.video;

  DateTime get _utc => _now().add(fromDevice ? Duration.zero : _answer!.ahead).toUtc();

  /// 选 [zone] 的话和 UTC 差多少分钟。
  int offsetOf(String zone) {
    final device = _deviceOffset(_utc);
    if (zone == FestivalZone.auto) {
      // 开着代理时按网络位置猜的是别的国家，所以本机的钟对得上就信本机
      return !fromDevice && _answer!.ahead.abs() >= _wrong ? _answer!.offset ?? device : device;
    }
    return int.tryParse(zone) ?? device;
  }

  /// 当地的钟面时间，给 [NewYear] 用。
  DateTime get local => _utc.add(Duration(minutes: offsetOf(_zone)));

  NewYearMoment? get moment => _started ? NewYear.at(local) : null;

  Future<void> start() async {
    if (_started || _disposed) return;
    await _restore();
    if (_disposed) return;
    _started = true;
    _window = AppLifecycleListener(onShow: () => _wake(_resumed), onHide: () => _timer?.cancel());
    _tell();
    _wake(Duration.zero);
  }

  void choose({FestivalSource? source, String? zone}) {
    if (_disposed) return;
    _source = source ?? _source;
    _zone = zone ?? _zone;
    unawaited(_save());
    _tell();
    _wake(_open);
  }

  void _tell() {
    _day = moment?.day;
    notifyListeners();
  }

  /// 节日里每天零点，或者该再问一次时间的时候醒一次。
  void _wake(Duration maxAge) {
    if (!_started || _disposed) return;
    if (moment?.day != _day) _tell();
    final asked = _askedAt;
    final due = asked == null || _now().difference(asked).abs() >= (_answer == null ? _retry : maxAge);
    if (due && _needed) unawaited(_ask());
    _schedule();
  }

  bool get _needed =>
      NewYear.isNear(local) && (_source == FestivalSource.network || _zone == FestivalZone.auto);

  void _schedule() {
    _timer?.cancel();
    final stage = NewYear.untilStage(local) + const Duration(milliseconds: 20);
    final next = NewYear.isNear(local) ? _look : _open;
    _timer = Timer(stage < next ? stage : next, () => _wake(_open));
  }

  Future<void> _ask() async {
    if (_asking) return;
    _asking = true;
    _askedAt = _now();
    try {
      final answer = await _fetch();
      if (_disposed) return;
      _answer = answer;
      _tell();
      _schedule();
    } catch (_) {
      // 没问到就接着用上次的，或者用本机时间
    } finally {
      _asking = false;
    }
  }

  Future<void> _restore() async {
    try {
      final raw = await SharedPreferencesAsync().getString(_key);
      if (raw == null) return;
      final body = jsonDecode(raw) as Map<String, dynamic>;
      final zone = '${body['zone']}';
      final minutes = int.tryParse(zone);
      _source = body['source'] == FestivalSource.device.name ? FestivalSource.device : FestivalSource.network;
      _zone = zone == FestivalZone.device || (minutes != null && FestivalZone.valid(minutes)) ? zone : FestivalZone.auto;
    } catch (_) {
      // 读不出来就按默认的来
    }
  }

  Future<void> _save() async {
    try {
      await SharedPreferencesAsync().setString(_key, jsonEncode({'source': _source.name, 'zone': _zone}));
    } catch (_) {
      // 没存上只影响下次启动
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _window?.dispose();
    super.dispose();
  }
}
