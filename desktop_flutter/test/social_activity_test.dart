import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/social.dart';
import 'package:nekoplayer_desktop/domain/social_listening.dart';
import 'package:nekoplayer_desktop/site_controller.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/social/publish_playlist_dialog.dart';
import 'package:nekoplayer_desktop/ui/social/social_page.dart';
import 'package:nekoplayer_desktop/ui/social/social_profile.dart';
import 'package:nekoplayer_desktop/ui/social/song_share_dialog.dart';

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
  });

  test('旧服务器只有「听歌」「动态」两项，拆开以后各自照它的来', () {
    final old = SocialPreferences.fromJson({'dmPolicy': 'following', 'listening': 'none', 'activity': 'everyone'});
    expect(old.dmPolicy, 'following');
    expect({for (final scope in socialScopes) scope: old.of(scope)}, {
      'listening': 'none',
      'history': 'none',
      'favorites': 'everyone',
      'comments': 'everyone',
      'playlists': 'mutual',
    });
    expect(SocialPreferences.fromJson({'listening': 'friends'}).of('listening'), 'mutual', reason: '不认识的值按默认');
  });

  late SocialRig rig;

  Future<void> openPage(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    rig = await SocialRig.create();
    final site = SiteController(accounts: rig.accounts, player: rig.player, client: rig.site.client)
      ..user = {'id': 'me', 'nickname': '我'};
    rig.social.start('me');
    await tester.pumpWidget(
      MaterialApp(
        theme: nekoTheme(),
        home: Scaffold(
          body: SocialPage(site: site, social: rig.social, player: rig.player, onLogin: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  BuildContext page(WidgetTester tester) => tester.element(find.byType(SocialPage));

  Future<void> closePage(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    rig.dispose();
  }

  testWidgets('动态里有正在听、收藏、评论、公开的歌单和分享', (tester) async {
    await openPage(tester);
    await tester.tap(find.text('关注动态'));
    await tester.pumpAndSettle();
    expect(find.text('正在听'), findsOneWidget);
    expect(find.text('一起听'), findsOneWidget);
    expect(find.text('阿橘 评论了'), findsOneWidget);
    expect(find.text('高中每天放学都在听，现在听还是会想起那个夏天'), findsOneWidget);
    expect(find.text('小鱼干 收藏了'), findsOneWidget);
    expect(find.text('小鱼干 公开了歌单'), findsOneWidget);
    expect(find.text('七里香'), findsOneWidget);
    expect(rig.site.paths, containsAll(['/social/feed', '/social/listening']));
    await tester.tap(find.text('夏夜'));
    await tester.pumpAndSettle();
    expect(find.text('播放全部'), findsOneWidget);
    await closePage(tester);
  });

  testWidgets('动态读不出来时说原因，可以重试', (tester) async {
    await openPage(tester);
    rig.social
      ..feed = const []
      ..listening = const [];
    rig.site.failing = '/social/';
    await tester.tap(find.text('关注动态'));
    await tester.pumpAndSettle();
    expect(find.text('服务器出了点问题'), findsOneWidget);
    rig.site.failing = null;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('七里香'), findsOneWidget);
    await closePage(tester);
  });

  testWidgets('主页、粉丝、粉丝的主页、歌单一层层打开，能一层层返回', (tester) async {
    await openPage(tester);
    rig.site.followers.addAll([
      for (var i = 0; i < 45; i++) {...socialPeer('f$i', '粉丝 $i'), 'isFollowing': false},
    ]);
    showSocialProfile(page(tester), rig.social, 'u1');
    await tester.pumpAndSettle();
    expect(find.text('@useru1 · 互相关注'), findsOneWidget);
    expect(find.text('最近在听'), findsOneWidget);
    expect(find.text('隐私设置'), findsNothing, reason: '别人的主页没有隐私设置');

    await tester.tap(find.text('12 粉丝'));
    await tester.pumpAndSettle();
    expect(find.text('小鱼干 的粉丝'), findsOneWidget);
    expect(find.text('粉丝 0'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, '关注').first);
    await tester.pumpAndSettle();
    expect(rig.site.following, contains('f0'));
    expect(find.widgetWithText(OutlinedButton, '已关注'), findsOneWidget);

    await tester.scrollUntilVisible(find.text('粉丝 44'), 400, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    expect(rig.site.sent('GET', '/social/users/u1/followers').map((r) => r.uri.queryParameters['offset']), ['0', '30']);

    await tester.tap(find.text('粉丝 44'));
    await tester.pumpAndSettle();
    expect(find.text('@userf44 · 关注了你'), findsOneWidget);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.text('粉丝 44'), findsOneWidget, reason: '还停在原来的位置');
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('夏夜'));
    await tester.tap(find.text('夏夜'));
    await tester.pumpAndSettle();
    expect(find.text('晴天'), findsOneWidget);
    await tester.tap(find.text('存到我的歌单'));
    await tester.pumpAndSettle();
    final saved = rig.player.playlists.single;
    expect(saved.name, '夏夜');
    expect(rig.player.playlistTracks(saved).map((track) => track.title), ['夜曲', '晴天']);
    await tester.tap(find.text('晴天'));
    await tester.pumpAndSettle();
    expect(rig.player.current?.title, '晴天');

    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.text('公开歌单'), findsNothing, reason: '关闭是关掉整个窗口');
    await closePage(tester);
  });

  testWidgets('自己公开的歌单：本机已经没有了，也能在这里取消公开', (tester) async {
    await openPage(tester);
    rig.site.answer = (request) => request.uri.path == '/social/playlists/mine-id'
        ? {
            'playlist': {...rig.site.playlist(songs: true), 'id': 'mine-id', 'owned': true, 'localId': 'gone'},
          }
        : null;
    showSocialPlaylist(page(tester), rig.social, 'mine-id');
    await tester.pumpAndSettle();
    expect(find.text('存到我的歌单'), findsNothing);
    await tester.tap(find.text('取消公开'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('保持公开'));
    await tester.pumpAndSettle();
    expect(rig.site.sent('DELETE', '/social/playlists/mine/gone'), isEmpty);

    await tester.tap(find.text('取消公开'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, '取消公开'));
    await tester.pumpAndSettle();
    expect(rig.site.sent('DELETE', '/social/playlists/mine/gone'), hasLength(1));
    expect(find.byType(Dialog), findsNothing);
    await closePage(tester);
  });

  testWidgets('主页读不出来可以重试；从主页发私信会打开聊天', (tester) async {
    await openPage(tester);
    rig.site.failing = '/social/users/';
    showSocialProfile(page(tester), rig.social, 'u1');
    await tester.pumpAndSettle();
    expect(find.text('服务器出了点问题'), findsOneWidget);
    rig.site.failing = null;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    rig.site.answer = (request) => request.uri.path == '/social/conversations/with/u1'
        ? {'conversation': rig.site.conversation('c1', 'u1', '小鱼干')}
        : null;
    await tester.tap(find.text('私信'));
    await tester.pumpAndSettle();
    expect(rig.social.active?.id, 'c1');
    expect(find.text('输入消息…'), findsOneWidget);
    await closePage(tester);
  });

  testWidgets('自己的隐私设置：六项分开，读到以后才能改，只交改的那项', (tester) async {
    await openPage(tester);
    rig.site
      ..self = true
      ..failing = '/social/preferences';
    showSocialProfile(page(tester), rig.social, 'me');
    await tester.pumpAndSettle();
    await tester.tap(find.text('隐私设置'));
    await tester.pumpAndSettle();
    expect(find.byType(ChoiceChip).hitTestable(), findsNothing);
    rig.site.failing = null;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    for (final title in ['私信接收范围', '正在听', '听歌记录', '收藏动态', '评论动态', '公开歌单']) {
      await tester.scrollUntilVisible(find.text(title), 100, scrollable: find.byType(Scrollable).last);
    }
    await tester.tap(find.widgetWithText(ChoiceChip, '所有人').last);
    await tester.pumpAndSettle();
    expect(rig.site.sent('PUT', '/social/preferences').single.body, {'playlists': 'everyone'});
    expect(rig.snacks, ['隐私设置已保存']);
    await closePage(tester);
  });

  testWidgets('公开歌单：先问清现状，写简介、选范围，公开后能取消', (tester) async {
    await openPage(tester);
    final id = rig.player.createPlaylist(
      '夏夜',
      songs: [socialTrack('1', '夜曲', '周杰伦'), const Track(path: '/music/本地.mp3', title: '本地', artist: '')],
    )!;
    LocalPlaylist mine() => rig.player.playlists.firstWhere((item) => item.id == id);
    showPublishPlaylistDialog(page(tester), social: rig.social, playlist: mine());
    await tester.pumpAndSettle();
    expect(find.text('只包含其中 1 首在线歌曲，另外 1 首不会公开。'), findsOneWidget);
    await tester.enterText(find.byType(TextField).last, '晚风');
    await tester.tap(find.widgetWithText(FilledButton, '公开'));
    await tester.pumpAndSettle();
    expect(rig.snacks, ['歌单已公开']);
    expect(rig.site.published[id]!['description'], '晚风');

    showPublishPlaylistDialog(page(tester), social: rig.social, playlist: mine());
    await tester.pumpAndSettle();
    expect(find.text('晚风'), findsOneWidget);
    await tester.tap(find.text('取消公开'));
    await tester.pumpAndSettle();
    expect(rig.site.published, isEmpty);
    await closePage(tester);
  });

  testWidgets('分享窗口：没登录时说原因；生成后给出链接', (tester) async {
    await openPage(tester);
    rig.site.failing = '/social/shares';
    rig.site.failure = '请先登录 NekoPlayer 账号。';
    showSongShareDialog(
      page(tester),
      social: rig.social,
      track: socialTrack('1', '夜曲', '周杰伦'),
      isCurrent: false,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('生成分享链接'));
    await tester.pumpAndSettle();
    expect(find.text('请先登录 NekoPlayer 账号。'), findsOneWidget);
    rig.site
      ..failing = null
      ..answer = (request) => request.uri.path == '/social/shares'
          ? {
              'share': {'token': 't9', 'url': 'https://player.nekoh2o.top/s/t9'},
            }
          : null;
    await tester.tap(find.text('生成分享链接'));
    await tester.pumpAndSettle();
    expect(find.text('https://player.nekoh2o.top/s/t9'), findsOneWidget);
    expect(find.text('请先登录 NekoPlayer 账号。'), findsNothing);
    await closePage(tester);
  });
}
