import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/appearance_controller.dart';
import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/cloud/cloud_transfers.dart';
import 'package:nekoplayer_desktop/ui/cloud/meme_text.dart';
import 'package:nekoplayer_desktop/ui/cloud_files_page.dart';

import 'cloud_fakes.dart';

void main() {
  late FakeCloudClient client;
  late CloudTransfers transfers;
  late Directory dir;
  String? copied;

  setUp(() async {
    client = FakeCloudClient();
    transfers = fakeTransfers(client);
    dir = Directory.systemTemp.createTempSync('neko-cloud-page');
    copied = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        if (call.method == 'Clipboard.getData') return {'text': copied ?? ''};
        return null;
      },
    );
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<void> open(WidgetTester tester, {String? shared, Size size = const Size(1000, 1400)}) async {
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
          accounts: SignedInAccounts(),
          transfers: transfers,
          sharedToken: shared,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  // 下载要写真实文件：界面动画和磁盘操作轮流推进
  Future<void> settleIo(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 200));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    await tester.pumpAndSettle();
  }

  Finder menuOf(String name) => find.descendant(
    of: find.ancestor(of: find.text(name), matching: find.byType(ListTile)),
    matching: find.byTooltip('更多'),
  );

  testWidgets('搜索、分类、排序和多选删除', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), '夜航');
    await tester.pumpAndSettle();
    expect(find.text('毕业旅行混剪.mp4'), findsNothing);
    await tester.enterText(find.byType(TextField), '');
    await tester.tap(find.widgetWithText(ChoiceChip, '图片'));
    await tester.pumpAndSettle();
    expect(find.text('专辑封面.png'), findsOneWidget);
    expect(find.text('夜航星 (Live).flac'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, '全部'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('多选'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('专辑封面.png'));
    await tester.tap(find.text('毕业旅行混剪.mp4'));
    await tester.pumpAndSettle();
    expect(find.text('已选 2 个，51MB'), findsOneWidget);
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(client.calls, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, '删除').last);
    await tester.pumpAndSettle();
    expect(client.calls, ['delete f1', 'delete f2']);
    expect(find.text('专辑封面.png'), findsNothing);
  });

  testWidgets('重命名；两种分享链接都说明扣谁的额度', (tester) async {
    await open(tester);
    await tester.tap(menuOf('专辑封面.png'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('重命名'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, '封面.png');
    await tester.tap(find.text('保存'));
    await tester.pumpAndSettle();
    expect(client.calls, ['rename f2 封面.png']);

    await tester.tap(find.byTooltip('分享').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('用对方自己的下载额度'), findsOneWidget);
    expect(find.textContaining('每次下载扣你的额度'), findsOneWidget);
    await tester.tap(find.text('直接文件链接'));
    await tester.tap(find.text('30 天'));
    await tester.tap(find.text('5 次'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('生成链接'));
    await tester.pumpAndSettle();
    expect(client.calls.last, 'share f0 true 30 5');
    expect(copied, 'https://player.nekoh2o.top/d/Token1234567');
  });

  testWidgets('分享可以选永不过期，列表里也这样写', (tester) async {
    await open(tester);
    await tester.tap(find.byTooltip('分享').first);
    await tester.pumpAndSettle();
    expect(find.text('365 天'), findsNothing);
    await tester.tap(find.text('永不'));
    await tester.tap(find.text('生成链接'));
    await tester.pumpAndSettle();
    expect(client.calls.last, 'share f0 false 0 0');
    await tester.tap(find.widgetWithText(Tab, '分享'));
    await tester.pumpAndSettle();
    expect(find.textContaining('永不过期'), findsOneWidget);
    expect(find.textContaining('到期'), findsOneWidget);
  });

  testWidgets('额度用完时停在传输页，手动预支后才接着下', (tester) async {
    await open(tester);
    await tester.runAsync(() async {
      transfers.download(name: 'a.flac', size: 10, directory: dir.path, fileId: 'f0');
      // 等它真的停下来；机器忙的时候固定等一小会儿不够
      for (var i = 0; i < 100 && (client.calls.isEmpty || transfers.tasks.any((task) => task.active)); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('传输 (1)'));
    await tester.pumpAndSettle();
    expect(find.textContaining('下载已暂停，不会自动预支'), findsOneWidget);
    expect(client.calls, ['chunk f0']);

    await tester.tap(find.text('去预支'));
    await tester.pumpAndSettle();
    expect(find.text('1 份'), findsOneWidget);
    await tester.tap(find.byTooltip('增加'));
    await tester.pumpAndSettle();
    expect(find.text('1000MB'), findsNWidgets(2));
    await tester.tap(find.text('确认预支'));
    await settleIo(tester);
    expect(client.calls, ['chunk f0', 'borrow 2', 'chunk f0']);
  });

  testWidgets('额度页：用卡要确认，签到后按钮变灰', (tester) async {
    await open(tester);
    await tester.tap(find.text('额度'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '使用').first);
    await tester.pumpAndSettle();
    expect(client.calls, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, '使用').last);
    await tester.pumpAndSettle();
    expect(client.calls, ['card five']);
    expect(find.text('5 小时重置卡 × 1'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '签到'));
    await tester.pumpAndSettle();
    expect(find.text('已签到'), findsOneWidget);
  });

  testWidgets('节日送的卡有标签；送的周卡不占平时的名额', (tester) async {
    await open(tester);
    await tester.tap(find.text('额度'));
    await tester.pumpAndSettle();
    expect(find.text('新年礼物'), findsNothing);
    expect(find.text('立刻恢复全部每周额度，最多留 1 张'), findsOneWidget);

    client
      ..gifts = {'five', 'week'}
      ..weekCards = 2;
    await tester.tap(find.widgetWithText(FilledButton, '签到'));
    await tester.pumpAndSettle();
    expect(find.text('新年礼物'), findsNWidgets(2));
    expect(find.text('每周重置卡 × 2'), findsOneWidget);
    expect(find.text('立刻恢复全部每周额度'), findsOneWidget);
  });

  test('送的卡看来源，老服务器没有这一项', () {
    final cards = {
      'five': 2,
      'week': 1,
      'items': [
        {'kind': 'five', 'source': 'tasks'},
        {'kind': 'week', 'source': 'gift:newyear2027'},
        '坏的',
      ],
    };
    expect(CloudState.fromJson({'cards': cards}).gifts, {'week'});
    expect(CloudState.fromJson({'cards': {'five': 2, 'week': 1}}).gifts, isEmpty);
    expect(CloudState.fromJson({'cards': {'five': 2}}).received, isNull);
    expect(CloudState.fromJson({'cards': {'gifts': ['newyear2027']}}).received, {'newyear2027'});
  });

  testWidgets('打折时划掉原价，写清活动和截止时间；平时什么都没有', (tester) async {
    await open(tester);
    await tester.tap(find.text('赞赏'));
    await tester.pumpAndSettle();
    expect(find.textContaining('折'), findsNothing);
    expect(find.text('¥32.5'), findsNothing);

    client.sale = true;
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    await tester.tap(find.text('赞赏'));
    await tester.pumpAndSettle();
    expect(find.text('元旦优惠 8 折 · 1-04 00:00 截止'), findsOneWidget);
    expect(find.text('¥51.84 / 月'), findsOneWidget);
    expect(find.text('¥26 / 月'), findsOneWidget);
    final buttons = find.widgetWithText(FilledButton, '去赞赏');
    expect({for (var index = 0; index < 3; index++) tester.getTopLeft(buttons.at(index)).dy}, hasLength(1));
    final old = tester.widget<MemeText>(find.byWidgetPredicate((w) => w is MemeText && w.text == '¥64.8'));
    expect(old.style!.decoration, TextDecoration.lineThrough);
  });

  test('折扣的写法', () {
    expect(CloudDiscount.parse({'name': '元旦优惠', 'percent': 85, 'until': 0})!.label, '8.5 折');
    for (final bad in [null, 80, {'name': '元旦优惠'}, {'name': '元旦优惠', 'percent': 100}]) {
      expect(CloudDiscount.parse(bad), isNull);
    }
  });

  testWidgets('连点两下「去赞赏」只下一个订单，付多少以订单为准', (tester) async {
    client.orderAmount = 6.39;
    await open(tester);
    await tester.tap(find.text('赞赏'));
    await tester.pumpAndSettle();
    final order = find.widgetWithText(FilledButton, '去赞赏').first;
    await tester.tap(order);
    await tester.pump(const Duration(milliseconds: 60));
    await tester.tap(order);
    await tester.pumpAndSettle();
    expect(client.calls, ['order sponsor 1']);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is MemeText && w.text == '扫码支付 ¥6.39'), findsOneWidget);

    await tester.tap(find.text('稍后再说'));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(order).onPressed, isNotNull);
  });

  testWidgets('从分享链接打开先问再下', (tester) async {
    await open(tester, shared: 'Token1234567');
    expect(find.textContaining('会用你自己的下载额度'), findsOneWidget);
    await tester.tap(find.text('下载'));
    await settleIo(tester);
    expect(client.calls, ['chunk Token1234567']);
    expect(find.text('朋友发来的歌.flac'), findsOneWidget);
  });

  testWidgets('赞赏页标明倍率，3.25 连点 7 次出彩蛋', (tester) async {
    await open(tester);
    await tester.tap(find.text('赞赏'));
    await tester.pumpAndSettle();
    final note = find.byWidgetPredicate((w) => w is MemeText && w.text == '≈ Pro × 3.25');
    expect(note, findsNWidgets(3));
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.text('3.25').first);
    }
    await tester.pumpAndSettle();
    expect(find.text('已完成今日325大学习'), findsNothing);
    await tester.tap(find.text('3.25').first);
    await tester.pumpAndSettle();
    expect(find.text('已完成今日325大学习'), findsOneWidget);
    expect(find.textContaining('送你 1 张每周重置卡'), findsOneWidget);
    expect(client.found, isTrue);
  });

  testWidgets('每日和每周任务：签到得点、复制和填写邀请码、隐藏任务不说是什么', (tester) async {
    await open(tester, size: const Size(1000, 2400));
    await tester.tap(find.text('额度'));
    await tester.pumpAndSettle();
    expect(find.text('本周 3 / 5 点'), findsOneWidget);
    expect(find.text('今天已听 13 分钟'), findsOneWidget);
    expect(find.text('???'), findsNWidgets(2));
    await tester.tap(find.widgetWithText(FilledButton, '签到'));
    await tester.pumpAndSettle();
    expect(find.text('本周 4 / 5 点'), findsOneWidget);
    await tester.tap(find.text('复制邀请码'));
    expect(copied, contains('7KQ2MXRA'));
    await tester.tap(find.widgetWithText(FilledButton, '填写'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'ABCD2345 ');
    await tester.tap(find.widgetWithText(FilledButton, '填写').last);
    await tester.pumpAndSettle();
    expect(client.calls, ['invite ABCD2345']);
    expect(find.text('填写邀请码'), findsNothing);
  });

  testWidgets('窄窗口六个页都不溢出', (tester) async {
    await open(tester, size: const Size(400, 900));
    for (final tab in ['公开文件库', '传输', '分享', '额度', '赞赏']) {
      await tester.ensureVisible(find.widgetWithText(Tab, tab));
      await tester.tap(find.widgetWithText(Tab, tab));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });

  test('上传说明里的大小按服务器的设置', () {
    CloudTier free(List<int>? limits) =>
        CloudTier(id: 'free', label: '免费', price: 0, storageBytes: 1, fiveBytes: 1, weekBytes: 1, fileLimits: limits);
    expect(fileLimitText(free([1 << 30, 1 << 30, 1 << 30, 1 << 30])), '每个文件最多 1GB');
    expect(fileLimitText(free([50 << 20, 5 << 20, 0, 1 << 30])), '视频最多 50MB，图片 5MB，音乐 不限，自定义文件 1GB');
    expect(fileLimitText(free(null)), isNull);
    expect(
      CloudTier.fromJson('free', {'maxVideo': 1, 'maxImage': 2, 'maxAudio': 3, 'maxCustom': 4}).fileLimits,
      [1, 2, 3, 4],
    );
  });
}
