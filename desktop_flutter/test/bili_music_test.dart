import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/builtin_music_plugin.dart';
import 'package:nekoplayer_desktop/data/native_music_catalog.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_episodes.dart';
import 'package:nekoplayer_desktop/video/bili_music.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'video_fakes.dart';

const _parts = [BiliPart(cid: 9, page: 1, title: '序章'), BiliPart(cid: 10, page: 2, title: '晴天')];

BiliDashStream _audio(int id, {List<String> backups = const []}) =>
    BiliDashStream(id: id, url: 'https://cdn.test/$id.m4s', backupUrls: backups, bandwidth: id);

class _MusicClient extends FakeBiliClient {
  _MusicClient(this.streams, {this.dash = true});

  final List<BiliDashStream> streams;
  final bool dash;
  Object? failure;
  final searches = <(String, int)>[];

  @override
  Future<List<BiliVideo>> search(String keyword, {int page = 1, String order = 'totalrank', int duration = 0}) async {
    if (failure != null) throw failure!;
    searches.add((keyword, page));
    return [for (var i = 0; i < (page == 1 ? 20 : 3); i++) sampleVideo];
  }

  @override
  Future<List<String>> hotSearchWords() async => ['热搜一', '热搜二'];

  @override
  Future<BiliDetail> detail(String bvid) async {
    if (failure != null) throw failure!;
    return detailOf(pages: _parts);
  }

  @override
  Future<BiliPlaySource> playUrl(String bvid, int cid, {int qn = 80}) async {
    playCalls.add((bvid: bvid, cid: cid));
    return BiliPlaySource(
      url: 'https://cdn.test/video.mp4',
      quality: 80,
      label: '',
      acceptQuality: const [],
      acceptLabels: const [],
      dash: dash,
      audioStreams: streams,
    );
  }
}

OnlineSong _song([String id = 'BV1sample0001']) =>
    OnlineSong(provider: biliMusicProvider, id: id, hash: id, title: '周杰伦《晴天》官方 MV【4K】', artist: '某 UP 主');

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('编号', () {
    test('第 1P 是 BV 号，第 2P 起带 _p2，来回都认得', () {
      expect(biliMediaId('BV1x', 1), 'BV1x');
      expect(biliMediaId('BV1x', 2), 'BV1x_p2');
      expect(parseBiliMediaId('BV1x'), (bvid: 'BV1x', page: 1));
      expect(parseBiliMediaId('BV1x_p12'), (bvid: 'BV1x', page: 12));
    });

    test('存储标记和以前的「B站」音源一样，重新读出来还是同一首', () {
      final track = biliTrack(sampleVideo, part: _parts[1], multiPart: true);
      final song = track.online!;
      expect(song.provider.sourceId, 'animemusic-bilibili');
      expect(song.provider.label, 'B站');
      expect((song.id, song.hash, song.artist), ('BV1sample0001_p2', 'BV1sample0001_p2', '猫耳机研究所'));
      expect(song.title, startsWith('晴天 - 【4K 修复】'));
      expect(song.album, 'B站视频');
      final again = Track.fromJson(track.toJson());
      expect(again.path, track.path);
      expect(isBiliSong(again.online!), isTrue);
      expect(biliTrack(sampleVideo, part: _parts[0]).title, sampleVideo.title);
    });
  });

  test('搜歌、搜 MV 和热搜选「B站」时直接问 B 站，不碰聚合音源', () async {
    final client = _MusicClient(const []);
    final catalog = NativeMusicCatalog(
      bili: BiliMusicSource(client: client, probe: (_) async => true),
      musicPlugin: BuiltinMusicPlugin(transport: (request) async => fail('不该请求 ${request.uri}')),
    );
    final first = await catalog.search(biliMusicProvider, ' 夜晚 ', 1);
    expect((first.songs.first.id, first.hasMore), ('BV1sample0001', true));
    expect(Track.fromOnline(first.songs.first).path, biliTrack(sampleVideo).path, reason: '和视频页收藏的是同一首');
    expect((await catalog.search(biliMusicProvider, '夜晚', 2)).hasMore, isFalse);
    final videos = await catalog.searchVideos(biliMusicProvider, '夜晚', 1);
    expect((videos.videos.first.id, videos.hasMore), ('BV1sample0001', true));
    expect(client.searches, [('夜晚', 1), ('夜晚', 2), ('夜晚', 1)]);
    expect(await catalog.hotSearches(biliMusicProvider), ['热搜一', '热搜二']);
    expect(() => catalog.videoUrl(videos.videos.first), throwsA(isA<MusicSearchException>()));

    client.failure = const BiliException('搜索被 B 站风控拦截，请稍后重试', -352);
    expect(
      () => catalog.search(biliMusicProvider, '夜晚', 1),
      throwsA(isA<MusicSearchException>().having((e) => e.message, 'message', contains('限制了访问'))),
    );
  });

  group('取流', () {
    test('按分 P 取对应的 cid，带 B 站请求头，播放时不写死 Range', () async {
      final client = _MusicClient([_audio(30216), _audio(30232), _audio(30280)]);
      final source = BiliMusicSource(client: client, probe: (_) async => true);
      final audio = await source.resolve(_song('BV1sample0001_p2'), '320k');
      expect(client.playCalls.single, (bvid: 'BV1sample0001', cid: 10));
      expect((audio.uri.path, audio.quality), ('/30280.m4s', '192k'));
      expect(audio.headers['Referer'], 'https://www.bilibili.com/');
      expect(audio.headers.containsKey('Range'), isFalse);
      final file = await source.resolve(_song('BV1sample0001_p2'), '128k', exact: true);
      expect((file.quality, file.headers['Range']), ('128k', 'bytes=0-'));
      expect(client.playCalls, hasLength(1), reason: '短时间内不重复请求');
    });

    test('主地址不通时换备用地址，再不行换低一档', () async {
      final client = _MusicClient([
        _audio(30232),
        _audio(30280, backups: ['https://backup.test/30280.m4s']),
      ]);
      final probed = <String>[];
      Future<String> resolve(Set<String> dead) async {
        probed.clear();
        final source = BiliMusicSource(
          client: client,
          probe: (url) async {
            probed.add(url);
            return !dead.contains(Uri.parse(url).host + Uri.parse(url).path);
          },
        );
        return (await source.resolve(_song(), 'lossless')).uri.toString();
      }

      expect(await resolve({'cdn.test/30280.m4s'}), 'https://backup.test/30280.m4s');
      expect(await resolve({'cdn.test/30280.m4s', 'backup.test/30280.m4s'}), 'https://cdn.test/30232.m4s');
      expect(
        () => resolve({'cdn.test/30280.m4s', 'backup.test/30280.m4s', 'cdn.test/30232.m4s'}),
        throwsA(isA<AudioUnavailableException>()),
      );
    });

    test('没有 DASH 用 mp4 的声音；DASH 里没有音频说明视频没有声音', () async {
      final mp4 = await BiliMusicSource(
        client: _MusicClient(const [], dash: false),
        probe: (_) async => true,
      ).resolve(_song(), '128k');
      expect(mp4.uri.path, '/video.mp4');
      expect(
        () => BiliMusicSource(client: _MusicClient(const []), probe: (_) async => true).resolve(_song(), '128k'),
        throwsA(isA<AudioUnavailableException>().having((e) => '$e', 'message', contains('没有声音'))),
      );
    });

    test('失败时说清原因', () async {
      Future<String> reason(Object failure, [String id = 'BV1sample0001']) async {
        final client = _MusicClient([_audio(30232)])..failure = failure;
        try {
          await BiliMusicSource(client: client, probe: (_) async => true).resolve(_song(id), '128k');
        } on MusicSearchException catch (error) {
          return error.message;
        }
        return '';
      }

      expect(await reason(const BiliException('啥都木有', -404)), contains('失效或被删除'));
      expect(await reason(const BiliException('', -352)), contains('限制了访问'));
      expect(await reason(const BiliException('', -101)), contains('需要登录'));
      expect(await reason(StateError('断网')), contains('网络'));
      final source = BiliMusicSource(client: _MusicClient([_audio(30232)]), probe: (_) async => true);
      expect(
        () => source.resolve(_song('BV1sample0001_p9'), '128k'),
        throwsA(isA<MusicSearchException>().having((e) => e.message, 'message', contains('第 9 P'))),
      );
    });
  });

  group('歌词匹配', () {
    test('从视频标题猜歌名', () {
      expect(biliSongTitles('周杰伦《晴天》官方 MV【4K】').first, '晴天');
      expect(biliSongTitles('【无损音质】夜に駆ける'), contains('夜に駆ける'));
      expect(biliSongTitles('02. 稻香 - 周杰伦歌曲合集'), contains('稻香'));
      expect(biliSongTitles('【起风了】'), isNotEmpty);
    });

    test('像不像', () {
      final titles = biliSongTitles('周杰伦《晴天》官方 MV【4K】');
      expect(biliTitleScore(titles, song: '晴天', artist: '周杰伦'), 1);
      expect(biliTitleScore(titles, song: '稻香', artist: '周杰伦'), lessThan(.5));
      expect(biliTitleScore(biliSongTitles('十分钟学会给播放器写插件'), song: '学会', artist: '某人'), lessThan(.5 + .1));
    });

    test('听歌、下载、找歌词都不请求聚合音源', () async {
      final hosts = <String>{};
      final catalog = NativeMusicCatalog(
        initializeSessions: false,
        bili: BiliMusicSource(client: _MusicClient([_audio(30232)]), probe: (_) async => true),
        transport: (request) async {
          hosts.add(request.uri.host);
          if (request.uri.path.contains('lyric')) {
            return {
              'code': 200,
              'lrc': {'lyric': '[00:01.00]故事的小黄花'},
            };
          }
          return {
            'code': 200,
            'result': {
              'songCount': 1,
              'songs': [
                {
                  'id': 1,
                  'name': '晴天',
                  'ar': [
                    {'name': '周杰伦'},
                  ],
                  'al': {'name': '叶惠美'},
                  'dt': 269000,
                },
              ],
            },
          };
        },
      );
      expect((await catalog.resolve(_song())).uri.host, 'cdn.test');
      expect(hosts, isEmpty, reason: '音频只走 B 站客户端');
      final lyrics = await catalog.lyrics(_song());
      expect(hosts, isNotEmpty);
      expect(hosts.every((host) => host.endsWith('163.com')), isTrue, reason: '$hosts');
      expect(lyrics, contains('故事的小黄花'));
    });
  });
}
