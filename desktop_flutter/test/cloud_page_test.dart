import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/appearance_controller.dart';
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

  testWidgets('额度用完时停在传输页，手动预支后才接着下', (tester) async {
    await open(tester);
    await tester.runAsync(() async {
      transfers.download(name: 'a.flac', size: 10, directory: dir.path, fileId: 'f0');
      await Future<void>.delayed(const Duration(milliseconds: 200));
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
  });

  testWidgets('窄窗口五个页都不溢出', (tester) async {
    await open(tester, size: const Size(400, 900));
    for (final tab in ['传输', '分享', '额度', '赞赏']) {
      await tester.ensureVisible(find.widgetWithText(Tab, tab));
      await tester.tap(find.widgetWithText(Tab, tab));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }
  });
}
