import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/generated_lyrics.dart';
import 'package:nekoplayer_desktop/data/lyric_fix_store.dart';
import 'package:nekoplayer_desktop/data/native_music_catalog.dart';
import 'package:nekoplayer_desktop/data/shared_lyrics.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/lyric_source.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_lyrics.dart';
import 'package:nekoplayer_desktop/video/bili_music.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'video_fakes.dart';

String _text(int index) {
  final random = Random(index);
  return String.fromCharCodes([for (var i = 0; i < 7; i++) 0x4e00 + random.nextInt(3000)]);
}

final _original = [
  for (var i = 0; i < 12; i++) LyricLine(Duration(seconds: 10 + i * 5), _text(i)),
];

class _Shared extends SharedLyrics {
  _Shared() : super(token: () => 'token');
  SongLyric? stored;
  Object? failure;

  SongLyric? _answer() => failure == null ? mine ?? stored : throw failure!;

  @override
  Future<SongLyric?> get(String video) async => _answer();
  @override
  Future<SongLyric?> save(String video, SongLyric lyric) async {
    if (failure != null) throw failure!;
    return stored = SongLyric(lyric: lyric.lyric, origin: LyricOrigin.shared, author: '我', owned: true);
  }

  SongLyric? mine;

  @override
  Future<SongLyric?> saveMine(String video, SongLyric lyric) async {
    if (failure != null) throw failure!;
    return mine = SongLyric(lyric: lyric.lyric, origin: LyricOrigin.synced, owned: true);
  }

  @override
  Future<void> removeMine(String video) async => mine = null;

  @override
  Future<SongLyric?> withdraw(String video) async => stored = null;
}

void main() {
  const song = OnlineSong(provider: biliMusicProvider, id: 'BV1sample0001', hash: 'BV1sample0001', title: '【4K】随便起的标题', artist: 'UP');
  late FakeBiliClient client;
  late _Shared shared;
  late LyricFixStore fixes;
  late NativeMusicCatalog catalog;
  late GeneratedLyrics generated;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    client = FakeBiliClient();
    client.routes.addAll({
      '/x/player/wbi/v2': (_) => {
        'data': {
          'bgm_info': {'music_id': 'MA400'},
        },
      },
      '/x/copyright-music-publicity/bgm/detail': (_) => {
        'data': {'music_title': '晴天', 'origin_artist': '周杰伦'},
      },
      '/x/v2/dm/view': (_) => {
        'data': {
          'subtitle': {
            'subtitles': [
              {'subtitle_url': '//aisubtitle.hdslb.com/bfs/x?auth_key=1'},
            ],
          },
        },
      },
      '/bfs/x': (_) => {
        'body': [
          for (final line in _original)
            {'from': line.time.inSeconds + 14, 'to': line.time.inSeconds + 17, 'content': '♪ ${line.text} ♪'},
        ],
      },
    });
    shared = _Shared();
    fixes = LyricFixStore();
    final folder = Directory.systemTemp.createTempSync('neko-lyrics');
    addTearDown(() => folder.deleteSync(recursive: true));
    generated = GeneratedLyrics(() async => folder);
    catalog = NativeMusicCatalog(
      initializeSessions: false,
      bili: BiliMusicSource(client: client),
      lyricFixes: fixes,
      sharedLyrics: shared,
      generated: generated,
      transport: (request) async => request.uri.path.contains('search')
          ? {
              'code': 200,
              'result': {
                'songCount': 1,
                'songs': [
                  {
                    'id': 8,
                    'name': '晴天',
                    'ar': [
                      {'name': '周杰伦'},
                    ],
                    'al': {'name': '叶惠美'},
                    'dt': 60000,
                  },
                ],
              },
            }
          : {
              'code': 200,
              'lrc': {'lyric': renderTimedLyrics(_original).lyric},
            },
    );
  });

  Future<SongLyric> load() async => SongLyric.decode(await catalog.lyrics(song));

  test('默认直接用视频字幕，音符记号去掉', () async {
    final found = await load();
    expect(found.origin, LyricOrigin.subtitle);
    expect((found.lines.first.time, found.lines.first.text), (const Duration(seconds: 24), _text(0)));
  });

  test('人工字幕优先，双语拆成原文和翻译', () async {
    client.routes['/x/v2/dm/view'] = (_) => {
      'data': {
        'subtitle': {
          'subtitles': [
            {'lan': 'ai-zh', 'ai_type': 1, 'subtitle_url': '//aisubtitle.hdslb.com/bfs/x'},
            {'lan': 'ai-ja', 'ai_type': 0, 'subtitle_url': '//aisubtitle.hdslb.com/bfs/x'},
            {'lan': 'zh-CN', 'ai_type': 0, 'subtitle_url': '//i0.hdslb.com/bfs/human'},
          ],
        },
      },
    };
    client.routes['/bfs/human'] = (_) => {
      'body': [
        {'from': 1, 'to': 2, 'content': '[音乐]'},
        {'from': 3, 'to': 5, 'content': '花の匂い\n花的香气'},
        {'from': 6, 'to': 8, 'content': '一句话\n换了行'},
      ],
    };
    final lines = (await load()).lines;
    expect([for (final line in lines) (line.time.inSeconds, line.text, line.translation)], [
      (3, '花の匂い', '花的香气'),
      (6, '一句话 换了行', ''),
    ]);
  });

  test('选了来源就记住；那边没有歌词时选择不变', () async {
    expect((await catalog.chooseLyrics(song, LyricChoice.matched))!.origin, LyricOrigin.aligned);
    expect((await load()).origin, LyricOrigin.aligned);
    expect(await catalog.chooseLyrics(song, LyricChoice.corrected), isNull);
    expect(fixes.choice(song.key), LyricChoice.matched);
  });

  test('更好的那份字幕取不到时先用别的，下次再试；都取不到不当成没有字幕', () async {
    Map<String, String> track(String language) => {'lan': language, 'subtitle_url': '//aisubtitle.hdslb.com/bfs/$language'};
    Map<String, Object> file(String text) => {
      'body': [
        {'from': 1.0, 'to': 2.0, 'content': text},
      ],
    };
    client.routes['/x/v2/dm/view'] = (_) => {
      'data': {
        'subtitle': {
          'subtitles': [track('ai-zh'), track('zh-Hans')],
        },
      },
    };
    client.routes['/bfs/zh-Hans'] = (_) => throw const BiliException('网络不好');
    client.routes['/bfs/ai-zh'] = (_) => file('听写的');
    expect((await catalog.chooseLyrics(song, LyricChoice.subtitle))?.lines.single.text, '听写的');
    client.routes['/bfs/zh-Hans'] = (_) => file('人工的');
    expect((await catalog.chooseLyrics(song, LyricChoice.subtitle))?.lines.single.text, '人工的');

    client.routes['/bfs/zh-Hans'] = client.routes['/bfs/ai-zh'] = (_) => throw const BiliException('网络不好');
    await expectLater(biliSubtitleLyrics(client, song.id), throwsA(isA<BiliException>()));
  });

  test('歌名用 B 站认出来的，时间按字幕对到视频上', () async {
    final found = (await catalog.chooseLyrics(song, LyricChoice.matched))!;
    expect(found.origin, LyricOrigin.aligned);
    expect(found.lines.first.time.inMilliseconds, closeTo(24000, 100));
    expect(found.lines.first.text, _text(0));
  });

  test('没有字幕时保留原来的时间，并且说明没对上', () async {
    client.routes['/x/v2/dm/view'] = (_) => const {};
    final found = await load();
    expect(found.origin, LyricOrigin.unaligned);
    expect(found.lines.first.time, const Duration(seconds: 10));
  });

  test('没有字幕时本站有人修正过就用修正的；本站连不上照样自动找', () async {
    client.routes['/x/v2/dm/view'] = (_) => const {};
    shared.stored = const SongLyric(lyric: '[00:03.00]修正过', origin: LyricOrigin.shared, author: '小明');
    final fixed = await load();
    expect((fixed.lines.single.text, fixed.author, fixed.owned), ('修正过', '小明', false));
    shared.failure = const MusicSearchException('连不上');
    expect((await load()).origin, LyricOrigin.unaligned);
  });

  test('先后：自己改的 → 字幕 → 别人共享的 → 生成的 → 按歌名找的', () async {
    await generated.write(song.key, '[00:02.000]生成的\n[00:04.000]');
    expect((await load()).origin, LyricOrigin.subtitle);
    client.routes['/x/v2/dm/view'] = (_) => const {};
    expect((await load()).origin, LyricOrigin.generated);
    shared.stored = const SongLyric(lyric: '[00:03.00]修正过', origin: LyricOrigin.shared, author: '小明');
    expect((await load()).origin, LyricOrigin.shared);
    expect([for (final lyric in await catalog.savedLyrics(song, online: true)) lyric.origin], [LyricOrigin.shared, LyricOrigin.generated]);
    expect([for (final lyric in await catalog.savedLyrics(song, online: false)) lyric.origin], [LyricOrigin.generated]);
    // 点名要生成的就用它；不要了又按默认的来
    expect((await catalog.chooseLyrics(song, LyricChoice.generated))!.origin, LyricOrigin.generated);
    expect((await load()).origin, LyricOrigin.generated);
    fixes.clearChoice(song.key);
    expect((await load()).origin, LyricOrigin.shared);
    // 改过以后共享走原来的流程
    final mine = [const LyricLine(Duration(seconds: 2), '校正过的')];
    expect((await catalog.saveLyrics(song, mine, LyricSaveTo.device)).origin, LyricOrigin.mine);
    expect((await load()).lines.single.text, '校正过的');
  });

  test('选了只存本机就不会传出去', () async {
    final mine = [const LyricLine(Duration(seconds: 5), '我改的')];
    expect((await catalog.saveLyrics(song, mine, LyricSaveTo.device)).origin, LyricOrigin.mine);
    expect(shared.stored, isNull);
    expect((await load()).lines.single.text, '我改的');
  });

  test('同步到账号：不共享，撤回时只删账号里的', () async {
    final mine = [const LyricLine(Duration(seconds: 5), '我改的')];
    expect((await catalog.saveLyrics(song, mine, LyricSaveTo.account)).origin, LyricOrigin.synced);
    expect((shared.stored, fixes.correction(song.key)), (null, null));
    expect((await load()).origin, LyricOrigin.synced);
    await catalog.withdrawLyrics(song, LyricOrigin.synced);
    expect(shared.mine, isNull);
  });

  test('传不上去就先留在本机，传上去后以本站为准，撤回后回到自动对齐', () async {
    final mine = [const LyricLine(Duration(seconds: 5), '我改的')];
    shared.failure = const MusicSearchException('请先登录本站账号');
    await expectLater(catalog.saveLyrics(song, mine, LyricSaveTo.everyone), throwsA(isA<MusicSearchException>()));
    final local = await load();
    expect((local.origin, local.lines.single.text), (LyricOrigin.mine, '我改的'));

    shared.failure = null;
    expect((await catalog.saveLyrics(song, mine, LyricSaveTo.everyone)).origin, LyricOrigin.shared);
    expect(fixes.correction(song.key), isNull);
    expect((await load()).lines.single.text, '我改的');
    expect((await catalog.withdrawLyrics(song, LyricOrigin.shared)).origin, LyricOrigin.subtitle);
  });
}
