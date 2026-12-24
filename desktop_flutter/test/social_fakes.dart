import 'dart:async';
import 'dart:convert';

import 'package:nekoplayer_desktop/data/account_store.dart';
import 'package:nekoplayer_desktop/data/cloud_library.dart';
import 'package:nekoplayer_desktop/data/site_client.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/playlist_publisher.dart';
import 'package:nekoplayer_desktop/social_controller.dart';

import 'fakes.dart';

class MemorySocialCredentials implements CredentialStorage {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
}

class MemoryPublishedStore implements PublishedStore {
  Map<String, String> value = {};
  @override
  Future<Map<String, String>> load() async => {...value};
  @override
  Future<void> save(Map<String, String> value) async => this.value = {...value};
}

Track socialTrack(String id, String title, String artist) => Track.fromOnline(
  OnlineSong(provider: MusicProvider.netease, id: id, title: title, artist: artist),
);

Map<String, dynamic> socialSong(String id, String title, String artist) =>
    CloudLibrary.encodeSong(socialTrack(id, title, artist));

Map<String, dynamic> socialPeer(String id, String name) => {
  'id': id,
  'username': 'user$id',
  'nickname': name,
  'avatar': '',
};

/// 假的本站社区：动态、正在听、主页、关注、歌单、隐私、私信；记下每个请求。
class FakeSocialSite {
  FakeSocialSite({int? now}) : now = now ?? DateTime.now().millisecondsSinceEpoch;
  final int now;
  final requests = <SiteRequest>[];
  Map<String, dynamic> prefs = {
    'dmPolicy': 'everyone',
    'listening': 'mutual',
    'activity': 'mutual',
    'history': 'mutual',
    'favorites': 'mutual',
    'comments': 'mutual',
    'playlists': 'mutual',
  };
  bool self = false;

  /// 路径以它开头的请求都失败，原因是 [failure]。
  String? failing;
  String failure = '服务器出了点问题';

  /// 给了就由它回答；返回 null 时照常。
  FutureOr<Map<String, dynamic>?> Function(SiteRequest request)? answer;

  final following = <String>{'u1'};
  final followers = <Map<String, dynamic>>[];
  final published = <String, Map<String, dynamic>>{};
  final conversations = <Map<String, dynamic>>[];
  final messages = <String, List<Map<String, dynamic>>>{};

  late final client = SiteClient(transport: handle);

  Iterable<String> get paths => requests.map((request) => request.uri.path);
  Iterable<SiteRequest> sent(String method, String path) =>
      requests.where((request) => request.method == method && request.uri.path == path);

  Map<String, dynamic> get listening => {
    'user': socialPeer('u1', '小鱼干'),
    'song': socialSong('1', '夜曲', '周杰伦'),
    'platform': '网易云音乐',
    'positionMs': 80000,
    'durationMs': 226000,
    'updatedAt': now - 30000,
  };

  Map<String, dynamic> playlist({bool songs = false}) => {
    'id': 'playlist-of-u1-xx',
    'owner': socialPeer('u1', '小鱼干'),
    'name': '夏夜',
    'description': '晚风和蝉鸣',
    'cover': '',
    'count': 2,
    'createdAt': now - 86400000,
    'updatedAt': now - 3600000,
    'owned': false,
    if (songs) 'songs': [socialSong('1', '夜曲', '周杰伦'), socialSong('2', '晴天', '周杰伦')],
  };

  Map<String, dynamic> message(String conversation, int seq, String text, {bool owned = false}) => {
    'id': 'm$seq',
    'conversationId': conversation,
    'seq': seq,
    'senderId': owned ? 'me' : 'u1',
    'sender': owned ? socialPeer('me', '我') : socialPeer('u1', '小鱼干'),
    'kind': 'text',
    'text': text,
    'createdAt': now - 1000 + seq,
    'owned': owned,
  };

  Map<String, dynamic> conversation(String id, String peerId, String name, {int unread = 0}) => {
    'id': id,
    'peerId': peerId,
    'peer': socialPeer(peerId, name),
    'unread': unread,
    'updatedAt': now,
    'createdAt': now,
  };

  Future<Map<String, dynamic>> handle(SiteRequest request) async {
    requests.add(request);
    final path = request.uri.path;
    if (failing != null && path.startsWith(failing!)) throw MusicSearchException(failure);
    final custom = await answer?.call(request);
    if (custom != null) return {'code': 0, ...custom};
    return {'code': 0, ...?_reply(request, path)};
  }

  Map<String, dynamic>? _reply(SiteRequest request, String path) {
    final parts = request.uri.pathSegments;
    if (path == '/social/feed') {
      return {
        'shares': <Object>[],
        'items': [
          {
            'type': 'comment',
            'id': 'a1',
            'user': socialPeer('u2', '阿橘'),
            'song': socialSong('2', '晴天', '周杰伦'),
            'text': '高中每天放学都在听，现在听还是会想起那个夏天',
            'createdAt': now - 20 * 60000,
          },
          {
            'type': 'favorite',
            'id': 'a2',
            'user': socialPeer('u1', '小鱼干'),
            'song': socialSong('4', '稻香', '周杰伦'),
            'createdAt': now - 2 * 3600000,
          },
          if (request.uri.queryParameters['playlists'] == '1')
            {
              'type': 'playlist',
              'id': 'p1',
              'user': socialPeer('u1', '小鱼干'),
              'playlist': playlist(),
              'createdAt': now - 3 * 3600000,
            },
          {
            'type': 'share',
            'id': 'st1',
            'user': socialPeer('u1', '小鱼干'),
            'share': {
              'token': 't1',
              'platform': '网易云音乐',
              'song': socialSong('5', '七里香', '周杰伦'),
              'message': '这首前奏一响就是夏天',
              'sharer': socialPeer('u1', '小鱼干'),
              'createdAt': now - 5 * 3600000,
            },
            'createdAt': now - 5 * 3600000,
          },
        ],
      };
    }
    if (path == '/social/listening') return {'listening': [listening]};
    if (path == '/social/preferences') {
      if (request.method == 'PUT') prefs = {...prefs, ...?request.body};
      return {'preferences': prefs};
    }
    if (path.startsWith('/social/playlists/mine')) {
      if (parts.length == 3) return {'playlists': published.values.toList()};
      if (request.method == 'DELETE') {
        published.remove(parts[3]);
        return {'removed': true};
      }
      final songs = request.body!['songs'] as List;
      final value = published[parts[3]] = {
        'id': 'published-${parts[3]}',
        'localId': parts[3],
        'name': request.body!['name'],
        'description': request.body!['description'],
        'count': songs.length,
        'owned': true,
      };
      return {'playlist': value};
    }
    if (path.startsWith('/social/playlists/')) return {'playlist': playlist(songs: true)};
    if (path.startsWith('/social/users/')) {
      final id = parts[2];
      if (parts.length == 3) return {'profile': _profile(id)};
      switch (parts[3]) {
        case 'followers' || 'following':
          final offset = int.parse(request.uri.queryParameters['offset']!);
          final page = followers.skip(offset).take(30).toList();
          return {'users': page, 'more': offset + page.length < followers.length};
        case 'follow':
          request.method == 'DELETE' ? following.remove(id) : following.add(id);
          return {'following': following.contains(id)};
      }
      return {'blocked': true};
    }
    if (path == '/social/conversations') return {'conversations': conversations};
    if (path.startsWith('/social/conversations/') && parts.last == 'messages') {
      final after = int.parse(request.uri.queryParameters['afterSeq'] ?? '0');
      return {
        'messages': [
          for (final row in messages[parts[2]] ?? const <Map<String, dynamic>>[])
            if ((row['seq'] as int) > after) row,
        ],
      };
    }
    if (parts.last == 'read') return {'unread': 0};
    if (path == '/social/messages' && request.method == 'POST') {
      return {'message': message('c1', 50, '${request.body!['body']}', owned: true)};
    }
    return null;
  }

  Map<String, dynamic> _profile(String id) => {
    ...socialPeer(id, '小鱼干'),
    'bio': '白天上班，晚上听歌',
    'followers': 12,
    'following': 8,
    'isFollowing': !self && following.contains(id),
    'followsYou': !self,
    'isSelf': self,
    'listening': listening,
    'recentSongs': [
      {'song': socialSong('1', '夜曲', '周杰伦'), 'count': 3, 'lastAt': now - 60000},
    ],
    'topSongs': [
      {'song': socialSong('2', '晴天', '周杰伦'), 'count': 27, 'lastAt': now - 86400000},
    ],
    'activities': <Object>[],
    'playlists': [playlist()],
  };
}

/// 社区控制器和它周围的一套假东西：播放器、网站、推送。
class SocialRig {
  SocialRig._(this.site, this.accounts, this.player);
  final FakeSocialSite site;
  final AccountStore accounts;
  final PlayerController player;
  final store = MemoryPublishedStore();
  final snacks = <String>[];
  final notices = <String>[];

  /// 每次连上推送都开一个新的；关掉它就是断线。
  final streams = <StreamController<String>>[];

  late final social = SocialController(
    accounts: accounts,
    client: site.client,
    player: player,
    published: store,
    onSnack: snacks.add,
    onNotify: (title, body, _) => notices.add('$title：$body'),
    events: (_) {
      streams.add(StreamController<String>());
      return streams.last.stream;
    },
  );

  static Future<SocialRig> create() async {
    final accounts = AccountStore(storage: MemorySocialCredentials());
    await accounts.initialize();
    await accounts.update(siteToken: 'site-token-valid-123');
    final player = PlayerController(engine: FakeEngine(), store: MemoryStore());
    await player.initialize();
    player.setFadePlayback(enabled: false);
    return SocialRig._(FakeSocialSite(), accounts, player);
  }

  void push(String event, Map<String, dynamic> data) {
    streams.last
      ..add('event: $event')
      ..add('data: ${jsonEncode(data)}')
      ..add('');
  }

  void dispose() {
    social.dispose();
    player.dispose();
  }
}
