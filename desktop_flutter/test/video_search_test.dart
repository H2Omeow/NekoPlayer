import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/account_store.dart';
import 'package:nekoplayer_desktop/data/native_music_catalog.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/ui/music_videos_page.dart';
import 'package:nekoplayer_desktop/video_search_controller.dart';

MusicVideo video(String id) => MusicVideo(
  provider: MusicProvider.netease,
  id: id,
  title: 'MV $id',
  artist: 'Neko',
);

void main() {
  test(
    'video search drops stale responses and retries a failed page',
    () async {
      final pending = Completer<SearchVideoPage>();
      var failPage = true;
      final pages = <int>[];
      final controller = VideoSearchController((provider, query, page) async {
        pages.add(page);
        if (query == 'old') return pending.future;
        if (page == 2 && failPage) throw const MusicSearchException('暂时失败');
        return SearchVideoPage([
          video('1'),
          if (page == 2) video('2'),
        ], page == 1);
      });
      final old = controller.search('old');
      await controller.search('new');
      pending.complete(SearchVideoPage([video('old')], false));
      await old;
      expect(controller.videos.single.id, '1');
      await controller.loadMore();
      expect(controller.videos, hasLength(1));
      expect(controller.error, '暂时失败');
      failPage = false;
      await controller.loadMore();
      expect(controller.videos.map((video) => video.id), ['1', '2']);
      expect(pages, [1, 1, 2, 2]);
      controller.dispose();
    },
  );

  test('MV search and playback go straight to NetEase and Kugou', () async {
    const hash = 'abcdef0123456789abcdef0123456789';
    final accounts = AccountStore();
    addTearDown(accounts.dispose);
    final requests = <CatalogRequest>[];
    final catalog = NativeMusicCatalog(
      accounts: accounts,
      transport: (request) async {
        requests.add(request);
        return switch (request.uri.path) {
          '/eapi/search/get' => {
            'code': 200,
            'result': {
              'mvCount': 31,
              'mvs': [
                {'id': 5, 'name': '夜晚', 'artistName': 'Neko', 'cover': 'http://p4.music.126.net/a/1.jpg'},
              ],
            },
          },
          '/weapi/song/enhance/play/mv/url' => {
            'code': 200,
            'data': {'url': 'http://vod.example/netease.mp4'},
          },
          '/v1/search/mv' => {
            'status': 1,
            'data': {
              'total': 2,
              'lists': [
                {
                  'MvHash': hash.toUpperCase(),
                  'MvName': '<em>夜晚</em>',
                  'SingerName': 'Neko',
                  'Pic': '20200620174316264397.jpg',
                },
                {'MvName': '没有编号'},
              ],
            },
          },
          '/v2/interface/index' => {
            'status': 1,
            'data': {
              hash: {'downurl': 'http://vod.example/kugou.mp4'},
            },
          },
          _ => throw StateError('${request.uri}'),
        };
      },
    );
    final netease = await catalog.searchVideos(MusicProvider.netease, '夜晚', 1);
    expect(netease.videos.single.artwork, 'https://p4.music.126.net/a/1.jpg');
    expect(netease.hasMore, isTrue);
    expect('${await catalog.videoUrl(netease.videos.single)}', 'http://vod.example/netease.mp4');

    final kugou = await catalog.searchVideos(MusicProvider.kugou, '夜晚', 1);
    final found = kugou.videos.single;
    expect((found.id, found.title, found.artist), (hash, '夜晚', 'Neko'));
    expect(found.artwork, 'https://imge.kugou.com/mvhdpic/480/20200620/20200620174316264397.jpg');
    expect(kugou.hasMore, isFalse);
    expect('${await catalog.videoUrl(found)}', 'http://vod.example/kugou.mp4');
    expect(requests.last.headers['x-router'], 'trackermv.kugou.com');
    expect(requests.last.uri.queryParameters['hash'], hash);
    expect(accounts.siteToken, isEmpty);
  });

  test('invalid video URLs never reach the playback engine', () async {
    for (final url in [
      'file:///etc/passwd',
      'javascript:alert(1)',
      '/music.mp4',
      'https://user:password@video.example/music.mp4',
    ]) {
      var calls = 0;
      final catalog = NativeMusicCatalog(
        transport: (_) async {
          calls++;
          return {
            'code': 200,
            'data': {'url': url},
          };
        },
      );
      await expectLater(
        catalog.videoUrl(video('1')),
        throwsA(isA<MusicSearchException>()),
      );
      expect(calls, 1);
    }
  });

  testWidgets(
    'compact MV search is usable without initializing video playback',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(360, 640));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final accounts = AccountStore();
      addTearDown(accounts.dispose);
      var calls = 0;
      final catalog = NativeMusicCatalog(
        accounts: accounts,
        transport: (request) async {
          calls++;
          return {
            'code': 200,
            'result': {
              'mvCount': 1,
              'mvs': [
                {'id': 5, 'name': 'MV 夜晚', 'artistName': 'Neko'},
              ],
            },
          };
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: MusicVideosPage(catalog: catalog, pauseMusic: () async {}),
        ),
      );
      expect(find.text('音乐 MV'), findsOneWidget);
      expect(
        tester.widgetList<ChoiceChip>(find.byType(ChoiceChip)).map((chip) => (chip.label as Text).data),
        ['网易云', '酷狗', 'B站'],
      );
      await tester.enterText(find.byType(TextField), '夜晚');
      await tester.tap(find.byTooltip('搜索 MV'));
      await tester.pumpAndSettle();
      expect(accounts.siteToken, isEmpty);
      expect(calls, 1);
      expect(find.text('MV 夜晚'), findsOneWidget);
      expect(find.text('Neko'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
