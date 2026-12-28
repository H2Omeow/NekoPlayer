import 'dart:typed_data';

import '../domain/online_music.dart';
import '../domain/social.dart';
import '../domain/social_community.dart';
import '../i18n/tr.dart';
import 'social_repository.dart';

typedef ItemMarks = ({int likes, int replies, bool liked});

/// 动态互动、通知、发现、举报的接口。
extension SocialCommunityCalls on SocialRepository {
  static String _path(String prefix, String id, [String suffix = '']) => '$prefix/${Uri.encodeComponent(id)}$suffix';

  static T _parse<T>(Object? value, T Function(Map<String, dynamic> json) build) => value is Map<String, dynamic>
      ? build(value)
      : throw MusicSearchException(tr('本站响应格式异常，未修改本地数据。'));

  static ItemMarks _marks(Map<String, dynamic> body) => (
    likes: (body['likes'] as num?)?.toInt() ?? 0,
    replies: (body['replies'] as num?)?.toInt() ?? 0,
    liked: body['liked'] == true,
  );

  Future<SocialFeedItem> item(String id) async =>
      _parse((await call(_path('social/items', id)))['item'], SocialFeedItem.fromJson);

  Future<SocialFeedItem> createPost(Map<String, dynamic> post) async =>
      _parse((await call('social/posts', method: 'POST', body: post))['item'], SocialFeedItem.fromJson);

  Future<void> deletePost(String id) async => await call(_path('social/posts', id), method: 'DELETE');

  /// [jpeg] 要先用 `preparePicture` 处理过。
  Future<SocialImage> uploadImage(Uint8List jpeg) async =>
      _parse((await call('social/images', method: 'POST', picture: jpeg))['image'], SocialImage.fromJson);

  Future<ItemMarks> like(String id, bool liked) async =>
      _marks(await call(_path('social/items', id, '/like'), method: 'POST', body: {'liked': liked}));

  Future<List<SocialProfile>> likers(String id) async => [
    for (final row in socialMaps((await call(_path('social/items', id, '/likes')))['users'])) SocialProfile.fromJson(row),
  ];

  /// 从早到晚。[after] 是上一页给的 cursor。
  Future<({List<SocialReply> replies, int cursor, bool more})> replies(String id, {int after = 0}) async {
    final body = await call(_path('social/items', id, '/replies'), query: {'limit': '30', if (after > 0) 'after': '$after'});
    return (
      replies: [for (final row in socialMaps(body['replies'])) SocialReply.fromJson(row)],
      cursor: (body['cursor'] as num?)?.toInt() ?? 0,
      more: body['more'] == true,
    );
  }

  Future<SocialReply> reply(String id, String text, {String replyTo = '', required String clientId}) async {
    final body = await call(
      _path('social/items', id, '/replies'),
      method: 'POST',
      body: {'text': text, if (replyTo.isNotEmpty) 'replyTo': replyTo, 'clientId': clientId},
    );
    return _parse(body['reply'], SocialReply.fromJson);
  }

  Future<void> deleteReply(String id) async => await call(_path('social/replies', id), method: 'DELETE');

  /// [last] 是这一页最小的编号，接着往前读用；不认识的通知不在 [notices] 里，但也算进 [last]。
  Future<({List<CommunityNotice> notices, int last, bool more, int unread})> notices({int before = 0}) async {
    final body = await call('social/notices', query: {'limit': '30', if (before > 0) 'before': '$before'});
    final rows = socialMaps(body['notices']);
    return (
      notices: rows.map(CommunityNotice.parse).nonNulls.toList(),
      last: rows.fold(before, (last, row) {
        final id = (row['id'] as num?)?.toInt() ?? 0;
        return last == 0 || id < last ? id : last;
      }),
      more: body['more'] == true,
      unread: (body['unread'] as num?)?.toInt() ?? 0,
    );
  }

  Future<int> readNotices(int upTo) async =>
      ((await call('social/notices/read', method: 'POST', body: {'upTo': upTo}))['unread'] as num?)?.toInt() ?? 0;

  /// 有几条通知没看；旧服务器没有通知，是 null。
  Future<int?> unreadNotices() async => ((await call('social/unread'))['notices'] as num?)?.toInt();

  Future<SocialDiscovery> discover() async => SocialDiscovery.fromJson(await call('social/discover'));

  Future<void> report(String target, String reason, String note) async => await call(
    'social/reports',
    method: 'POST',
    body: {'target': target, 'reason': reason, if (note.isNotEmpty) 'note': note},
  );
}
