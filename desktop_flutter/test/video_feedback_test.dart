import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/toast.dart';
import 'package:nekoplayer_desktop/ui/video/video_feedback.dart';
import 'package:nekoplayer_desktop/ui/video/video_login_dialog.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'video_fakes.dart';

void main() {
  late FakeBiliClient client;
  late BuildContext page;
  final content = GlobalKey<NavigatorState>();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  /// 和外壳一样：内容区有自己的导航，提示显示在最外层。
  Future<void> open(WidgetTester tester, {bool observe = true}) async {
    client = FakeBiliClient();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Navigator(
            key: content,
            observers: [if (observe) ActionToastObserver()],
            onGenerateRoute: (_) => MaterialPageRoute<void>(builder: (_) => const Text('首页')),
          ),
        ),
      ),
    );
    content.currentState!.push(
      MaterialPageRoute<void>(
        builder: (context) {
          page = context;
          return const Text('播放页');
        },
      ),
    );
    await tester.pumpAndSettle();
  }

  void fail(int code) => showBiliActionError(page, client, '点赞', BiliException('', code));

  testWidgets('没登录时点赞：提示几秒后自己收起', (tester) async {
    await open(tester);
    fail(-101);
    await tester.pumpAndSettle();
    expect(find.text('点赞失败，请先登录 B 站账号'), findsOneWidget);
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('换了页面，登录提示跟着收起；普通提示不受影响', (tester) async {
    await open(tester);
    fail(-101);
    await tester.pumpAndSettle();
    content.currentState!.pop();
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
    expect(find.text('首页'), findsOneWidget);

    await open(tester);
    showVideoToast(page, '已复制');
    content.currentState!.pop();
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    expect(find.text('已复制'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  });

  testWidgets('换页的同时整个界面关掉，不再去收提示', (tester) async {
    await open(tester);
    fail(-101);
    await tester.pumpAndSettle();
    content.currentState!.pop();
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 换页的同时弹出新提示：收掉的是旧的，新的留着
    await open(tester);
    fail(-101);
    await tester.pumpAndSettle();
    content.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Text('另一页')));
    fail(-101);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('弹出提示的页面已经关了，点「登录」照样打开登录窗口', (tester) async {
    await open(tester, observe: false);
    fail(-101);
    await tester.pumpAndSettle();
    content.currentState!.pop();
    await tester.pumpAndSettle();
    expect(page.mounted, isFalse);
    await tester.tap(find.text('登录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(BiliLoginDialog), findsOneWidget);
    expect(tester.takeException(), isNull);
    Navigator.of(tester.element(find.byType(BiliLoginDialog))).pop();
    await tester.pumpAndSettle();
  });

  testWidgets('连着点几次只留最后一条', (tester) async {
    await open(tester);
    fail(-101);
    fail(-101);
    fail(-1);
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(find.text('登录'), findsNothing);
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsNothing);
  });
}
