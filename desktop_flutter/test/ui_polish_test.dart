import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/account_store.dart';
import 'package:nekoplayer_desktop/ui/cloud_files_page.dart';
import 'package:nekoplayer_desktop/ui/widgets/horizontal_shelf.dart';

import 'cloud_fakes.dart';

double _opacityOf(WidgetTester tester, String tooltip) => tester
    .widget<AnimatedOpacity>(
      find.ancestor(
        of: find.byTooltip(tooltip),
        matching: find.byType(AnimatedOpacity),
      ),
    )
    .opacity;

void main() {
  testWidgets('横排在鼠标移上去时出现翻页箭头，并按屏翻页', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: HorizontalShelf(
                height: 120,
                itemCount: 30,
                itemBuilder: (context, index) =>
                    SizedBox(width: 100, child: Text('卡片 $index')),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // 没悬停时两侧箭头都不显示
    expect(_opacityOf(tester, '向左滚动'), 0);
    expect(_opacityOf(tester, '向右滚动'), 0);

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(tester.getCenter(find.byType(HorizontalShelf)));
    await tester.pumpAndSettle();

    // 在最左端：只能往右翻
    expect(_opacityOf(tester, '向左滚动'), 0);
    expect(_opacityOf(tester, '向右滚动'), 1);

    await tester.tap(find.byTooltip('向右滚动'));
    await tester.pumpAndSettle();

    final list = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(list.position.pixels, closeTo(400 * 0.8, 0.5));
    expect(_opacityOf(tester, '向左滚动'), 1);

    // 鼠标移开后箭头隐藏
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(_opacityOf(tester, '向左滚动'), 0);
    expect(_opacityOf(tester, '向右滚动'), 0);
  });

  testWidgets('云存储未登录时，自己的页面只给登录入口，不显示额度和上传', (tester) async {
    var loginTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: CloudFilesPage(
          accounts: AccountStore(),
          transfers: fakeTransfers(FakeCloudClient()),
          onLogin: () => loginTaps++,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(Tab, '文件'));
    await tester.pumpAndSettle();

    expect(find.text('登录后使用云存储'), findsOneWidget);
    expect(find.text('上传文件'), findsNothing);
    expect(find.textContaining('∞'), findsNothing);
    final upload = tester.widget<IconButton>(
      find.ancestor(
        of: find.byIcon(Icons.cloud_upload_outlined),
        matching: find.byType(IconButton),
      ),
    );
    expect(upload.onPressed, isNull);

    await tester.tap(find.text('登录 NekoPlayer 账号'));
    expect(loginTaps, 1);
  });

  testWidgets('从视频页打开的云存储没有登录回调时提示去设置里登录', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: CloudFilesPage(
          accounts: AccountStore(),
          transfers: fakeTransfers(FakeCloudClient()),
        ),
      ),
    );
    await tester.pumpAndSettle();
    // 先停在公开文件库，同样说清楚去哪登录
    expect(find.textContaining('设置 → 账号与同步'), findsOneWidget);
    await tester.tap(find.widgetWithText(Tab, '文件'));
    await tester.pumpAndSettle();
    expect(find.text('登录后使用云存储'), findsOneWidget);
    expect(find.textContaining('设置 → 账号与同步'), findsOneWidget);
    expect(find.text('登录 NekoPlayer 账号'), findsNothing);
  });
}
