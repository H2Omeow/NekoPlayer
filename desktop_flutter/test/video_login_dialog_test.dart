import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/video/video_login_dialog.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'video_fakes.dart';

/// 只认 SESSDATA=good，别的都当成过期。
class _StrictClient extends FakeBiliClient {
  @override
  Future<void> refreshAccount() async {
    if (session.cookieValue('SESSDATA') != 'good') await session.logout();
  }
}

void main() {
  testWidgets('导入的 Cookie 不能用时，原来的登录还在', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final client = _StrictClient();
    final session = client.session;
    addTearDown(session.logout);
    await session.importCookie('SESSDATA=good; DedeUserID=42');
    await session.saveAccount(const BiliAccount(mid: 42, name: '小猫', isLogin: true));

    await tester.pumpWidget(MaterialApp(theme: nekoTheme(), home: Scaffold(body: BiliLoginDialog(client: client))));
    await tester.pump();
    await tester.enterText(find.byType(TextField), 'SESSDATA=expired');
    await tester.ensureVisible(find.text('导入 Cookie'));
    await tester.tap(find.text('导入 Cookie'));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.textContaining('Cookie 无效或已过期'), findsOneWidget);
    expect((session.account.name, session.account.isLogin), ('小猫', true));
    expect(session.cookieValue('SESSDATA'), 'good');
    await tester.pumpWidget(const SizedBox());
  });
}
