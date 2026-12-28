import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../domain/online_music.dart';
import '../i18n/tr.dart';

/// 现在能不能用 Cit。[unknown] 是还没问过服务器。
enum CitAccess { unknown, ok, closed, login, sponsor, down }

/// 全站最近一分钟取了几次地址，所有人共用。
typedef CitUsage = ({int used, int limit});

/// 次数用完了。这时不改走官方，也不再去问服务器，等 [CitSource.wait] 过了再说。
class CitBusyException extends MusicSearchException {
  const CitBusyException(super.message);
}

typedef CitReply = ({int status, Map<String, dynamic>? body});
typedef CitSend = Future<CitReply> Function(String method, String path, String token, Map<String, dynamic>? body);

/// Cit 音源：向自己的服务器要播放地址，汽水和咪咕也在那里搜。密钥只在服务器上。
class CitSource extends ChangeNotifier {
  CitSource({required String Function() token, CitSend? send, DateTime Function()? clock})
    : _token = token,
      _send = send ?? sendCitRequest,
      _clock = clock ?? DateTime.now;

  final String Function() _token;
  final CitSend _send;
  final DateTime Function() _clock;

  /// 能选的平台。酷我（kw）多半取不到歌，QQ（tx）搜不出来，等 Cit 那边好了再放进来。
  static const searchable = [MusicProvider.netease, MusicProvider.kugou, ...own];

  /// 搜索也要经 Cit、没有官方可换的平台。
  static const own = [MusicProvider.pluginQishui, MusicProvider.gatewayMigu];

  /// 在 Cit 这一组里的叫法，不带「内置」。
  static String labelOf(MusicProvider provider) => switch (provider) {
    MusicProvider.pluginQishui => tr('汽水'),
    MusicProvider.gatewayMigu => tr('咪咕'),
    _ => provider.label,
  };

  static const _platforms = {
    MusicProvider.netease: 'wy',
    MusicProvider.kugou: 'kg',
    MusicProvider.gatewayKuwo: 'kw',
    MusicProvider.gatewayTencent: 'tx',
    MusicProvider.pluginQishui: 'qs',
    MusicProvider.gatewayMigu: 'mg',
  };

  /// 设置里的音质和两个平台自己的叫法，换成服务器认的几种。
  static const _qualities = {
    'standard': '128k',
    '128': '128k',
    'higher': '192k',
    '192': '192k',
    'exhigh': '320k',
    '320': '320k',
    'lossless': 'flac',
  };
  static const _known = ['128k', '192k', '320k', 'flac', 'hires'];

  static String qualityOf(String preferred) =>
      _qualities[preferred] ?? (_known.contains(preferred) ? preferred : 'hires');

  /// 反过来，改走官方时要用平台自己的叫法。
  static String officialQuality(String quality) => switch (quality) {
    '128k' => 'standard',
    '192k' => 'higher',
    '320k' => 'exhigh',
    'flac' => 'lossless',
    _ => quality,
  };

  static final qualities = AudioQuality.supported(MusicProvider.gatewayKuwo);

  CitAccess access = CitAccess.unknown;
  CitUsage? usage;

  /// 上一首没走成 Cit、改走官方的原因。
  String? note;
  DateTime? _until;
  bool _disposed = false;
  int _request = 0;

  /// 还要等多久才能再取地址。
  Duration get wait {
    final left = _until?.difference(_clock());
    return left == null || left.isNegative ? Duration.zero : left;
  }

  int get waitSeconds => (wait.inMilliseconds / 1000).ceil();

  static String busyMessage(int seconds) => tr('现在用 Cit 的人太多，请 {count} 秒后再试', {'count': seconds});

  bool handles(OnlineSong song) => song.via == OnlineSong.cit && _platforms.containsKey(song.provider);

  /// 只能经 Cit 放的歌。
  bool isOwn(OnlineSong song) => handles(song) && own.contains(song.provider);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _readUsage(Object? value) {
    if (value is! Map) return;
    final used = value['used'], limit = value['limit'], wait = value['wait'];
    if (used is! num || limit is! num) return;
    usage = (used: used.toInt(), limit: limit.toInt());
    _until = used >= limit && wait is num && wait > 0 ? _clock().add(Duration(milliseconds: wait.toInt())) : null;
  }

  /// 问一下能不能用、最近一分钟用了几次。
  Future<void> refresh() async {
    final request = ++_request;
    final token = _token();
    CitAccess next;
    Object? data;
    try {
      final reply = await _send('GET', '/cloud/cit', token, null);
      data = reply.body?['data'];
      next = reply.status == 401
          ? CitAccess.login
          : reply.status >= 500
          ? CitAccess.down
          // 服务器还没有这个接口时，回来的是网页或者 404
          : data is! Map
          ? CitAccess.closed
          : switch (data['access']) {
              'ok' => CitAccess.ok,
              'login' => CitAccess.login,
              'sponsor' => CitAccess.sponsor,
              'down' => CitAccess.down,
              _ => CitAccess.closed,
            };
    } on Exception {
      next = CitAccess.down;
    }
    if (_disposed || request != _request || token != _token()) return;
    access = next;
    if (data is Map) _readUsage(data['usage']);
    _notify();
  }

  /// 在 Cit 上搜汽水、咪咕，也算全站的次数。它只给一页。
  Future<SearchPage> search(MusicProvider provider, String keyword) async {
    final data = await _ask('/cloud/cit/search', {'plat': _platforms[provider], 'keyword': keyword});
    final rows = data is Map && data['songs'] is List ? data['songs'] as List : const [];
    String text(Map row, String name) => row[name] is String ? row[name] as String : '';
    return SearchPage(
      hasMore: false,
      songs: [
        for (final row in rows.whereType<Map>())
          if (text(row, 'id').isNotEmpty && text(row, 'title').isNotEmpty)
            OnlineSong(
              provider: provider,
              id: text(row, 'id'),
              title: text(row, 'title'),
              artist: text(row, 'artist'),
              album: text(row, 'album'),
              artwork: text(row, 'artwork'),
              via: OnlineSong.cit,
            ),
      ],
    );
  }

  /// 每首歌只问一次想要的音质，不一个个试：每问一次都算全站的次数。
  Future<ResolvedAudio> resolve(OnlineSong song, String preferred, {bool exact = false}) async {
    final quality = qualityOf(preferred);
    final data = await _ask('/cloud/cit/url', {
      'plat': _platforms[song.provider],
      'id': song.provider == MusicProvider.kugou ? song.hash : song.id,
      'quality': quality,
    });
    final uri = data is Map && data['url'] is String ? Uri.tryParse(data['url'] as String) : null;
    if (uri == null || !const ['http', 'https'].contains(uri.scheme) || uri.host.isEmpty) {
      return _fail(null, tr('Cit 暂时用不了，请稍后再试'));
    }
    final got = '${(data as Map)['quality'] ?? quality}';
    if (exact && got != quality) return _fail(null, tr('没有这种音质'));
    access = CitAccess.ok;
    note = null;
    _notify();
    return ResolvedAudio(
      uri,
      got,
      size: (data['size'] as num?)?.toInt() ?? 0,
      // 地址里看不出格式时，下载要靠这个起扩展名
      format: _extension.hasMatch(uri.path) ? '' : const ['flac', 'hires'].contains(got) ? 'flac' : 'mp3',
    );
  }

  /// 问一次服务器，返回 data；没给时说明原因，并记下现在能不能用。
  Future<Object?> _ask(String path, Map<String, dynamic> question) async {
    if (wait > Duration.zero) throw CitBusyException(busyMessage(waitSeconds));
    final token = _token();
    if (token.isEmpty) return _fail(CitAccess.login, tr('Cit 音源需要登录后使用'));
    final CitReply reply;
    try {
      reply = await _send('POST', path, token, question);
    } on Exception {
      throw MusicSearchException(tr('无法连接服务器，请检查网络'));
    }
    final body = reply.body;
    if (body == null) return _fail(CitAccess.closed, tr('Cit 音源暂未开放'));
    final data = body['data'];
    _request++; // 这之前发出的状态查询已经过时
    _readUsage(data is Map ? data['usage'] : body['usage']);
    final message = body['msg'] is String ? tr(body['msg'] as String) : tr('Cit 暂时用不了，请稍后再试');
    if (reply.status == 429 && body['reason'] == 'cit') {
      final seconds = (body['retryAfter'] as num?)?.toInt().clamp(1, 600) ?? 60;
      _until = _clock().add(Duration(seconds: seconds));
      access = CitAccess.ok;
      _notify();
      throw CitBusyException(busyMessage(seconds));
    }
    if (reply.status == 401) return _fail(CitAccess.login, message);
    if (reply.status != 200) {
      return switch (body['reason']) {
        'cit_sponsor' => _fail(CitAccess.sponsor, message),
        'cit_closed' => _fail(CitAccess.closed, message),
        'cit_down' => _fail(CitAccess.down, message),
        _ => _fail(null, message),
      };
    }
    return data;
  }

  static final _extension = RegExp(r'\.(mp3|flac|m4a|aac|ogg|opus|wav|ape|wma|alac)$', caseSensitive: false);

  Never _fail(CitAccess? next, String message) {
    if (next != null) access = next;
    _notify();
    throw AudioUnavailableException(message);
  }

  /// 这首没走成 Cit，用官方的放了。
  void fellBack(String reason) {
    note = reason;
    _notify();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

Future<CitReply> sendCitRequest(String method, String path, String token, Map<String, dynamic>? body) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    Future<CitReply> run() async {
      final request = await client.openUrl(method, Uri.parse('https://player.nekoh2o.top$path'));
      request.followRedirects = false;
      if (token.isNotEmpty) request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      }
      final response = await request.close();
      final text = await response.transform(const Utf8Decoder(allowMalformed: true)).join();
      try {
        final decoded = jsonDecode(text);
        return (status: response.statusCode, body: decoded is Map<String, dynamic> ? decoded : null);
      } on FormatException {
        return (status: response.statusCode, body: null);
      }
    }

    return await run().timeout(const Duration(seconds: 20));
  } finally {
    client.close(force: true);
  }
}
