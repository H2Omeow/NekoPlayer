import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/account_store.dart';
import 'package:nekoplayer_desktop/domain/social.dart';
import 'package:nekoplayer_desktop/domain/social_listening.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/site_controller.dart';
import 'package:nekoplayer_desktop/social_controller.dart';
import 'package:nekoplayer_desktop/ui/social/social_page.dart';

import 'fakes.dart';
import 'social_fakes.dart';

void main() {
  test('listening is reported on a new song, as a heartbeat, and stopped after a real pause', () {
    final reporter = SocialListeningReporter();
    final start = DateTime(2026, 12, 19, 20);
    DateTime at(int seconds) => start.add(Duration(seconds: seconds));
    expect(reporter.update(at(0), 'a', true), 'report');
    expect(reporter.update(at(30), 'a', true), isNull);
    expect(reporter.update(at(90), 'a', true), 'report');
    expect(reporter.update(at(91), 'b', true), 'report', reason: '换歌马上报');
    expect(reporter.update(at(92), 'b', false), isNull, reason: '短暂停顿不算');
    expect(reporter.update(at(100), 'b', true), isNull);
    expect(reporter.update(at(101), null, false), isNull);
    expect(reporter.update(at(140), null, false), 'stop');
    expect(reporter.update(at(300), null, false), isNull, reason: '只说一次');
  });

  test('old servers still give a timeline, and live position never passes the end', () {
    final item = SocialFeedItem.ofShare(SocialShare(token: 't', createdAt: 5));
    expect(item.type, 'share');
    const entry = SocialListening(positionMs: 1000, durationMs: 2000, updatedAt: 100);
    expect(entry.positionAt(600), const Duration(milliseconds: 1500));
    expect(entry.positionAt(9000), const Duration(milliseconds: 2000));
    expect(
      SocialPreferences.fromJson({'listening': 'friends'}).listening,
      'mutual',
      reason: '不认识的值按默认',
    );
  });

  Future<(SocialController, SiteController, FakeSocialSite, PlayerController)> setup(
    WidgetTester tester,
  ) async {
    final site = FakeSocialSite();
    final accounts = AccountStore(storage: MemorySocialCredentials());
    final player = PlayerController(engine: FakeEngine(), store: MemoryStore());
    await accounts.initialize();
    await accounts.update(siteToken: 'site-token-valid-123');
    await player.initialize();
    final siteController = SiteController(accounts: accounts, player: player, client: site.client)
      ..user = {'id': 'me', 'nickname': '我'};
    final social = SocialController(accounts: accounts, client: site.client, player: player);
    return (social, siteController, site, player);
  }

  testWidgets('feed shows who is listening, favorites and comments; profile shows history', (tester) async {
    final (social, siteController, site, player) = await setup(tester);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SocialPage(site: siteController, social: social, player: player, onLogin: () {}),
        ),
      ),
    );
    await tester.tap(find.text('关注动态'));
    await tester.pumpAndSettle();
    expect(find.text('正在听'), findsOneWidget);
    expect(find.text('一起听'), findsOneWidget);
    expect(find.text('阿橘 评论了'), findsOneWidget);
    expect(find.text('高中每天放学都在听，现在听还是会想起那个夏天'), findsOneWidget);
    expect(find.text('小鱼干 收藏了'), findsOneWidget);
    expect(find.text('七里香'), findsOneWidget);
    expect(site.requests.map((r) => r.uri.path), containsAll(['/social/feed', '/social/listening']));

    await social.loadProfile('u1');
    showSocialProfileDialog(tester.element(find.byType(SocialPage)), social);
    await tester.pumpAndSettle();
    expect(find.text('@useru1 · 互相关注'), findsOneWidget);
    expect(find.text('最近在听'), findsOneWidget);
    expect(find.text('听得最多'), findsOneWidget);
    expect(find.text('周杰伦 · 27 次'), findsOneWidget);
    expect(find.text('隐私'), findsNothing, reason: '别人的主页没有隐私设置');
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });

  testWidgets('own profile changes who can see the listening history', (tester) async {
    final (social, siteController, site, player) = await setup(tester);
    site.self = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SocialPage(site: siteController, social: social, player: player, onLogin: () {}),
        ),
      ),
    );
    await social.loadProfile('me');
    showSocialProfileDialog(tester.element(find.byType(SocialPage)), social);
    await tester.pumpAndSettle();
    expect(find.text('正在听和听歌记录给谁看'), findsOneWidget);
    final everyone = find.widgetWithText(ChoiceChip, '所有人');
    // 私信、听歌记录、动态各一组
    expect(everyone, findsNWidgets(3));
    await tester.ensureVisible(everyone.at(1));
    await tester.tap(everyone.at(1));
    await tester.pumpAndSettle();
    final put = site.requests.lastWhere((r) => r.method == 'PUT');
    expect(put.body, {'dmPolicy': 'everyone', 'listening': 'everyone', 'activity': 'mutual'});
    expect(social.preferences.listening, 'everyone');
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  });
}
