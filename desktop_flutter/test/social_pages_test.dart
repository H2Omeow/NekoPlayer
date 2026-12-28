import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/site_controller.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/social/social_chat.dart';
import 'package:nekoplayer_desktop/ui/social/social_images.dart';
import 'package:nekoplayer_desktop/ui/social/social_page.dart';
import 'package:nekoplayer_desktop/ui/social/social_profile.dart';

import 'community_fakes.dart';
import 'social_fakes.dart';

/// 溢出会让测试失败，所以每个界面在窄窗口和最小的窗口里各走一遍。
final _sizes = ValueVariant({const Size(800, 640), const Size(360, 480)});

void main() {
  late SocialRig rig;
  late FakeCommunity fake;

  Future<void> open(WidgetTester tester, {Size? size, void Function()? before}) async {
    tester.view.physicalSize = size ?? _sizes.currentValue!;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    rig = await SocialRig.create();
    fake = FakeCommunity(rig.site);
    before?.call();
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

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    rig.dispose();
  }

  Future<void> openTab(WidgetTester tester, String name) async {
    final tab = find.widgetWithText(ChoiceChip, name);
    await tester.ensureVisible(tab);
    await tester.tap(tab);
    await tester.pumpAndSettle();
  }

  testWidgets('动态卡片：图片、点赞、菜单', (tester) async {
    await open(
      tester,
      before: () => fake.feed.insert(0, {
        ...fake.post('t0', '很长的一段话，' * 60, images: 5),
        'song': socialSong('1', '名字特别特别特别特别特别长的一首歌', '很多很多很多位歌手'),
        'audience': 'mutual',
      }),
    );
    await openTab(tester, '动态');
    expect(find.byType(SocialImages), findsOneWidget);
    expect(find.textContaining('互相关注'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('今天的云很好看'), 120, scrollable: find.byType(Scrollable).last);
    await tester.ensureVisible(find.byIcon(Icons.thumb_up_outlined).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.thumb_up_outlined).last);
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.thumb_up_rounded), findsOneWidget);
    expect(find.descendant(of: find.byType(Card), matching: find.text('3')), findsOneWidget);
    await close(tester);
  }, variant: _sizes);

  testWidgets('自己的动态能删，要先确认；别人的能举报', (tester) async {
    await open(tester, size: const Size(800, 900));
    await openTab(tester, '动态');
    await tester.tapAt(tester.getCenter(find.text('我写的')), buttons: kSecondaryButton);
    await tester.pumpAndSettle();
    expect(find.text('举报'), findsNothing);
    await tester.tap(find.text('删除'));
    await tester.pumpAndSettle();
    expect(rig.site.sent('DELETE', '/social/posts/t2'), isEmpty);
    await tester.tap(find.widgetWithText(FilledButton, '删除'));
    await tester.pumpAndSettle();
    expect(rig.site.sent('DELETE', '/social/posts/t2'), hasLength(1));
    expect(find.text('我写的'), findsNothing);

    await tester.tap(find.byTooltip('更多'));
    await tester.pumpAndSettle();
    expect(find.text('删除'), findsNothing);
    await tester.tap(find.text('举报'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('广告或刷屏'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('提交'));
    await tester.pumpAndSettle();
    expect(rig.site.sent('POST', '/social/reports').single.body, {'target': 't1', 'reason': 'spam'});
    await close(tester);
  });

  testWidgets('详情：回复某一条，回车发送', (tester) async {
    await open(tester);
    await openTab(tester, '动态');
    await tester.tap(find.text('今天的云很好看'));
    await tester.pumpAndSettle();
    expect(find.text('动态详情'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('在哪拍的'),
      80,
      scrollable: find.descendant(of: find.byType(Dialog), matching: find.byType(Scrollable)).first,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('在哪拍的'));
    await tester.pumpAndSettle();
    expect(find.text('回复 阿橘'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '楼顶');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final body = rig.site.sent('POST', '/social/items/t1/replies').single.body!;
    expect((body['text'], body['replyTo']), ('楼顶', '1'));
    expect(find.text('回复 阿橘'), findsNothing);
    expect(find.text('楼顶'), findsOneWidget);
    await close(tester);
  }, variant: _sizes);

  testWidgets('发动态：关掉再打开内容还在，Ctrl+回车发布', (tester) async {
    await open(tester);
    await openTab(tester, '动态');
    await tester.tap(find.text('发动态'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '你好');
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tap(find.text('发动态'));
    await tester.pumpAndSettle();
    expect(find.text('你好'), findsOneWidget);

    rig.site.failing = '/social/posts';
    // 点过别的地方，快捷键照样管用
    final audience = find.widgetWithText(ChoiceChip, '互相关注');
    await tester.ensureVisible(audience);
    await tester.tap(audience, kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.text('服务器出了点问题'), findsOneWidget);
    rig.site.failing = null;
    await tester.tap(find.widgetWithText(FilledButton, '发布'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(rig.site.sent('POST', '/social/posts').map((request) => request.body!['text']), ['你好', '你好']);
    expect(find.text('你好'), findsOneWidget, reason: '发完就在最上面');
    await close(tester);
  }, variant: _sizes);

  testWidgets('通知：铃铛带数字，打开后清零，点开是那条动态', (tester) async {
    await open(tester);
    expect(find.descendant(of: find.byType(Badge), matching: find.text('3')), findsOneWidget);
    await tester.tap(find.byIcon(Icons.notifications_none_rounded));
    await tester.pumpAndSettle();
    expect(find.text('小鱼干 赞了你的动态'), findsOneWidget);
    expect(find.text('你被禁言了，现在不能发内容', skipOffstage: false), findsOneWidget);
    expect(rig.social.badge, 0);
    await tester.tap(find.text('小鱼干 赞了你的动态'));
    await tester.pumpAndSettle();
    expect(find.text('动态详情'), findsOneWidget);
    await close(tester);
  }, variant: _sizes);

  testWidgets('小窗口按 Esc 先退一层，再关掉', (tester) async {
    await open(tester);
    await tester.tap(find.byIcon(Icons.notifications_none_rounded));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('赞了你的动态').first);
    await tester.pumpAndSettle();
    expect(find.text('动态详情'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('动态详情'), findsNothing);
    expect(find.byType(Dialog), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    await close(tester);
  }, variant: _sizes);

  testWidgets('发现：三块内容，搜索时让开，清空后回来', (tester) async {
    await open(tester);
    await openTab(tester, '发现');
    expect(find.text('大家最近在听'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('最近在听 晴天'),
      100,
      scrollable: find.descendant(of: find.byType(ListView), matching: find.byType(Scrollable)).first,
    );
    expect(find.text('小黑'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '没有的人');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('没有找到用户'), findsOneWidget);
    await tester.tap(find.byTooltip('清空'));
    await tester.pumpAndSettle();
    expect(find.text('大家最近在听'), findsOneWidget);
    await close(tester);
  }, variant: _sizes);

  testWidgets('发现都空时说一句，读不出来能重试', (tester) async {
    await open(tester, before: () => rig.site.failing = '/social/discover');
    await openTab(tester, '发现');
    expect(find.text('服务器出了点问题'), findsOneWidget);
    rig.site.failing = null;
    fake.override = (request) => request.uri.path == '/social/discover' ? {'songs': <Object>[]} : null;
    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.text('这里还没有内容'), findsOneWidget);
    await close(tester);
  }, variant: _sizes);

  testWidgets('聊天：图片、歌单、引用；引用后回车发送', (tester) async {
    await open(
      tester,
      before: () {
        rig.site.conversations.add(rig.site.conversation('c1', 'u1', '小鱼干'));
        rig.site.messages['c1'] = [
          rig.site.message('c1', 1, '最早的一条'),
          for (var i = 2; i < 40; i++) rig.site.message('c1', i, '第 $i 条'),
          {
            ...rig.site.message('c1', 40, '[图片]'),
            'attachment': {
              'type': 'images',
              'caption': '看这个',
              'images': [FakeCommunity.picture('a'), FakeCommunity.picture('b')],
            },
          },
          {
            ...rig.site.message('c1', 41, '[歌单]', owned: true),
            'attachment': {'type': 'playlist', 'caption': '', 'playlist': rig.site.playlist()},
          },
          {
            ...rig.site.message('c1', 42, '回你'),
            'quote': {'id': 'm1', 'name': '我', 'kind': 'text', 'text': '最早的一条', 'deleted': false},
          },
        ];
      },
    );
    await tester.tap(find.text('小鱼干'));
    await tester.pumpAndSettle();
    expect(find.text('回你'), findsOneWidget);
    final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await gesture.addPointer(location: tester.getCenter(find.text('回你')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.ancestor(of: find.text('回你'), matching: find.byType(MessageBubble)),
        matching: find.byTooltip('更多'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('撤回'), findsNothing);
    await tester.tap(find.text('引用'));
    await tester.pumpAndSettle();
    expect(find.text('引用 小鱼干'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '好');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    final body = rig.site.sent('POST', '/social/messages').single.body!;
    expect((body['body'], body['replyTo']), ('好', 'm42'));
    expect(find.text('引用 小鱼干'), findsNothing);

    // 点引用滚到最早那条
    await tester.tap(find.text('最早的一条'));
    await tester.pumpAndSettle();
    expect(find.text('第 2 条'), findsOneWidget);
    await tester.pump(const Duration(seconds: 2));
    await gesture.removePointer();
    await close(tester);
  }, variant: _sizes);

  testWidgets('收到的歌单能打开，发出的那份不会出现「取消公开」', (tester) async {
    await open(tester);
    showMessagePlaylist(tester.element(find.byType(SocialPage)), rig.social, 'm41');
    await tester.pumpAndSettle();
    expect(find.text('播放全部'), findsOneWidget);
    expect(find.text('取消公开'), findsNothing);
    expect(rig.site.paths, contains('/social/messages/m41/playlist'));
    await close(tester);
  }, variant: _sizes);

  testWidgets('从自己的歌单里选一个发出去', (tester) async {
    await open(
      tester,
      before: () => rig.site.conversations.add(rig.site.conversation('c1', 'u1', '小鱼干')),
    );
    rig.player.createPlaylist('通勤', songs: [socialTrack('1', '夜曲', '周杰伦')]);
    rig.player.createPlaylist('本机的', songs: [const Track(path: '/music/a.mp3', title: 'a', artist: '')]);
    await tester.tap(find.text('小鱼干'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('发图片、歌单或歌曲'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('发歌单'));
    await tester.pumpAndSettle();
    expect(find.text('没有别人能放的歌'), findsOneWidget);
    await tester.tap(find.text('通勤'));
    await tester.pumpAndSettle();
    expect(rig.site.sent('POST', '/social/messages/playlist'), hasLength(1));
    expect(find.text('通勤'), findsOneWidget);
    await close(tester);
  }, variant: _sizes);

  testWidgets('主页有动态，菜单里能举报；自己的设置里能关掉推荐', (tester) async {
    await open(tester);
    fake.override = (request) => request.uri.path == '/social/users/u1'
        ? {
            'profile': {
              ...socialPeer('u1', '小鱼干'),
              'posts': [fake.post('t5', '主页上的动态', images: 1)],
            },
          }
        : null;
    showSocialProfile(tester.element(find.byType(SocialPage)), rig.social, 'u1');
    await tester.pumpAndSettle();
    final list = find.descendant(of: find.byType(Dialog), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.text('主页上的动态'), 100, scrollable: list);
    await tester.scrollUntilVisible(find.text('拉黑'), -100, scrollable: list);
    await tester.pumpAndSettle();
    await tester.tap(find.descendant(of: find.byType(Wrap), matching: find.byTooltip('更多')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('举报'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('骂人或骚扰'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('提交'));
    await tester.tap(find.text('提交'));
    await tester.pumpAndSettle();
    expect(rig.site.sent('POST', '/social/reports').single.body!['target'], 'uu1');
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();

    rig.site
      ..self = true
      ..prefs = {...rig.site.prefs, 'discoverable': true};
    showSocialProfile(tester.element(find.byType(SocialPage)), rig.social, 'me');
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('隐私设置'),
      60,
      scrollable: find.descendant(of: find.byType(Dialog), matching: find.byType(Scrollable)).first,
    );
    await tester.tap(find.text('隐私设置'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.byType(Switch), 100, scrollable: find.byType(Scrollable).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(rig.site.sent('PUT', '/social/preferences').single.body, {'discoverable': false});
    await close(tester);
  }, variant: _sizes);
}
