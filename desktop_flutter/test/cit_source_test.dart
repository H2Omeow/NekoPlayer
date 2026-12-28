import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/cloud/cit_source.dart';
import 'package:nekoplayer_desktop/data/account_store.dart';
import 'package:nekoplayer_desktop/data/cloud_library.dart';
import 'package:nekoplayer_desktop/data/native_music_catalog.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/domain/same_song.dart';
import 'package:nekoplayer_desktop/search_controller.dart' as online;
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/online_search_page.dart';

import 'cit_fakes.dart';

const song = OnlineSong(provider: MusicProvider.netease, id: '123', title: '夜曲', artist: '歌手', via: OnlineSong.cit);

CitReply refused(int status, String reason, String message) =>
    (status: status, body: {'code': status, 'msg': message, 'reason': reason});
const found = (
  status: 200,
  body: <String, dynamic>{
    'code': 0,
    'data': {
      'url': 'https://audio.test/a.flac',
      'quality': 'flac',
      'size': 9,
      'usage': {'used': 4, 'limit': 50, 'wait': 0},
    },
  },
);
const full = (
  status: 429,
  body: <String, dynamic>{
    'code': 429,
    'msg': '现在用 Cit 的人太多，请 20 秒后再试',
    'reason': 'cit',
    'retryAfter': 20,
    'usage': {'used': 50, 'limit': 50, 'wait': 20000},
  },
);

/// 官方接口：[works] 时给得出地址。
NativeMusicCatalog catalogWith(CitSource cit, {bool works = true, List<Uri>? asked}) => NativeMusicCatalog(
  initializeSessions: false,
  accounts: AccountStore(),
  cit: cit,
  transport: (request) async {
    asked?.add(request.uri);
    if (request.uri.path.contains('detail')) {
      return {
        'code': 200,
        'data': {
          'sq': {'size': works ? 3 : 0},
        },
      };
    }
    return {
      'code': 200,
      'data': [
        {'code': 200, 'url': 'https://official.test/a.flac', 'level': 'lossless', 'size': 3, 'type': 'flac'},
      ],
    };
  },
);

void main() {
  group('取地址', () {
    test('只问一次想要的音质，带着登录身份，不碰官方', () async {
      final server = FakeCit([found]);
      final cit = CitSource(token: () => 'my-token', send: server.send);
      final official = <Uri>[];
      final audio = await catalogWith(cit, asked: official).resolve(song, preferred: 'lossless');
      expect(audio.uri.host, 'audio.test');
      expect(audio.quality, 'flac');
      expect(server.requests.single.token, 'my-token');
      expect(server.requests.single.body, {'plat': 'wy', 'id': '123', 'quality': 'flac'});
      expect(official, isEmpty);
      expect(cit.usage, (used: 4, limit: 50));
    });

    test('酷狗用 hash，各种音质都换成服务器认的叫法', () async {
      final server = FakeCit([found]);
      final cit = CitSource(token: () => 't', send: server.send);
      final hash = 'ab' * 16;
      await cit.resolve(
        OnlineSong(provider: MusicProvider.kugou, id: '9', hash: hash, title: '', artist: '', via: OnlineSong.cit),
        'exhigh',
      );
      expect(server.requests.single.body, {'plat': 'kg', 'id': hash, 'quality': '320k'});
      expect(
        ['standard', 'higher', '320', 'flac', 'jymaster', 'super'].map(CitSource.qualityOf),
        ['128k', '192k', '320k', 'flac', 'hires', 'hires'],
      );
    });

    for (final (name, reply, access) in [
      ('赞赏过期', refused(403, 'cit_sponsor', 'Cit 音源需要赞赏后使用'), CitAccess.sponsor),
      ('登录失效', refused(401, 'cit_login', '登录已失效，请重新登录'), CitAccess.login),
      ('没配置密钥', refused(503, 'cit_closed', 'Cit 音源暂未开放'), CitAccess.closed),
      ('账户中心断了', refused(503, 'cit_down', '账户中心暂时连不上，请稍后再试'), CitAccess.down),
      ('旧服务器回的是网页', (status: 200, body: null), CitAccess.closed),
    ]) {
      test('$name时改走官方', () async {
        final cit = CitSource(token: () => 't', send: FakeCit([reply]).send);
        final audio = await catalogWith(cit).resolve(song, preferred: 'lossless');
        expect(audio.uri.host, 'official.test');
        expect(cit.access, access);
        expect(cit.note, isNotEmpty);
      });
    }

    test('没登录时不发请求，直接改走官方', () async {
      final server = FakeCit([found]);
      final cit = CitSource(token: () => '', send: server.send);
      expect((await catalogWith(cit).resolve(song)).uri.host, 'official.test');
      expect(server.requests, isEmpty);
      expect(cit.access, CitAccess.login);
    });

    test('断网也改走官方；官方也没有时说 Cit 的原因', () async {
      final cit = CitSource(token: () => 't', send: (FakeCit()..failure = TimeoutException('x')).send);
      expect((await catalogWith(cit).resolve(song)).uri.host, 'official.test');
      final gone = CitSource(token: () => 't', send: FakeCit([refused(404, 'cit_none', 'Cit 没有找到这首歌，换个来源试试')]).send);
      await expectLater(
        catalogWith(gone, works: false).resolve(song),
        throwsA(isA<AudioUnavailableException>().having((error) => error.message, 'message', 'Cit 没有找到这首歌，换个来源试试')),
      );
    });

    test('超过次数：不走官方，到点之前不再发请求', () async {
      var now = DateTime(2027);
      final server = FakeCit([full, found]);
      final cit = CitSource(token: () => 't', send: server.send, clock: () => now);
      final official = <Uri>[];
      final catalog = catalogWith(cit, asked: official);
      final busy = throwsA(
        isA<CitBusyException>().having((error) => error.message, 'message', '现在用 Cit 的人太多，请 20 秒后再试'),
      );
      await expectLater(catalog.resolve(song), busy);
      await expectLater(catalog.resolve(song), busy);
      expect(server.asked, 1);
      expect(official, isEmpty);
      now = now.add(const Duration(seconds: 12));
      expect(cit.waitSeconds, 8);
      now = now.add(const Duration(seconds: 9));
      expect((await catalog.resolve(song)).uri.host, 'audio.test');
      expect(server.asked, 2);
    });

    test('下载：列音质不算次数，真下载才取一次；给的不是想要的音质就不要', () async {
      final server = FakeCit([found]);
      final cit = CitSource(token: () => 't', send: server.send);
      final catalog = catalogWith(cit, works: false);
      expect((await catalog.downloadable(song)).map((quality) => quality.id), ['hires', 'flac', '320k', '192k', '128k']);
      expect(server.requests, isEmpty);
      expect((await catalog.resolveDownload(song, 'flac')).uri.host, 'audio.test');
      await expectLater(catalog.resolveDownload(song, 'hires'), throwsA(isA<MusicSearchException>()));
      expect(server.asked, 2);
    });
  });

  group('歌的标记', () {
    test('本地和云端都记得，歌还是同一首', () {
      expect(song.key, song.withVia('').key);
      expect(OnlineSong.fromJson(song.toJson()).via, 'cit');
      expect(song.withVia('').toJson().containsKey('via'), isFalse);
      final encoded = CloudLibrary.encodeSong(Track.fromOnline(song));
      expect(encoded['source'], 'netease');
      expect(CloudLibrary.decodeSong(encoded)!.online!.via, 'cit');
      expect(CloudLibrary.decodeSong({...encoded, 'via': 'other'})!.online!.via, '');
    });

    test('改回官方来源后，不会从云端捡回标记', () {
      final cloud = {...CloudLibrary.encodeSong(Track.fromOnline(song)), 'extra': 1};
      final local = CloudLibrary.encodeSong(Track.fromOnline(song.withVia('')));
      final merged = CloudLibrary.overwriteSongs([local], [cloud]).single;
      expect(merged.containsKey('via'), isFalse);
      expect(merged['extra'], 1);
    });
  });

  group('汽水和咪咕', () {
    const rows = (
      status: 200,
      body: <String, dynamic>{
        'code': 0,
        'data': {
          'songs': [
            {'id': '6817324313184569345', 'title': '起风了', 'artist': '买辣椒也用券', 'album': '', 'artwork': 'https://img.test/a'},
            {'id': '', 'title': '没有编号'},
          ],
          'usage': {'used': 7, 'limit': 50, 'wait': 0},
        },
      },
    );

    test('经服务器搜，再经服务器取地址', () async {
      final server = FakeCit([rows, found]);
      final cit = CitSource(token: () => 't', send: server.send);
      final page = await catalogWith(cit).searchCit(MusicProvider.pluginQishui, ' 起风了 ');
      expect(server.requests.single.path, '/cloud/cit/search');
      expect(server.requests.single.body, {'plat': 'qs', 'keyword': '起风了'});
      final first = page.songs.single;
      expect((first.key, first.via, page.hasMore), ('animemusic-qishui:6817324313184569345', 'cit', false));
      expect(cit.usage, (used: 7, limit: 50));
      await cit.resolve(first, 'lossless');
      expect(server.requests.last.body, {'plat': 'qs', 'id': '6817324313184569345', 'quality': 'flac'});
      expect(cit.isOwn(first), isTrue);
      expect(cit.isOwn(song), isFalse);
    });

    test('没搜成时说原因', () async {
      Future<String> why(CitReply reply) async {
        final cit = CitSource(token: () => 't', send: FakeCit([reply]).send);
        try {
          await cit.search(MusicProvider.gatewayMigu, 'x');
          return '';
        } on MusicSearchException catch (failure) {
          return failure.message;
        }
      }

      expect(await why(refused(503, 'cit_day', '今天的 Cit 次数用完了，明天再来')), '今天的 Cit 次数用完了，明天再来');
      expect(await why(full), contains('20 秒后再试'));
    });

    test('当天的次数用完时，网易的歌改走官方', () async {
      final cit = CitSource(token: () => 't', send: FakeCit([refused(503, 'cit_day', '今天的 Cit 次数用完了，明天再来')]).send);
      final asked = <Uri>[];
      try {
        await catalogWith(cit, asked: asked).resolve(song);
      } on MusicSearchException catch (_) {}
      expect(asked, isNotEmpty);
    });

    test('歌词只借同一个版本的', () {
      expect(sameSong('孤勇者(《英雄联盟：双城之战》动画剧集中文主题曲)', '陈奕迅', '孤勇者', '陈奕迅'), isTrue);
      expect(sameSong('Shape of You', 'Ed Sheeran', 'shape of you', 'Ed Sheeran / x'), isTrue);
      expect(sameSong('起风了 (旧版)', '买辣椒也用券', '起风了', '买辣椒也用券'), isFalse);
      expect(sameSong('起风了（Live）', '买辣椒也用券', '起风了', '买辣椒也用券'), isFalse);
      expect(sameSong('起风了', '暖心姐', '起风了', '买辣椒也用券'), isFalse);
      expect(sameSong('晴天', '周杰伦', '晴天娃娃', '周杰伦'), isFalse);
      expect(sameSong('晴天', '', '晴天', '周杰伦'), isFalse);
    });
  });

  test('状态：各种回答都认得，换了账号后旧回答不算', () async {
    for (final (reply, access) in [
      (citState('ok'), CitAccess.ok),
      (citState('closed'), CitAccess.closed),
      (citState('sponsor'), CitAccess.sponsor),
      ((status: 401, body: {'code': 401, 'msg': '未登录'}), CitAccess.login),
      ((status: 200, body: null), CitAccess.closed),
      ((status: 404, body: null), CitAccess.closed),
      ((status: 502, body: null), CitAccess.down),
    ]) {
      final cit = CitSource(token: () => 't', send: FakeCit([reply]).send);
      await cit.refresh();
      expect(cit.access, access);
    }
    var token = 'a';
    final cit = CitSource(token: () => token, send: FakeCit([citState('ok')]).send);
    final pending = cit.refresh();
    token = 'b';
    await pending;
    expect(cit.access, CitAccess.unknown);
  });

  group('界面', () {
    Future<(online.SearchController, FakeCit, List<String>)> open(
      WidgetTester tester,
      List<CitReply> replies, {
      Size size = const Size(1000, 800),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final server = FakeCit(replies);
      final cit = CitSource(token: () => 't', send: server.send);
      final controller = online.SearchController(CitPageCatalog());
      addTearDown(controller.dispose);
      final jumps = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          theme: nekoTheme(),
          home: Scaffold(
            body: OnlineSearchPage(
              controller: controller,
              cit: cit,
              onLogin: () => jumps.add('login'),
              onSponsor: () => jumps.add('sponsor'),
              onSubscriptions: () => jumps.add('sources'),
            ),
          ),
        ),
      );
      return (controller, server, jumps);
    }

    Future<void> chooseCit(WidgetTester tester) async {
      await tester.tap(find.text('选择源'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '酷狗').last);
      await tester.pumpAndSettle();
    }

    for (final size in const [Size(1000, 800), Size(380, 720)]) {
      testWidgets('分三组选，选中 Cit 后搜到的歌带标记（宽 ${size.width}）', (tester) async {
        final (controller, server, _) = await open(tester, [citState('ok', used: 12)], size: size);
        expect(server.requests, isEmpty);
        await tester.tap(find.text('选择源'));
        await tester.pumpAndSettle();
        for (final text in ['官方', '旧音源', '可能不稳定', 'Cit', 'B站']) {
          expect(find.text(text), findsOneWidget);
        }
        expect(find.textContaining('赞赏可用'), findsOneWidget);
        await tester.tap(find.widgetWithText(ChoiceChip, '酷狗').last);
        await tester.pumpAndSettle();
        expect(find.text('Cit · 酷狗'), findsOneWidget);
        expect(find.text('全站最近一分钟取了 12 / 50 次'), findsOneWidget);
        await tester.enterText(find.byType(TextField), '夜曲');
        await tester.testTextInput.receiveAction(TextInputAction.search);
        await tester.pumpAndSettle();
        expect(controller.songs.single.via, 'cit');
        expect(controller.songs.single.provider, MusicProvider.kugou);
        expect(server.asked, 0);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('汽水在 Cit 那边搜，名字不带「内置」', (tester) async {
      final (controller, _, _) = await open(tester, [citState('ok')]);
      await tester.tap(find.text('选择源'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ChoiceChip, '咪咕'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, '汽水'));
      await tester.pumpAndSettle();
      expect(find.text('Cit · 汽水'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '起风了');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect((controller.songs.single.via, controller.songs.single.provider), ('cit', MusicProvider.pluginQishui));
      expect(find.text('歌手 · Cit · 汽水'), findsOneWidget);
    });

    testWidgets('没登录、没赞赏时给跳转按钮', (tester) async {
      final (_, _, jumps) = await open(tester, [citState('login')]);
      await chooseCit(tester);
      await tester.tap(find.text('去登录'));
      expect(jumps, ['login']);
      await tester.pumpWidget(const SizedBox());
      final (_, _, more) = await open(tester, [citState('sponsor')]);
      await chooseCit(tester);
      await tester.tap(find.text('去赞赏'));
      expect(more, ['sponsor']);
    });

    testWidgets('暂未开放时 Cit 选不了，别的来源照常', (tester) async {
      final (controller, _, _) = await open(tester, [citState('closed')]);
      await tester.tap(find.text('选择源'));
      await tester.pumpAndSettle();
      expect(find.text('暂未开放'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, '酷狗').last);
      await tester.pumpAndSettle();
      expect(controller.cit, isFalse);
      await tester.tap(find.widgetWithText(ChoiceChip, '酷狗').first);
      await tester.pumpAndSettle();
      expect(controller.provider, MusicProvider.kugou);
    });

    testWidgets('10 秒问一次状态，离开这一页就不问', (tester) async {
      final (_, server, _) = await open(tester, [citState('ok')]);
      await tester.pump(const Duration(seconds: 30));
      expect(server.requests, isEmpty);
      await chooseCit(tester);
      final before = server.requests.length;
      await tester.pump(const Duration(seconds: 1));
      for (var second = 0; second < 20; second++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(server.requests.length - before, 2);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
      expect(server.requests.length - before, 2);
    });
  });
}
