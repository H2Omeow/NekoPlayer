import '../i18n/tr.dart';
import 'dart:async';

import '../data/account_store.dart';
import '../data/site_client.dart';
import '../domain/online_music.dart';
import '../domain/social.dart';

class SocialRepository {
  SocialRepository({required this.client, required this.accounts});
  final SiteClient client;
  final AccountStore accounts;

  String get _token => accounts.siteToken;

  Future<Map<String, dynamic>> _call(
    String path, {
    String method = 'GET',
    Map<String, String>? query,
    Map<String, dynamic>? body,
    bool anonymous = false,
  }) async {
    if (_token.isEmpty && !anonymous) {
      throw MusicSearchException(tr('请先登录 NekoPlayer 账号。'));
    }
    return client.social(
      path,
      _token,
      method: method,
      query: query,
      body: body,
      allowAnonymous: anonymous,
    );
  }

  Future<Set<String>> presence(List<String> ids) async {
    final unique = ids.where((id) => id.isNotEmpty).toSet().take(100).toList();
    if (unique.isEmpty) return <String>{};
    final body = await _call('social/presence', query: {'ids': unique.join(',')});
    final online = body['online'];
    if (online is! Map) return <String>{};
    return {
      for (final entry in online.entries)
        if (entry.value == true) entry.key.toString(),
    };
  }

  Future<List<SocialConversation>> conversations() async {
    final body = await _call('social/conversations');
    return [
      for (final row in socialMaps(body['conversations']))
        SocialConversation.fromJson(row),
    ]..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
  }

  Future<SocialConversation> openConversation(String peerId) async {
    final existing = await _call(
      'social/conversations/with/${Uri.encodeComponent(peerId)}',
    );
    final conversation = existing['conversation'];
    if (conversation is Map<String, dynamic>) {
      return SocialConversation.fromJson(conversation);
    }
    final created = await _call(
      'social/conversations',
      method: 'POST',
      body: {'peer': peerId},
    );
    final value = created['conversation'];
    if (value is! Map<String, dynamic>) {
      throw       MusicSearchException(tr('无法创建会话。'));
    }
    return SocialConversation.fromJson(value);
  }

  Future<List<SocialMessage>> messages(
    String conversationId, {
    int afterSeq = 0,
  }) async {
    final body = await _call(
      'social/conversations/${Uri.encodeComponent(conversationId)}/messages',
      query: {'limit': '100', if (afterSeq > 0) 'afterSeq': '$afterSeq'},
    );
    return [
      for (final row in socialMaps(body['messages'])) SocialMessage.fromJson(row),
    ];
  }

  Future<int> markRead(String conversationId, int seq) async {
    final body = await _call(
      'social/conversations/${Uri.encodeComponent(conversationId)}/read',
      method: 'POST',
      body: {'seq': seq},
    );
    return (body['unread'] as num?)?.toInt() ?? 0;
  }

  Future<SocialMessage> sendMessage({
    required String to,
    required String kind,
    String text = '',
    Map<String, dynamic>? song,
    String platform = '',
    required String clientId,
  }) async {
    final body = await _call(
      'social/messages',
      method: 'POST',
      body: {
        'to': to,
        'kind': kind,
        'body': text,
        'clientId': clientId,
        'song': ?song,
        if (platform.isNotEmpty) 'platform': platform,
      },
    );
    final value = body['message'];
    if (value is! Map<String, dynamic>) {
      throw       MusicSearchException(tr('消息发送失败。'));
    }
    return SocialMessage.fromJson(value);
  }

  Future<void> deleteMessage(String id) async {
    await _call('social/messages/${Uri.encodeComponent(id)}', method: 'DELETE');
  }

  Future<List<SocialProfile>> search(String query) async {
    final body = await _call(
      'social/users/search',
      query: {'q': query},
    );
    return [
      for (final row in socialMaps(body['users'])) SocialProfile.fromJson(row),
    ];
  }

  Future<SocialProfile> profile(String id) async {
    final body = await _call('social/users/${Uri.encodeComponent(id)}');
    final value = body['profile'];
    if (value is! Map<String, dynamic>) {
      throw       MusicSearchException(tr('用户不存在。'));
    }
    return SocialProfile.fromJson(value);
  }

  /// 关注列表一页多少人。
  static const pageSize = 30;

  /// 粉丝（[followers] 为真）或关注的人，从第 [offset] 个开始的一页。
  Future<({List<SocialProfile> users, bool more})> people(String id, {required bool followers, int offset = 0}) async {
    final body = await _call(
      'social/users/${Uri.encodeComponent(id)}/${followers ? 'followers' : 'following'}',
      query: {'offset': '$offset', 'limit': '$pageSize'},
    );
    return (
      users: [for (final row in socialMaps(body['users'])) SocialProfile.fromJson(row)],
      more: body['more'] == true,
    );
  }

  Future<List<SocialPlaylist>> myPlaylists() async {
    final body = await _call('social/playlists/mine');
    return [for (final row in socialMaps(body['playlists'])) SocialPlaylist.fromJson(row)];
  }

  /// 公开本机歌单 [localId]，或者把改动更新上去。
  Future<SocialPlaylist> publishPlaylist(String localId, Map<String, dynamic> playlist) async {
    final body = await _call(
      'social/playlists/mine/${Uri.encodeComponent(localId)}',
      method: 'PUT',
      body: playlist,
    );
    return _playlist(body);
  }

  Future<void> unpublishPlaylist(String localId) async {
    await _call('social/playlists/mine/${Uri.encodeComponent(localId)}', method: 'DELETE');
  }

  Future<SocialPlaylist> playlist(String id) async =>
      _playlist(await _call('social/playlists/${Uri.encodeComponent(id)}', anonymous: true));

  SocialPlaylist _playlist(Map<String, dynamic> body) {
    final value = body['playlist'];
    if (value is! Map<String, dynamic>) throw MusicSearchException(tr('歌单不存在或没有公开'));
    return SocialPlaylist.fromJson(value);
  }

  Future<bool> follow(String id, bool following) async {
    final body = await _call(
      'social/users/${Uri.encodeComponent(id)}/follow',
      method: following ? 'POST' : 'DELETE',
      body: following ? {'following': true} : null,
    );
    return body['following'] == true;
  }

  Future<void> block(String id, bool blocked) async {
    await _call(
      'social/blocks/${Uri.encodeComponent(id)}',
      method: blocked ? 'POST' : 'DELETE',
      body: blocked ? {'blocked': true} : null,
    );
  }

  Future<List<SocialFeedItem>> feed() async {
    final body = await _call('social/feed', query: {'playlists': '1'});
    if (body['items'] is List) {
      return [for (final row in socialMaps(body['items'])) SocialFeedItem.fromJson(row)];
    }
    return [
      for (final row in socialMaps(body['shares'])) SocialFeedItem.ofShare(SocialShare.fromJson(row)),
    ];
  }

  Future<List<SocialListening>> friendsListening() async {
    final body = await _call('social/listening');
    return [for (final row in socialMaps(body['listening'])) SocialListening.fromJson(row)];
  }

  Future<void> reportListening(Map<String, dynamic> song, String platform, Duration position, Duration duration) async {
    await _call(
      'social/listening',
      method: 'PUT',
      body: {
        'song': song,
        'platform': platform,
        'positionMs': position.inMilliseconds,
        'durationMs': duration.inMilliseconds,
      },
    );
  }

  Future<void> stopListening() async {
    await _call('social/listening', method: 'DELETE');
  }

  /// 收藏（[ref] 为空）或评论（[ref] 是本站评论 ID）。
  Future<void> recordActivity(
    String kind,
    Map<String, dynamic> song,
    String platform, {
    String ref = '',
    bool removed = false,
  }) async {
    await _call(
      'social/activities',
      method: 'POST',
      body: {'kind': kind, 'song': song, 'platform': platform, 'ref': ref, 'removed': removed},
    );
  }

  Future<SocialShare> createShare({
    required Map<String, dynamic> song,
    required String platform,
    String message = '',
    ShareOptions options = const ShareOptions(),
    String lyric = '',
    SocialProgress? progress,
  }) async {
    final body = await _call(
      'social/shares',
      method: 'POST',
      body: {
        'song': song,
        'platform': platform,
        'message': message,
        'options': options.toJson(),
        if (options.lyric) 'lyricSnippet': lyric,
        if (options.progress && progress != null)
          'progress': {
            'positionMs': progress.positionMs,
            'durationMs': progress.durationMs,
          },
      },
    );
    final share = body['share'];
    if (share is! Map<String, dynamic>) {
      throw       MusicSearchException(tr('分享创建失败。'));
    }
    return SocialShare.fromJson(share);
  }

  Future<SocialShare> share(String token) async {
    final body = await _call(
      'social/shares/${Uri.encodeComponent(token)}',
      anonymous: true,
    );
    final share = body['share'];
    if (share is! Map<String, dynamic>) {
      throw       MusicSearchException(tr('分享不存在。'));
    }
    return SocialShare.fromJson(share);
  }

  /// [onFrame] 在刚送到一个新头像框时叫一次，服务器只说这一回。
  Future<SocialPreferences> preferences({void Function(String frame)? onFrame}) async {
    final body = await _call('social/preferences');
    final result = _preferences(body);
    final fresh = body['frameNew'] ?? (body['preferences'] as Map)['frameNew'];
    if (fresh is String && fresh.isNotEmpty) onFrame?.call(fresh);
    return result;
  }

  /// 只交改了的那一项，其他设置不会被盖掉。
  Future<SocialPreferences> savePreference(String key, String value) async =>
      _preferences(await _call('social/preferences', method: 'PUT', body: {key: value}));

  SocialPreferences _preferences(Map<String, dynamic> body) {
    final value = body['preferences'];
    if (value is! Map<String, dynamic>) throw const FormatException('preferences');
    return SocialPreferences.fromJson(value);
  }
}
