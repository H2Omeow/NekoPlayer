import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../domain/online_music.dart';
import '../i18n/app_language.dart';
import '../i18n/tr.dart';
import 'song_fingerprint.dart';

/// 认出来的一首歌。
class RecognizedSong {
  const RecognizedSong({required this.title, required this.artist, this.artwork = '', required this.at});

  final String title;
  final String artist;
  final String artwork;
  final DateTime at;

  /// 拿去搜歌的词。
  String get query => [_withoutBrackets(title), artist].where((part) => part.isNotEmpty).join(' ');

  bool sameSong(RecognizedSong other) => title == other.title && artist == other.artist;

  Map<String, dynamic> toJson() => {
    'title': title,
    'artist': artist,
    'artwork': artwork,
    'at': at.millisecondsSinceEpoch,
  };

  static RecognizedSong? fromJson(Object? json) {
    if (json is! Map) return null;
    final title = json['title'];
    final artist = json['artist'];
    final at = json['at'];
    if (title is! String || title.isEmpty || artist is! String || at is! int) return null;
    final artwork = json['artwork'];
    return RecognizedSong(
      title: title,
      artist: artist,
      artwork: artwork is String ? artwork : '',
      at: DateTime.fromMillisecondsSinceEpoch(at),
    );
  }
}

class RecognizeException implements Exception {
  const RecognizeException(this.message, {this.busy = false});
  final String message;

  /// 问得太勤被拒绝了，接着问也没用。
  final bool busy;
  @override
  String toString() => message;
}

/// 拿声纹去问 Shazam 是哪首歌。只发声纹，不发录音；每次的编号都重新随机，对不上是谁。
class SongRecognizer {
  SongRecognizer({Future<(int, String)> Function(Uri address, String language, String body)? send, this.now = DateTime.now})
    : _send = send ?? _post;

  /// 发出去，拿回状态码和内容。
  final Future<(int, String)> Function(Uri address, String language, String body) _send;
  final DateTime Function() now;

  static const _limit = Duration(seconds: 12);

  /// 没有这首歌返回 null。
  Future<RecognizedSong?> ask(SongFingerprint fingerprint) async {
    final (language, country) = switch (AppLanguage.currentTag) {
      'en' => ('en-US', 'US'),
      'ja' => ('ja-JP', 'JP'),
      'zh-TW' => ('zh-TW', 'TW'),
      _ => ('zh-CN', 'CN'),
    };
    final address = Uri.https('amp.shazam.com', '/discovery/v5/$language/$country/web/-/tag/${_uuid()}/${_uuid()}', {
      'sync': 'true',
      'webv3': 'true',
      'sampling': 'true',
      'connected': '',
      'shazamapiversion': 'v3',
      'sharehub': 'true',
      'hubv5minorversion': 'v5.1',
      'hidelb': 'true',
      'video': 'v3',
    });
    final int status;
    final String answer;
    try {
      (status, answer) = await _send(
        address,
        language,
        jsonEncode({
          'timezone': 'Asia/Shanghai',
          'signature': {'uri': fingerprint.uri, 'samplems': fingerprint.milliseconds},
          'timestamp': now().millisecondsSinceEpoch,
          'context': <String, Object>{},
          'geolocation': <String, Object>{},
        }),
      ).timeout(_limit);
    } on TimeoutException {
      throw RecognizeException(tr('识别服务没有回应，再试一次'));
    } on IOException {
      throw RecognizeException(tr('连不上识别服务，检查一下网络'));
    }
    if (status == 429) throw RecognizeException(tr('识别得太频繁了，过一分钟再试'), busy: true);
    try {
      if (status == 200) return parse(jsonDecode(answer), now(), fingerprint.milliseconds);
    } on FormatException {
      // 和状态不对一样处理
    }
    throw RecognizeException(tr('识别服务出错了（{code}）', {'code': status}));
  }

  static Future<(int, String)> _post(Uri address, String language, String body) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 8);
    try {
      final request = await client.postUrl(address);
      request.headers
        ..contentType = ContentType.json
        ..set(HttpHeaders.acceptLanguageHeader, language);
      request.add(utf8.encode(body));
      final response = await request.close().timeout(_limit);
      return (response.statusCode, await response.transform(utf8.decoder).join().timeout(_limit));
    } finally {
      client.close(force: true);
    }
  }

  /// [milliseconds] 是这次问的声纹有多长。
  static RecognizedSong? parse(Object? answer, DateTime at, int milliseconds) {
    if (answer is! Map) throw const FormatException('not an object');
    final track = answer['track'];
    if (track is! Map) return null;
    final title = track['title'];
    if (title is! String || title.trim().isEmpty || !_steady(answer['matches'], milliseconds)) return null;
    final artist = track['subtitle'];
    final images = track['images'];
    final artwork = images is Map ? images['coverart'] : null;
    return RecognizedSong(
      title: title.trim(),
      artist: artist is String ? artist.trim() : '',
      artwork: artwork is String && artwork.startsWith('https://') ? artwork : '',
      at: at,
    );
  }

  /// 同一首歌放快放慢时，节奏和音高会差一样多；两个对不上的多半是碰巧像，当成没认出来。
  /// 听得越久量得越准，界线也越严：实测 4 秒时认对的最多差 0.0044，12 秒时认错的最少差 0.0031。
  static bool _steady(Object? matches, int milliseconds) {
    if (matches is! List || matches.isEmpty) return true;
    return matches.whereType<Map>().any((match) {
      final time = match['timeskew'];
      final pitch = match['frequencyskew'];
      return time is! num || pitch is! num || (time - pitch).abs() * milliseconds < 25;
    });
  }

  static final _random = Random.secure();

  static String _uuid() {
    final bytes = List.generate(16, (_) => _random.nextInt(256));
    bytes[6] = bytes[6] & 0x0F | 0x40;
    bytes[8] = bytes[8] & 0x3F | 0x80;
    final hex = bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }
}

/// 在搜到的歌里挑出认出来的那一首；都不像就返回 null，免得放错。
OnlineSong? closestSong(List<OnlineSong> songs, RecognizedSong wanted) {
  OnlineSong? best;
  var highest = 0.0;
  for (final song in songs) {
    final title = likeness(song.title, wanted.title);
    final artist = likeness(song.artist, wanted.artist);
    // 歌手对不上的是翻唱或者重名；一边写的是外文名没法比时，歌名一样就算
    if (title < .6 || artist == 0 && (title < 1 || _han.hasMatch(song.artist) == _han.hasMatch(wanted.artist))) continue;
    final score = title * 2 + artist;
    if (score > highest) {
      highest = score;
      best = song;
    }
  }
  return best;
}

/// 两段名字有多像，0 到 1。大小写、标点、括号里的补充都不算；中文按字比，外文按词比。
double likeness(String a, String b) {
  final first = _words(a);
  final second = _words(b);
  if (first.isEmpty || second.isEmpty) return 0;
  final left = List.of(second);
  final same = first.where(left.remove).length;
  return same / max(first.length, second.length);
}

final _han = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff]');

/// 汉字和假名一个字算一个词，别的文字连着的算一个词。
final _word = RegExp(r'[\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff]|(?:(?![\u3040-\u30ff\u3400-\u9fff\uf900-\ufaff])[\p{L}\p{M}\p{N}])+', unicode: true);

List<String> _words(String text) => [for (final match in _word.allMatches(_withoutBrackets(text).toLowerCase())) match[0]!];

String _withoutBrackets(String text) {
  final plain = text.replaceAll(RegExp(r'\([^)]*\)|（[^）]*）|\[[^\]]*\]|【[^】]*】'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();
  return plain.isEmpty ? text.trim() : plain;
}
