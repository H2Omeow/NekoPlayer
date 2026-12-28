import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:image/image.dart' as img;
import 'package:nekoplayer_desktop/data/site_client.dart';

import 'social_fakes.dart';

/// 新服务器才有的接口：动态的互动、通知、发现、私信附件、举报。
class FakeCommunity {
  FakeCommunity(this.site) {
    site.answer = answer;
  }
  final FakeSocialSite site;

  /// 给了就由它先回答。
  Map<String, dynamic>? Function(SiteRequest request)? override;

  late final feed = [post('t1', '今天的云很好看'), post('t2', '我写的', owned: true)];
  late final replies = [
    reply('1', '在哪拍的'),
    {
      ...reply('2', '我家楼顶', owned: true),
      'replyTo': {'id': '1', 'user': socialPeer('u2', '阿橘'), 'text': '在哪拍的'},
    },
  ];
  late List<Map<String, dynamic>> notices = [
    notice(9, 'like', about: {'type': 'post', 'text': '今天的云很好看'}, target: 't1'),
    notice(8, 'reply', about: {'type': 'post', 'text': '今天的云很好看'}, target: 't1', text: '在哪拍的'),
    notice(7, 'follow'),
    {...notice(6, 'muted', text: '刷屏'), 'actor': null, 'ref': '0'},
    notice(5, 'party'),
  ];
  int unread = 3;
  int uploads = 0;

  static Map<String, dynamic> picture(String key, {int width = 1200, int height = 800}) => {
    'key': key,
    'url': 'https://player.nekoh2o.top/social/images/$key',
    'width': width,
    'height': height,
  };

  Map<String, dynamic> post(String id, String text, {bool owned = false, int images = 0, int ageMs = 60000}) => {
    'type': 'post',
    'id': id,
    'user': owned ? socialPeer('me', '我') : socialPeer('u1', '小鱼干'),
    'text': text,
    'images': [for (var i = 0; i < images; i++) picture('$id-$i')],
    'song': null,
    'platform': '',
    'audience': 'everyone',
    'createdAt': site.now - ageMs,
    'likes': 2,
    'replies': 2,
    'liked': false,
    'owned': owned,
  };

  Map<String, dynamic> reply(String id, String text, {bool owned = false}) => {
    'id': id,
    'target': 't1',
    'user': owned ? socialPeer('me', '我') : socialPeer('u2', '阿橘'),
    'text': text,
    'replyTo': null,
    'createdAt': site.now - 50000 + int.parse(id),
    'owned': owned,
  };

  Map<String, dynamic> notice(int id, String kind, {Object? about, String target = '', String text = ''}) => {
    'id': id,
    'kind': kind,
    'actor': socialPeer('u1', '小鱼干'),
    'target': target,
    'ref': '',
    'text': text,
    'about': about,
    'createdAt': site.now - 1000,
    'read': false,
  };

  Map<String, dynamic>? answer(SiteRequest request) {
    final custom = override?.call(request);
    if (custom != null) return custom;
    final path = request.uri.path;
    final body = request.body ?? const {};
    if (path == '/social/feed') return {'items': request.uri.queryParameters['before'] == null ? feed : <Object>[]};
    if (path == '/social/unread') return {'unread': 0, 'notices': unread};
    if (path == '/social/notices') return {'notices': notices, 'more': false, 'unread': unread};
    if (path == '/social/notices/read') return {'unread': unread = 0};
    if (path == '/social/images') return {'image': picture('up${++uploads}')};
    if (path == '/social/posts') {
      return {
        'item': {
          ...post('t9', '${body['text']}', owned: true),
          'images': [for (final key in body['images'] as List) picture('$key')],
          'likes': 0,
          'replies': 0,
        },
      };
    }
    if (path.endsWith('/like')) return {'liked': body['liked'], 'likes': body['liked'] == true ? 3 : 2, 'replies': 2};
    if (path.endsWith('/likes')) return {'users': [socialPeer('u3', '小白')]};
    if (path.startsWith('/social/items/') && path.endsWith('/replies')) {
      return request.method == 'POST'
          ? {'reply': reply('30', '${body['text']}', owned: true)}
          : {'replies': replies, 'cursor': 2, 'more': false};
    }
    if (path.startsWith('/social/items/')) {
      return {'item': feed.firstWhere((item) => path.endsWith('${item['id']}'))};
    }
    if (path == '/social/discover') {
      return {
        'songs': [
          for (var i = 0; i < 12; i++)
            {'song': socialSong('$i', '一首名字特别特别长的歌 $i', '歌手'), 'platform': '网易云音乐', 'listeners': 4, 'plays': 9},
        ],
        'playlists': [
          {...site.playlist(), 'likes': 5, 'liked': false, 'replies': 0},
        ],
        'people': [
          {...socialPeer('u7', '小黑'), 'isFollowing': false, 'recent': socialSong('2', '晴天', '周杰伦')},
        ],
      };
    }
    if (path == '/social/messages/playlist') {
      return {
        'message': {
          ...site.message('c1', 51, '[歌单]', owned: true),
          'attachment': {'type': 'playlist', 'caption': '', 'playlist': {...site.playlist(), 'name': body['playlist']['name']}},
        },
      };
    }
    if (path.startsWith('/social/messages/') && path.endsWith('/playlist')) {
      return {'playlist': {...site.playlist(songs: true), 'owned': true}};
    }
    return null;
  }
}

/// 一张能解开的小图。
Uint8List smallPicture({int width = 32, int height = 24}) =>
    img.encodePng(img.fill(img.Image(width: width, height: height), color: img.ColorRgb8(200, 80, 40)));

XFile pictureFile([String name = 'a.png']) => XFile.fromData(smallPicture(), name: name, path: name);
