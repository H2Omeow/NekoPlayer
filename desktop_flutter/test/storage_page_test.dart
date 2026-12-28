import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/audio_cache.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/storage/storage_book.dart';
import 'package:nekoplayer_desktop/storage/storage_controller.dart';
import 'package:nekoplayer_desktop/storage/storage_rules.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/storage/storage_page.dart';

import 'fakes.dart';

StorageItem _item(StorageKind kind, String id, int megabytes, {bool inUse = false, bool onlyCopy = false}) => StorageItem(
  kind: kind,
  id: id,
  title: '东西 $id',
  detail: '说明 $id',
  size: megabytes * storageMegabyte,
  used: DateTime.now().subtract(const Duration(days: 10)).millisecondsSinceEpoch,
  inUse: inUse,
  onlyCopy: onlyCopy,
  song: kind == StorageKind.music
      ? OnlineSong(provider: MusicProvider.netease, id: id, title: '东西 $id', artist: 'Neko')
      : null,
);

void main() {
  late Map<StorageKind, MemoryShelf> shelves;
  late StorageController storage;
  late PlayerController player;
  late AudioCache cache;

  setUp(() {
    shelves = {
      StorageKind.music: MemoryShelf(StorageKind.music, [
        _item(StorageKind.music, 'a', 30),
        _item(StorageKind.music, 'b', 20),
        _item(StorageKind.music, 'c', 10, inUse: true),
      ]),
      StorageKind.download: MemoryShelf(StorageKind.download, [_item(StorageKind.download, 'd', 40)]),
      StorageKind.account: MemoryShelf(StorageKind.account, [_item(StorageKind.account, 'site', 0)]),
      StorageKind.app: MemoryShelf(StorageKind.app, [_item(StorageKind.app, 'program', 100)]),
    };
  });

  Future<void> show(WidgetTester tester, {Size size = const Size(1000, 900), double scale = 1}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    // 在用例里建：放在 setUp 里，排队的活会等不到测试的时钟
    storage = StorageController(book: StorageBook(MemoryStore()), shelves: shelves.values.toList());
    player = PlayerController(engine: FakeEngine(), store: MemoryStore());
    cache = AudioCache(directory: Directory('${Directory.systemTemp.path}/neko-unused'), store: MemoryStore());
    await tester.pumpWidget(
      MaterialApp(
        theme: nekoTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: StoragePage(storage: storage, player: player, cache: cache),
      ),
    );
    await tester.pumpAndSettle();
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      storage.dispose();
      cache.dispose();
      player.dispose();
    });
  }

  Future<void> open(WidgetTester tester, String name) async {
    await tester.tap(find.text(name));
    await tester.pumpAndSettle();
  }

  List<String> left(StorageKind kind) => [for (final item in shelves[kind]!.rows) item.id];

  testWidgets('总览列出每一类和总数', (tester) async {
    await show(tester);
    expect(find.text('200MB'), findsOneWidget);
    expect(find.text('60MB'), findsOneWidget);
    expect(find.text('3 项 · 最多 512MB'), findsOneWidget);
    expect(find.text('1 项 · 不自动清理'), findsOneWidget);
    expect(find.text('东西 site'), findsOneWidget);
  });

  testWidgets('单首缓存直接删；保留的在清空时默认留下，正在播放的一直留着', (tester) async {
    await show(tester);
    await open(tester, '音乐缓存');
    expect(find.text('正在播放'), findsOneWidget);
    expect(find.byTooltip('删除'), findsNWidgets(2));
    await tester.tap(find.byTooltip('保留，自动清理时不删').first);
    await tester.pumpAndSettle();
    expect(find.byTooltip('取消保留'), findsOneWidget);

    await open(tester, '清空');
    expect(find.text('标了保留的 1 项也一起删'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '清空'));
    await tester.pumpAndSettle();
    expect(left(StorageKind.music), ['a', 'c']);

    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    expect(left(StorageKind.music), ['c'], reason: '手动删不受保留影响，也不用再问');
  });

  testWidgets('只有本机一份的：清空跳过，单删和多选都说清楚', (tester) async {
    shelves[StorageKind.music]!.rows.add(_item(StorageKind.music, 'mine', 50, onlyCopy: true));
    await show(tester);
    await open(tester, '音乐缓存');
    await tester.tap(find.byTooltip('删除').first);
    await tester.pumpAndSettle();
    expect(find.text('只有本机有这一份，删了找不回来。'), findsOneWidget);
    await open(tester, '取消');

    await open(tester, '多选');
    await open(tester, '全选');
    await open(tester, '删除所选（3）');
    expect(find.textContaining('其中 1 项只有本机有'), findsOneWidget);
    await open(tester, '取消');
    await open(tester, '完成');

    await open(tester, '清空');
    await tester.tap(find.widgetWithText(FilledButton, '清空'));
    await tester.pumpAndSettle();
    expect(left(StorageKind.music), ['c', 'mine']);
  });

  testWidgets('多选只选得到能删的', (tester) async {
    await show(tester);
    await open(tester, '音乐缓存');
    await open(tester, '多选');
    await tester.tap(find.text('东西 c'));
    await tester.pumpAndSettle();
    expect(find.text('删除所选（0）'), findsOneWidget);
    await open(tester, '全选');
    await open(tester, '删除所选（2）');
    expect(find.text('删除选中的 2 项？'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(left(StorageKind.music), ['c']);
    expect(find.text('多选'), findsOneWidget, reason: '删完回到平常的样子');
  });

  testWidgets('点缓存的歌就播放', (tester) async {
    await show(tester);
    await open(tester, '音乐缓存');
    await tester.tap(find.text('东西 a'));
    await tester.pumpAndSettle();
    expect(player.current?.online?.id, 'a');
  });

  testWidgets('改上限马上清理；自定义的数字带单位', (tester) async {
    await show(tester);
    await open(tester, '音乐缓存');
    await open(tester, '最多占用');
    await open(tester, '自定义');
    await tester.enterText(find.byType(TextField), '5');
    await tester.pumpAndSettle();
    expect(find.text('最少 10MB'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '35');
    await tester.pumpAndSettle();
    await open(tester, '确定');
    expect(storage.rule(StorageKind.music).limit, 35 * storageMegabyte);
    expect(left(StorageKind.music), ['b', 'c'], reason: '次数和时间都一样时按原来的顺序，删到不超为止');
    expect(find.textContaining('删了 1 项，腾出 30MB'), findsOneWidget);
    await open(tester, '超出时先删');
    await open(tester, '最大的');
    expect(storage.rule(StorageKind.music).order, StorageOrder.largest);
  });

  testWidgets('下载的文件：删之前要确认，打开自动删除也要确认', (tester) async {
    await show(tester);
    await open(tester, '下载的文件');
    await tester.tap(find.byTooltip('删除'));
    await tester.pumpAndSettle();
    expect(find.textContaining('要再用得重新下载'), findsOneWidget);
    await open(tester, '取消');
    expect(left(StorageKind.download), ['d']);

    await open(tester, '最多占用');
    await open(tester, '1GB');
    expect(find.text('自动删除下载的文件？'), findsOneWidget);
    await open(tester, '取消');
    expect(storage.rule(StorageKind.download).active, isFalse);
    await open(tester, '定期删掉很久没用的');
    await open(tester, '7 天没用过');
    await open(tester, '开启');
    expect(storage.rule(StorageKind.download).idleDays, 7);
    expect(left(StorageKind.download), isEmpty);
  });

  testWidgets('账户退出前说明会失去什么；软件本体不能删', (tester) async {
    await show(tester);
    await open(tester, '账户信息');
    expect(find.text('自动清理'), findsNothing);
    await open(tester, '退出');
    expect(find.textContaining('云同步、云存储和社区会用不了'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '退出'));
    await tester.pumpAndSettle();
    expect(left(StorageKind.account), isEmpty);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await open(tester, '软件本体');
    expect(find.byTooltip('删除'), findsNothing);
    expect(find.byTooltip('保留，自动清理时不删'), findsNothing);
  });

  testWidgets('删不掉的如实说', (tester) async {
    shelves[StorageKind.music]!.stuck.add('a');
    await show(tester);
    await open(tester, '音乐缓存');
    await tester.tap(find.byTooltip('删除').first);
    await tester.pumpAndSettle();
    expect(find.textContaining('有 1 项没删掉'), findsOneWidget);
  });

  testWidgets('窗口很小、字很大时也放得下，能滚到底', (tester) async {
    await show(tester, size: const Size(420, 400), scale: 1.6);
    expect(tester.takeException(), isNull);
    for (final name in ['音乐缓存', '下载的文件', '账户信息', '软件本体']) {
      await tester.scrollUntilVisible(find.text(name), 80, scrollable: find.byType(Scrollable).first);
      await tester.pumpAndSettle();
      await open(tester, name);
      expect(tester.takeException(), isNull, reason: name);
      await tester.drag(find.byType(Scrollable).last, const Offset(0, -900));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: name);
      await tester.pageBack();
      await tester.pumpAndSettle();
    }
  });
}
