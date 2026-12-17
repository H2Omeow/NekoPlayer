import 'dart:async';

import '../domain/lyric_source.dart';
import '../domain/online_music.dart';
import '../i18n/tr.dart';
import 'site_client.dart';

/// 本站的共享歌词：按视频存，服务端见 `deploy/shared-lyrics.mjs`。
class SharedLyrics {
  SharedLyrics({SiteClient? client, required this.token}) : client = client ?? SiteClient();

  final SiteClient client;
  final String Function() token;

  bool get signedIn => token().isNotEmpty;

  /// 没人修正过时是 null。读取放在播放的路上，本站慢的时候不能一直等。
  Future<SongLyric?> get(String video) async => _parse(
    await client
        .social('social/lyrics', token(), query: {'video': video}, allowAnonymous: true)
        .timeout(const Duration(seconds: 4)),
  );

  Future<SongLyric?> save(String video, SongLyric lyric) async => _parse(
    await client.social(
      'social/lyrics',
      token(),
      method: 'PUT',
      body: {'video': video, 'lyric': lyric.lyric, 'translation': lyric.translation},
    ),
  );

  /// 撤回自己的修正；返回退回到的上一份，没有就是 null。
  Future<SongLyric?> withdraw(String video) async =>
      _parse(await client.social('social/lyrics', token(), method: 'DELETE', query: {'video': video}));

  SongLyric? _parse(Map<String, dynamic> body) {
    if (!body.containsKey('lyric')) throw MusicSearchException(tr('本站还没有开放歌词共享'));
    final row = body['lyric'];
    if (row is! Map) return null;
    final lyric = SongLyric(
      lyric: '${row['lyric'] ?? ''}',
      translation: '${row['translation'] ?? ''}',
      origin: LyricOrigin.shared,
      author: '${row['userName'] ?? ''}',
      owned: row['owned'] == true,
    );
    return lyric.lines.isEmpty ? null : lyric;
  }
}
