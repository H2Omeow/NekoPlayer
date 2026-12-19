import 'package:nekoplayer_desktop/data/account_store.dart';
import 'package:nekoplayer_desktop/data/cloud_library.dart';
import 'package:nekoplayer_desktop/data/site_client.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';

class MemorySocialCredentials implements CredentialStorage {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String value) async => this.value = value;
}

Map<String, dynamic> socialSong(String id, String title, String artist) =>
    CloudLibrary.encodeSong(
      Track.fromOnline(
        OnlineSong(
          provider: MusicProvider.netease,
          id: id,
          title: title,
          artist: artist,
        ),
      ),
    );

Map<String, dynamic> socialPeer(String id, String name) => {
  'id': id,
  'username': 'user$id',
  'nickname': name,
  'avatar': '',
};

/// 假的本站社区接口：动态、正在听、主页、隐私设置；记下每个请求。
class FakeSocialSite {
  FakeSocialSite({int? now}) : now = now ?? DateTime.now().millisecondsSinceEpoch;
  final int now;
  final requests = <SiteRequest>[];
  Map<String, dynamic> prefs = {
    'dmPolicy': 'everyone',
    'listening': 'mutual',
    'activity': 'mutual',
  };
  bool self = false;

  late final client = SiteClient(transport: handle);

  Map<String, dynamic> get listening => {
    'user': socialPeer('u1', '小鱼干'),
    'song': socialSong('1', '夜曲', '周杰伦'),
    'platform': '网易云音乐',
    'positionMs': 80000,
    'durationMs': 226000,
    'updatedAt': now - 30000,
  };

  Future<Map<String, dynamic>> handle(SiteRequest request) async {
    requests.add(request);
    final path = request.uri.path;
    if (path == '/social/feed') {
      return {
        'code': 0,
        'shares': [],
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
    if (path == '/social/listening') {
      return {
        'code': 0,
        'listening': [listening],
      };
    }
    if (path.startsWith('/social/users/')) {
      return {
        'code': 0,
        'profile': {
          ...socialPeer('u1', '小鱼干'),
          'bio': '白天上班，晚上听歌',
          'followers': 12,
          'following': 8,
          'isFollowing': !self,
          'followsYou': !self,
          'isSelf': self,
          'listening': listening,
          'recentSongs': [
            {'song': socialSong('1', '夜曲', '周杰伦'), 'count': 3, 'lastAt': now - 60000},
          ],
          'topSongs': [
            {'song': socialSong('2', '晴天', '周杰伦'), 'count': 27, 'lastAt': now - 86400000},
          ],
          'activities': [],
        },
      };
    }
    if (path == '/social/preferences') {
      if (request.method == 'PUT') prefs = {...prefs, ...?request.body};
      return {'code': 0, 'preferences': prefs};
    }
    return {'code': 0};
  }
}
