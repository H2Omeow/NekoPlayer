import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/appearance_controller.dart';
import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/ui/appearance_page.dart';
import 'package:nekoplayer_desktop/ui/cloud_files_page.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/wallpaper/wallpaper_page.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper_library.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper_probe.dart';

import 'wallpaper_fakes.dart';

void main() {
  late WallpaperRig rig;
  late AppearanceController appearance;
  WallpaperLibrary library() => appearance.wallpapers;
  String? copied;

  setUp(() {
    copied = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
        return null;
      },
    );
    rig = WallpaperRig(
      site: [
        siteRow('w1', category: 1),
        siteRow('w2'),
        siteRow('w3', category: 2),
        siteRow('tall1', tall: true),
      ],
    )..categories = [
      {'id': 1, 'name': '甘城猫猫'},
      {'id': 2, 'name': '明日方舟'},
    ];
  });

  // 文件是真的读写，每读写一次要推进一轮；一直有加载圈，不能用 pumpAndSettle
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 30));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 4)));
    }
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// 机器忙的时候读写会慢，等到了再往下走。
  Future<void> until(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 50 && !ready(); i++) {
      await settle(tester);
    }
    expect(ready(), isTrue);
  }

  Future<void> show(
    WidgetTester tester, {
    bool signedIn = false,
    List<String> picks = const [],
    Size size = const Size(1100, 1600),
    VoidCallback? onPublicLibrary,
    Widget Function()? page,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    appearance = AppearanceController(
      wallpapers: (controller) => rig.library(
        onShow: controller.displayWallpaper,
        isEnabled: () => controller.wallpaperEnabled,
        signedIn: signedIn,
      ),
    )..readable = false;
    addTearDown(rig.clean);
    await tester.pumpWidget(
      MaterialApp(
        theme: nekoTheme(),
        builder: (context, child) => AppearanceScope(
          controller: appearance,
          child: MediaQuery(
            data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
            child: child!,
          ),
        ),
        home:
            page?.call() ??
            WallpaperPage(appearance: appearance, pick: () async => picks, onPublicLibrary: onPublicLibrary),
      ),
    );
    await settle(tester);
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    appearance.dispose();
    await settle(tester);
  }

  Finder tile(String id) => find.byKey(ValueKey(id));

  testWidgets('本站的按分类和横竖筛选，点一张设为壁纸', (tester) async {
    await show(tester);
    expect(tile('site-w1'), findsOneWidget);
    expect(tile('site-tall1'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, '甘城猫猫').last);
    await settle(tester);
    expect((tile('site-w1').evaluate().length, tile('site-w2').evaluate().length), (1, 0));
    await tester.tap(find.text('竖屏').last);
    await settle(tester);
    expect(find.text('没有竖屏壁纸'), findsOneWidget);
    await tester.tap(find.text('横屏').last);
    await settle(tester);

    await tester.tap(tile('site-w1'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, '设为壁纸'));
    await settle(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect((library().showing!.id, appearance.wallpaperEnabled), ('site-w1', true));
    expect(appearance.wallpaper, isNotNull);
    expect(tester.takeException(), isNull);
    await close(tester);
  });

  testWidgets('选随机的范围和多久换一次', (tester) async {
    await show(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '明日方舟').first);
    await tester.tap(find.widgetWithText(ChoiceChip, '每天'));
    await settle(tester);
    expect((library().range, library().change), ('c2', WallpaperChange.daily));
    await tester.tap(find.text('随机换一张'));
    await settle(tester);
    expect(library().showing!.id, 'site-w3');
    await tester.tap(find.text('恢复纯色背景'));
    await settle(tester);
    expect((library().showing, appearance.wallpaperEnabled), (null, false));
    await close(tester);
  });

  testWidgets('还没有壁纸时给提示，能去本站选或从本机加；公开文件库没做好，不显示', (tester) async {
    await show(tester, picks: ['${rig.dir.path}/海边.mp4']);
    await tester.runAsync(() async => rig.local('海边.mp4'));
    await tester.tap(find.text('我的壁纸库').last);
    await settle(tester);
    expect(find.text('还没有壁纸'), findsOneWidget);
    expect(find.text('去公开文件库下载'), findsNothing);
    await tester.tap(find.text('从本站选'));
    await settle(tester);
    expect(tile('site-w1'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, '从本机添加'));
    await settle(tester);
    // 没登录时不问要不要存到云端
    expect(find.text('同时存到云端'), findsNothing);
    await until(tester, () => library().mine.isNotEmpty);
    await settle(tester);
    final added = library().mine.single;
    expect((added.name, added.video), ('海边', true));
    expect(tile(added.id), findsOneWidget);
    expect(find.text('1:05'), findsOneWidget);

    // 加了视频才出现视频壁纸的设置
    await tester.tap(find.widgetWithText(ChoiceChip, '15 帧'));
    await tester.tap(find.widgetWithText(ChoiceChip, '540p'));
    await tester.pump();
    expect((library().video.fps, library().video.height), (15, 540));
    await tester.tap(find.text('播放视频壁纸'));
    await tester.pump();
    expect(library().video.play, isFalse);
    expect(find.text('15 帧'), findsNothing);
    await close(tester);
  });

  testWidgets('还没有壁纸时可以去公开文件库找，先说明会用流量', (tester) async {
    var opened = 0;
    await show(tester, onPublicLibrary: () => opened++);
    await tester.tap(find.text('我的壁纸库').last);
    await settle(tester);
    expect(find.textContaining('下载会消耗流量和你的下载额度'), findsOneWidget);
    await tester.tap(find.text('去公开文件库下载'));
    expect(opened, 1);
    await close(tester);
  });

  testWidgets('添加时勾上存到云端，再分享出去', (tester) async {
    rig.facts['a.png'] = WallpaperFacts(1000, 2000, thumb: picture(90, 160));
    await show(tester, signedIn: true, picks: ['${rig.dir.path}/a.png']);
    await tester.runAsync(() async => rig.local('a.png'));
    await tester.tap(find.widgetWithText(FilledButton, '从本机添加'));
    await settle(tester);
    await tester.tap(find.text('同时存到云端'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await settle(tester);
    await until(tester, () => rig.cloud.calls.length == 2);
    await settle(tester);
    expect(rig.cloud.calls, ['upload a.jpg image', 'register f_1']);
    expect(find.text('「a」已存到云端'), findsOneWidget);
    // 加的是竖图，自动切到竖屏那一栏
    await tester.tap(tile(library().mine.single.id));
    await settle(tester);
    expect(find.text('已存到云端'), findsOneWidget);
    await tester.tap(find.text('分享'));
    await settle(tester);
    expect(find.text('链接一直有效，可以随时取消分享。'), findsOneWidget);
    expect(find.text('有效期'), findsNothing);
    await tester.tap(find.text('新建分类'));
    await settle(tester);
    await tester.enterText(find.widgetWithText(TextField, '新分类的名字'), '雪景');
    await tester.pump();
    await tester.tap(find.text('复制链接'));
    await settle(tester);
    expect(rig.cloud.calls.last, 'share w1');
    expect(find.text('新分类「雪景」等待审核'), findsOneWidget);
    await tester.tap(find.text('改分类'));
    await settle(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, '明日方舟').last);
    await settle(tester);
    await tester.tap(find.text('复制链接'));
    await settle(tester);
    expect(find.text('分类：明日方舟'), findsOneWidget);
    expect(find.text('新分类「雪景」等待审核'), findsNothing);
    expect(copied, contains('/c/'));
    expect(find.text('分享链接已复制，取消分享前一直有效'), findsOneWidget);

    // 正在分享的：再复制一次不用再说明，也能取消
    expect(find.text('已存到云端，正在分享'), findsOneWidget);
    expect(find.text('分享'), findsNothing);
    copied = null;
    await tester.tap(find.text('复制分享链接'));
    await settle(tester);
    expect(copied, contains('/c/'));
    await tester.tap(find.text('取消分享'));
    await settle(tester);
    expect(rig.cloud.calls.last, 'unshare w1');
    expect(find.text('已取消分享，链接失效了'), findsOneWidget);
    expect(find.text('已存到云端'), findsOneWidget);
    expect(find.text('分享'), findsOneWidget);
    expect(find.text('取消分享'), findsNothing);
    await close(tester);
  });

  testWidgets('没存到云端的，分享时先说明要占空间', (tester) async {
    await show(tester, signedIn: true, picks: ['${rig.dir.path}/a.png']);
    await tester.runAsync(() async => rig.local('a.png'));
    await tester.tap(find.widgetWithText(FilledButton, '从本机添加'));
    await settle(tester);
    await tester.tap(find.widgetWithText(FilledButton, '添加'));
    await settle(tester);
    await until(tester, () => library().mine.isNotEmpty);
    await settle(tester);
    expect(rig.cloud.calls, isEmpty);
    await tester.tap(tile(library().mine.single.id));
    await settle(tester);
    expect(find.text('只存在本机'), findsOneWidget);
    await tester.tap(find.text('分享'));
    await settle(tester);
    expect(find.textContaining('要先存到云端'), findsOneWidget);
    await tester.tap(find.text('存到云端并复制链接'));
    await settle(tester);
    expect(rig.cloud.calls, ['upload a.jpg image', 'register f_1', 'share w1']);
    expect(copied, contains('/c/'));
    await close(tester);
  });

  testWidgets('粘贴分享链接：先看一眼，点了才存；不是壁纸就说清楚', (tester) async {
    await show(tester, signedIn: true);
    Future<void> paste(String text) async {
      await tester.tap(find.text('打开分享'));
      await settle(tester);
      await tester.enterText(find.byType(TextField), text);
      await tester.tap(find.widgetWithText(FilledButton, '打开'));
      await settle(tester);
    }

    await paste('随便写的');
    expect(find.text('这不是 NekoPlayer 的分享链接'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await settle(tester);

    await paste('https://player.nekoh2o.top/c/Token1234567');
    expect(find.text('这个分享不是壁纸'), findsOneWidget);

    rig.cloud.sharedFile = const SharedCloudFile(
      'Token1234567',
      '朋友的壁纸.jpg',
      900,
      'image',
      wallpaper: CloudWallpaper(width: 1080, height: 1920, thumb: '/cloud/wallpapers/thumb/tall9.jpg'),
    );
    await paste('https://player.nekoh2o.top/c/Token1234567');
    expect(find.text('朋友的壁纸'), findsOneWidget);
    expect(rig.cloud.calls, isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, '存进壁纸库'));
    await settle(tester);
    expect(rig.cloud.calls, ['save Token1234567']);
    expect(tile('cloud-w9'), findsOneWidget);
    await tester.tap(tile('cloud-w9'));
    await settle(tester);
    expect(find.text('别人分享的，不占你的云存储空间'), findsOneWidget);
    expect(find.text('分享'), findsNothing);
    await close(tester);
  });

  testWidgets('在云存储里打开壁纸的分享，也能直接存进壁纸库', (tester) async {
    rig.cloud.sharedFile = const SharedCloudFile(
      'Token1234567',
      '朋友的壁纸.jpg',
      900,
      'image',
      wallpaper: CloudWallpaper(width: 1080, height: 1920),
    );
    await show(
      tester,
      signedIn: true,
      page: () => CloudFilesPage(accounts: rig.accounts, transfers: rig.transfers, sharedToken: 'Token1234567'),
    );
    await tester.tap(find.widgetWithText(FilledButton, '存进壁纸库'));
    await settle(tester);
    expect(rig.cloud.calls, contains('save Token1234567'));
    expect(library().mine.single.source, WallpaperSource.cloud);
    await close(tester);
  });

  testWidgets('删除前先问；没网时能重试', (tester) async {
    rig.offline = true;
    await show(tester, picks: ['${rig.dir.path}/a.png']);
    expect(find.text('没有加载出来'), findsOneWidget);
    rig.offline = false;
    await tester.tap(find.text('重试'));
    await settle(tester);
    expect(tile('site-w1'), findsOneWidget);

    await tester.runAsync(() async => rig.local('a.png'));
    await tester.tap(find.widgetWithText(FilledButton, '从本机添加'));
    await until(tester, () => library().mine.isNotEmpty);
    await settle(tester);
    await tester.tap(tile(library().mine.single.id));
    await settle(tester);
    await tester.tap(find.widgetWithText(TextButton, '删除'));
    await settle(tester);
    expect(find.textContaining('删了找不回来'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await settle(tester);
    expect(library().mine, isEmpty);
    await close(tester);
  });

  testWidgets('外观页能换一张、开关壁纸背景、进壁纸库', (tester) async {
    await show(tester, page: () => AppearancePage(controller: appearance), size: const Size(1100, 2200));
    expect(find.text('还没有壁纸，到壁纸库里选一张'), findsOneWidget);
    await tester.tap(find.text('随机换一张'));
    await settle(tester);
    expect((appearance.wallpaperEnabled, appearance.wallpaper != null), (true, true));
    await tester.tap(find.text('壁纸背景'));
    await tester.pump();
    expect(appearance.wallpaperEnabled, isFalse);
    await tester.tap(find.text('壁纸库'));
    await settle(tester);
    expect(find.byType(WallpaperPage), findsOneWidget);
    await close(tester);
  });

  testWidgets('窄窗口、大字号也放得下', (tester) async {
    rig.facts['a.mp4'] = WallpaperFacts(1920, 1080, duration: 9000, poster: picture(160, 90), thumb: picture(160, 90));
    await show(tester, signedIn: true, size: const Size(480, 760), textScale: 1.4);
    // 不能在 runAsync 里等它：它要靠外面推进才会往下走
    unawaited(library().importFile(rig.local('a.mp4').path));
    await until(tester, () => library().mine.isNotEmpty);
    await settle(tester);
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('我的壁纸库').last);
    await tester.tap(find.text('我的壁纸库').last);
    await settle(tester);
    await tester.ensureVisible(tile(library().mine.single.id));
    await tester.tap(tile(library().mine.single.id));
    await settle(tester);
    expect(tester.takeException(), isNull);
    await close(tester);
  });
}
