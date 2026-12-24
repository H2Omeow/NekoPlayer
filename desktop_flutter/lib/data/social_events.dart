import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import '../i18n/app_language.dart';

/// 打开推送连接，一行一行给出收到的内容；断了就结束或抛错。
typedef SocialEventSource = Stream<String> Function(String token);

/// 社区的实时推送（SSE）。断开后自动重连，越连不上等得越久；连上了就从头算。
class SocialEvents {
  SocialEvents({required this.onEvent, required this.onConnection, SocialEventSource? source})
    : _source = source ?? _open;

  /// 服务器每 20 多秒发一次心跳，这么久什么都没收到就是连接已经断了。
  static const silence = Duration(seconds: 70);

  final void Function(String event, String data) onEvent;
  final void Function(bool connected) onConnection;
  final SocialEventSource _source;

  StreamSubscription<String>? _lines;
  Timer? _quiet;
  Timer? _retry;
  String Function()? _token;
  int _attempts = 0;
  bool _connected = false;
  String _event = 'message';
  final _data = <String>[];

  /// 当前连着没有。
  bool get connected => _connected;

  /// [token] 每次重连时重新取。
  void start(String Function() token) {
    stop();
    _token = token;
    _attempts = 0;
    _connect();
  }

  void stop() {
    _token = null;
    _retry?.cancel();
    _retry = null;
    _hangUp();
  }

  void _hangUp() {
    _quiet?.cancel();
    unawaited(_lines?.cancel());
    _lines = null;
    _setConnected(false);
  }

  /// 收到东西就重新数；数满了还没动静就换一条连接。
  void _heard() {
    _quiet?.cancel();
    _quiet = Timer(silence, _reconnect);
  }

  void _connect() {
    _retry = null;
    final token = _token?.call() ?? '';
    if (token.isEmpty) return;
    _event = 'message';
    _data.clear();
    _heard();
    _lines = _source(token).listen(_onLine, onError: (Object _) => _reconnect(), onDone: _reconnect);
  }

  void _reconnect() {
    _hangUp();
    if (_token == null) return;
    _attempts += 1;
    _retry = Timer(Duration(seconds: 1 << math.min(_attempts, 6)), _connect);
  }

  void _setConnected(bool value) {
    if (_connected == value) return;
    _connected = value;
    onConnection(value);
  }

  void _onLine(String line) {
    _heard();
    if (line.isEmpty) {
      if (_data.isNotEmpty) {
        final event = _event, data = _data.join('\n');
        _event = 'message';
        _data.clear();
        if (event == 'ready') {
          _attempts = 0;
          _setConnected(true);
        } else {
          onEvent(event, data);
        }
      }
      return;
    }
    if (line.startsWith(':')) return;
    final colon = line.indexOf(':');
    final field = colon < 0 ? line : line.substring(0, colon);
    final value = colon < 0 ? '' : line.substring(colon + 1).replaceFirst(RegExp('^ '), '');
    if (field == 'event') _event = value;
    if (field == 'data') _data.add(value);
  }

  static Stream<String> _open(String token) async* {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15)
      ..idleTimeout = const Duration(minutes: 10);
    try {
      final request = await client.getUrl(Uri.https('player.nekoh2o.top', '/social/events'));
      request.followRedirects = false;
      request.headers
        ..set(HttpHeaders.authorizationHeader, 'Bearer $token')
        ..set(HttpHeaders.acceptHeader, 'text/event-stream')
        ..set(HttpHeaders.acceptLanguageHeader, AppLanguage.currentTag);
      final response = await request.close();
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
      yield* response.transform(utf8.decoder).transform(const LineSplitter());
    } finally {
      client.close(force: true);
    }
  }
}
