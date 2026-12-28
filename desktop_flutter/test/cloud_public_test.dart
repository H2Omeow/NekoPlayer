import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/appearance_controller.dart';
import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/cloud/cloud_public.dart';
import 'package:nekoplayer_desktop/cloud/cloud_transfers.dart';
import 'package:nekoplayer_desktop/data/account_store.dart';
import 'package:nekoplayer_desktop/ui/cloud/cloud_public_tab.dart';
import 'package:nekoplayer_desktop/ui/cloud_files_page.dart';

import 'cloud_fakes.dart';

PublicFile _file(String id, {String tag = 'other'}) => PublicFile(
  id: id,
  name: '$id.zip',
  size: 1,
  category: 'custom',
  owner: '小明',
  tagId: tag,
  tag: '其他',
);

void main() {
  test('服务器给的数据都读得出来', () {
    final page = PublicPage.fromJson({
      'items': [
        {
          'id': 'p_1',
          'name': '包.zip',
          'size': 1048576,
          'category': 'custom',
          'owner': '小明',
          'tag': {'id': 'tool-system', 'name': '系统优化', 'group': '工具'},
          'downloads': 12,
          'publishedAt': 5,
          'mine': false,
          'saved': true,
        },
      ],
      'next': '5.p_1',
    });
    final item = page.items.single;
    expect((item.id, item.owner, item.tagLabel, item.saved, item.mine), ('p_1', '小明', '工具 / 系统优化', true, false));
    expect(page.next, '5.p_1');

    final mine = MyPublic.fromJson({
      'items': [
        {'id': 'p_1', 'fileId': 'f_1', 'name': '包.zip', 'down': true, 'reason': '侵权', 'saves': 3, 'tag': {'id': 'other'}},
      ],
      'left': 18,
      'reward': {'downloads': 50, 'kind': 'week'},
      'tags': [
        {'id': 'game', 'name': '游戏', 'children': [{'id': 'game-other', 'name': '其他'}]},
      ],
    });
    final own = mine.items.single;
    expect((own.fileId, own.down, own.reason, own.saves), ('f_1', true, '侵权', 3));
    expect((mine.left, mine.rewardDownloads, mine.rewardKind), (18, 50, 'week'));
    expect(mine.tags.single.children.single.id, 'game-other');
    expect(MyPublic.fromJson({'items': const [], 'reward': null}).rewardDownloads, 0);
  });

  test('类型：有扩展名写扩展名，没有时写大概是什么', () {
    expect(cloudFileKind('a.tar.gz', 'custom'), 'GZ');
    expect(cloudFileKind('没有扩展名', 'video'), '视频');
    expect(cloudFileKind('v1.2 正式版 说明', 'custom'), '其他');
  });

  group('翻页和筛选', () {
    test('一页页加载，翻页时重复的不显示两次', () async {
      final asked = <String>[];
      final browser = PublicBrowser((query, after) async {
        asked.add(after);
        return after.isEmpty ? PublicPage([_file('a'), _file('b')], '2') : PublicPage([_file('b'), _file('c')]);
      });
      await browser.refresh();
      await browser.more();
      expect(browser.items.map((item) => item.id), ['a', 'b', 'c']);
      await browser.more();
      expect(asked, ['', '2']);
      browser.update('b', (item) => item.asSaved());
      browser.update('a', (_) => null);
      expect(browser.items.map((item) => (item.id, item.saved)), [('b', true), ('c', false)]);
      browser.dispose();
    });

    test('换了标签以后，之前没回来的结果不要了', () async {
      final slow = Completer<PublicPage>();
      final browser = PublicBrowser((query, _) => query.tag.isEmpty ? slow.future : Future.value(PublicPage([_file('tool')])));
      final first = browser.refresh();
      browser.change(tag: 'tool');
      slow.complete(PublicPage([_file('old')], 'x'));
      await first;
      await pumpEventQueue();
      expect(browser.items.map((item) => item.id), ['tool']);
      expect(browser.loading || browser.hasMore, isFalse);
      browser.dispose();
    });

    test('第一页失败时说原因，翻页失败时前面的还在', () async {
      var broken = true;
      final browser = PublicBrowser((_, after) async {
        if (broken || after.isNotEmpty) throw const CloudException(500, '服务器开小差了');
        return PublicPage([_file('a')], '1');
      });
      await browser.refresh();
      expect((browser.error, browser.loaded), ('服务器开小差了', false));
      broken = false;
      await browser.refresh();
      expect(browser.error, isNull);
      await browser.more();
      expect((browser.items.length, browser.hasMore), (1, true));
      expect(browser.error, isNotNull);
      browser.dispose();
    });

    test('页面关掉以后才回来的结果不会出错', () async {
      final slow = Completer<PublicPage>();
      final browser = PublicBrowser((_, _) => slow.future);
      final work = browser.refresh();
      browser.dispose();
      slow.complete(const PublicPage([]));
      await work;
    });
  });

  group('接口', () {
    late HttpServer server;
    final seen = <String>[];
    var token = '';
    late CloudFilesClient client;
    final blocked = HttpOverrides.current;
    setUp(() async {
      // 测试框架会拦下所有网络请求，这里要连本机的假服务器
      HttpOverrides.global = null;
      seen.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        final body = await utf8.decoder.bind(request).join();
        final login = request.headers.value('authorization') == null ? '' : ' 已登录';
        seen.add('${request.method} ${Uri.decodeFull('${request.uri}')} $body'.trim() + login);
        if (request.uri.path.endsWith('/old')) {
          request.response.statusCode = 404;
          request.response.write('<!DOCTYPE html><pre>Cannot GET</pre>');
        } else {
          request.response.write('{"code":0,"data":{"items":[],"tags":[]}}');
        }
        await request.response.close();
      });
      client = CloudFilesClient(token: () => token, baseUrl: 'http://127.0.0.1:${server.port}');
    });
    tearDown(() async {
      HttpOverrides.global = blocked;
      await server.close(force: true);
    });

    test('没登录能浏览，登录了带上账号', () async {
      token = '';
      await client.publicFiles((tag: '', text: '', hot: false), '');
      await client.publicTags();
      await expectLater(client.savePublic('p1'), throwsA(isA<CloudException>()));
      token = 't';
      await client.publicFiles((tag: 'game', text: '猫', hot: true), '3.p1');
      await client.savePublic('p1');
      await client.publish('f1', const CategoryChoice('other'));
      await client.reportPublic('p1', 'tag', '不对');
      await client.unpublish('p1');
      await client.chunk(publicId: 'p1', offset: 7);
      expect(seen, [
        'GET /cloud/public?sort=new',
        'GET /cloud/public/tags',
        'GET /cloud/public?tag=game&q=猫&sort=hot&after=3.p1 已登录',
        'POST /cloud/public/p1/save 已登录',
        'POST /cloud/public {"fileId":"f1","tag":"other"} 已登录',
        'POST /cloud/public/p1/report {"reason":"tag","note":"不对"} 已登录',
        'DELETE /cloud/public/p1 已登录',
        'POST /cloud/public/p1/chunk {"offset":7} 已登录',
      ]);
    });

    test('服务器还没有这个接口时，说正在升级', () async {
      token = 't';
      await expectLater(
        client.unpublish('old'),
        throwsA(isA<CloudException>().having((error) => error.message, 'message', '服务器正在升级云存储，请稍后刷新。')),
      );
    });
  });

  group('页面', () {
    late FakeCloudClient client;
    late CloudTransfers transfers;
    late Directory dir;
    var logins = 0;
    setUp(() {
      client = FakeCloudClient();
      transfers = fakeTransfers(client);
      dir = Directory.systemTemp.createTempSync('neko-cloud-public');
      logins = 0;
    });
    tearDown(() => dir.deleteSync(recursive: true));

    Future<void> open(
      WidgetTester tester, {
      AccountStore? accounts,
      bool login = true,
      Size size = const Size(1000, 1200),
    }) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final appearance = AppearanceController()
        ..readable = false
        ..downloadDirectory = dir.path;
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => AppearanceScope(controller: appearance, child: child!),
          home: CloudFilesPage(
            accounts: accounts ?? SignedInAccounts(),
            transfers: transfers,
            onLogin: login ? () => logins++ : null,
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (accounts == null) {
        await tester.tap(find.widgetWithText(Tab, '公开文件库'));
        await tester.pumpAndSettle();
      }
    }

    Finder inRow(String name, Finder what) =>
        find.descendant(of: find.ancestor(of: find.text(name), matching: find.byType(ListTile)), matching: what);
    Finder button(String text) => find.widgetWithText(FilledButton, text).last;
    const novel = '雪夜列车 汉化版 v1.2.zip';

    testWidgets('没登录直接打开公开库，能看能搜，下载和转存先去登录', (tester) async {
      await open(tester, accounts: SignedOutAccounts());
      expect(find.text(novel), findsOneWidget);
      expect(find.textContaining('白露 分享 · 游戏 / galgame'), findsOneWidget);
      expect(find.textContaining('ZIP · 860MB · 128 人下载过'), findsOneWidget);
      expect(find.text('公开我的文件'), findsNothing);
      await tester.tap(find.byTooltip('转存到我的云存储').first);
      await tester.pumpAndSettle();
      expect(find.text('要先登录'), findsOneWidget);
      await tester.tap(button('登录'));
      await tester.pumpAndSettle();
      expect(logins, 1);
      expect(client.calls.where((call) => !call.startsWith('public')), isEmpty);

      await tester.tap(find.widgetWithText(Tab, '文件'));
      await tester.pumpAndSettle();
      expect(find.text('登录后使用云存储'), findsOneWidget);
    });

    testWidgets('按标签、文件名筛选，按下载量排序，接着往下加载', (tester) async {
      client.pageSize = 2;
      await open(tester);
      expect(find.text('像素小镇原声.flac'), findsNothing);
      await tester.tap(find.text('加载更多'));
      await tester.pumpAndSettle();
      expect(find.text('像素小镇原声.flac'), findsOneWidget);
      expect(find.text('加载更多'), findsNothing);

      await tester.tap(find.widgetWithText(ChoiceChip, '工具'));
      await tester.pumpAndSettle();
      expect(find.text(novel), findsNothing);
      await tester.tap(find.widgetWithText(ChoiceChip, '网页浏览'));
      await tester.pumpAndSettle();
      expect(find.text('没有符合条件的文件'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, '全部'));
      await tester.pumpAndSettle();

      client.calls.clear();
      await tester.enterText(find.byType(TextField), '小');
      await tester.pump(const Duration(milliseconds: 100));
      await tester.enterText(find.byType(TextField), '小工具 ');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(client.calls, ['public |小工具|new|']);
      expect(find.text('桌面整理小工具.exe'), findsOneWidget);

      await tester.tap(find.byTooltip('排序'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('下载最多'));
      await tester.pumpAndSettle();
      expect(client.calls.last, 'public |小工具|hot|');
    });

    testWidgets('转存前说清楚会一起消失，确认后标上已转存', (tester) async {
      await open(tester);
      await tester.tap(inRow(novel, find.byTooltip('转存到我的云存储')));
      await tester.pumpAndSettle();
      expect(find.textContaining('不占你的空间'), findsOneWidget);
      expect(find.textContaining('你转存的也会一起消失'), findsOneWidget);
      expect(client.calls, isNot(contains('save p1')));
      await tester.tap(button('转存'));
      await tester.pumpAndSettle();
      expect(client.calls, contains('save p1'));
      expect(inRow(novel, find.text('已转存')), findsOneWidget);
      expect(inRow(novel, find.byTooltip('转存到我的云存储')), findsNothing);
      // 自己的不能转存
      expect(inRow('歌单备份 2026 冬.zip', find.text('我的')), findsOneWidget);
    });

    testWidgets('下载先问，走公开库自己的下载接口', (tester) async {
      await open(tester);
      await tester.tap(inRow(novel, find.byTooltip('下载')));
      await tester.pumpAndSettle();
      expect(find.textContaining('会用你自己的下载额度'), findsOneWidget);
      await tester.tap(button('下载'));
      for (var i = 0; i < 10; i++) {
        await tester.pump(const Duration(milliseconds: 200));
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      await tester.pumpAndSettle();
      expect(client.calls, contains('chunk p1'));
      expect(transfers.tasks.single.publicId, 'p1');
    });

    testWidgets('举报要选原因', (tester) async {
      await open(tester);
      await tester.tap(inRow(novel, find.byTooltip('更多')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('举报'));
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(button('举报')).onPressed, isNull);
      await tester.tap(find.widgetWithText(ChoiceChip, '侵权'));
      await tester.enterText(find.byType(TextField).last, ' 是我画的 ');
      await tester.pumpAndSettle();
      await tester.tap(button('举报'));
      await tester.pumpAndSettle();
      expect(client.calls, contains('report p1 copyright 是我画的'));
    });

    testWidgets('公开要选标签；转存来的和已经公开的不能选', (tester) async {
      await open(tester);
      await tester.tap(find.text('公开我的文件'));
      await tester.pumpAndSettle();
      final dialog = find.byType(PickPublicDialog);
      expect(find.descendant(of: dialog, matching: find.byType(ListTile)), findsNWidgets(2));
      await tester.tap(find.text('夜航星 (Live).flac'));
      await tester.pumpAndSettle();
      expect(find.textContaining('取消后别人转存的也会一起消失'), findsOneWidget);
      expect(find.text('今天还能公开 18 个'), findsOneWidget);
      expect(find.text('新建分类'), findsNothing, reason: '老服务器没有这个功能');
      expect(find.textContaining('重置卡'), findsNothing);
      expect(tester.widget<FilledButton>(button('公开')).onPressed, isNull);
      await tester.tap(find.widgetWithText(ChoiceChip, '游戏').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '自制').last);
      await tester.pumpAndSettle();
      await tester.tap(button('公开'));
      await tester.pumpAndSettle();
      expect(client.calls, contains('publish f0 game-homebrew'));
    });

    testWidgets('公开时新建分类：填了名字才能公开，等审核说清楚', (tester) async {
      client.mineOverride = const MyPublic(tags: FakeCloudClient.tags, left: 18, newTag: NewCategoryQuota(3));
      await open(tester);
      await tester.tap(find.text('公开我的文件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('夜航星 (Live).flac'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('新建分类'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建分类'));
      await tester.pumpAndSettle();
      expect(find.textContaining('今天还能新建 3 个'), findsOneWidget);
      expect(tester.widget<FilledButton>(button('公开')).onPressed, isNull);
      await tester.enterText(find.descendant(of: find.byType(PublishDialog), matching: find.byType(TextField)), ' 联机一二三四五六七八九十 ');
      await tester.ensureVisible(find.text('放在「游戏」下面'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('放在「游戏」下面'));
      await tester.pumpAndSettle();
      await tester.tap(button('公开'));
      await tester.pumpAndSettle();
      expect(client.calls, contains('publish f0 new:联机一二三四五六七八九@game'));
      expect(find.textContaining('新分类「联机一二三四五六七八九」等待审核'), findsOneWidget);

      client.mineOverride = const MyPublic(tags: FakeCloudClient.tags, left: 18, newTag: NewCategoryQuota(0));
      await tester.tap(find.text('公开我的文件'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('夜航星 (Live).flac').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('新建分类'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('新建分类'));
      await tester.pumpAndSettle();
      expect(find.text('今天新建的分类已经到上限了，明天再来'), findsOneWidget);
      expect(tester.widget<FilledButton>(button('公开')).onPressed, isNull);
    });

    testWidgets('今天的数量用完、被禁止公开时都不能公开', (tester) async {
      client.mineOverride = const MyPublic(tags: FakeCloudClient.tags, left: 0, rewardDownloads: 50, rewardKind: 'week');
      await open(tester);
      Future<void> pick() async {
        await tester.tap(find.text('公开我的文件'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('夜航星 (Live).flac'));
        await tester.pumpAndSettle();
      }

      await pick();
      expect(find.text('有 50 个人下载过，就送你一张每周重置卡。'), findsOneWidget);
      expect(find.text('今天公开的文件已经到上限了，明天再来'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, '游戏').last);
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ChoiceChip, '自制').last);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(button('公开')).onPressed, isNull);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      client.mineOverride = const MyPublic(banned: true, banReason: '多次侵权');
      await pick();
      expect(find.byType(PublishDialog), findsNothing);
      expect(find.text('你暂时不能公开文件：多次侵权'), findsOneWidget);
    });

    testWidgets('文件页标出公开中和转存的，取消公开后公开库里也没了', (tester) async {
      await open(tester);
      await tester.tap(find.widgetWithText(Tab, '文件'));
      await tester.pumpAndSettle();
      expect(inRow('歌单备份 2026 冬.zip', find.textContaining('公开中')), findsOneWidget);
      expect(inRow('专辑封面.png', find.textContaining('转存的，不占空间')), findsOneWidget);
      await tester.tap(inRow('专辑封面.png', find.byTooltip('更多')));
      await tester.pumpAndSettle();
      expect(find.text('公开到文件库'), findsNothing);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.textContaining('只删你转存的这一份'), findsOneWidget);
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();

      await tester.tap(inRow('歌单备份 2026 冬.zip', find.byTooltip('更多')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消公开'));
      await tester.pumpAndSettle();
      expect(find.textContaining('别人转存的也会一起消失'), findsOneWidget);
      expect(client.calls, isNot(contains('unpublish p0')));
      await tester.tap(button('取消公开'));
      await tester.pumpAndSettle();
      expect(client.calls, contains('unpublish p0'));
    });

    testWidgets('分享页列出我公开的：能换标签，下架的说明原因', (tester) async {
      client.mineOverride = MyPublic(
        tags: FakeCloudClient.tags,
        left: 18,
        items: [
          MyPublicFile(
            client.library[2],
            fileId: 'f3',
            saves: 2,
            newTag: const NewCategory('联机', refused: true, reason: '太笼统'),
          ),
          MyPublicFile(_file('p8'), fileId: 'f8', down: true, reason: '侵权'),
        ],
      );
      await open(tester);
      await tester.tap(find.text('我公开的'));
      await tester.pumpAndSettle();
      expect(find.text('其他 · 3 人下载过 · 2 人转存'), findsOneWidget);
      expect(find.text('被管理员下架了：侵权。原文件还在你的云存储里。'), findsOneWidget);
      expect(find.text('新分类「联机」没有通过：太笼统'), findsOneWidget);
      expect(find.text('分享链接'), findsOneWidget);
      expect(find.byTooltip('换标签'), findsOneWidget);
      await tester.tap(find.byTooltip('换标签'));
      await tester.pumpAndSettle();
      expect(find.textContaining('今天还能公开'), findsNothing);
      // 没通过的，保持「其他」也能存，之后就不再提
      expect(tester.widget<FilledButton>(button('保存')).onPressed, isNotNull);
      final chip = find.descendant(of: find.byType(PublishDialog), matching: find.widgetWithText(ChoiceChip, '工具'));
      expect(find.widgetWithText(ChoiceChip, '网页浏览'), findsNothing);
      await tester.tap(chip);
      await tester.pumpAndSettle();
      expect(tester.widget<FilledButton>(button('保存')).onPressed, isNull);
      await tester.tap(find.widgetWithText(ChoiceChip, '网页浏览'));
      await tester.pumpAndSettle();
      await tester.tap(button('保存'));
      await tester.pumpAndSettle();
      expect(client.calls, contains('publish f3 tool-browser'));
    });

    testWidgets('窄窗口不溢出，转存收进菜单', (tester) async {
      await open(tester, size: const Size(400, 900));
      expect(tester.takeException(), isNull);
      expect(find.byTooltip('转存到我的云存储'), findsNothing);
      await tester.tap(inRow(novel, find.byTooltip('更多')));
      await tester.pumpAndSettle();
      expect(find.text('转存到我的云存储'), findsOneWidget);
    });
  });
}
