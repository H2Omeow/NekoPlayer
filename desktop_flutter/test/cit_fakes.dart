import 'package:nekoplayer_desktop/cloud/cit_source.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';

/// 假的服务器：按顺序给准备好的回答，记下收到的请求。
class FakeCit {
  FakeCit([this.replies = const []]);
  List<CitReply> replies;
  final requests = <({String method, String path, String token, Map<String, dynamic>? body})>[];
  int get asked => requests.where((item) => item.method == 'POST').length;
  Object? failure;

  Future<CitReply> send(String method, String path, String token, Map<String, dynamic>? body) async {
    requests.add((method: method, path: path, token: token, body: body));
    if (failure case final failure?) throw failure;
    final index = requests.length - 1;
    return replies[index < replies.length ? index : replies.length - 1];
  }
}

CitReply citState(String access, {int used = 3, int wait = 0}) => (
  status: 200,
  body: {
    'code': 0,
    'data': {
      'access': access,
      'expiresAt': 0,
      'usage': {'used': used, 'limit': 50, 'wait': wait},
    },
  },
);

class CitPageCatalog implements MusicCatalog, CitMusicCatalog {
  @override
  Future<SearchPage> searchCit(MusicProvider provider, String keyword) async => SearchPage(
    songs: [OnlineSong(provider: provider, id: '1', title: keyword, artist: '歌手', via: OnlineSong.cit)],
    hasMore: false,
  );

  @override
  Future<SearchPage> search(MusicProvider provider, String keyword, int page) async =>
      SearchPage(songs: [OnlineSong(provider: provider, id: '1', title: keyword, artist: '歌手')], hasMore: false);
}
