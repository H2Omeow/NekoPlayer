import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/social.dart';
import 'package:nekoplayer_desktop/ui/social/social_profile.dart';
import 'package:nekoplayer_desktop/ui/social/social_widgets.dart';

import 'social_fakes.dart';

void main() {
  late SocialRig rig;

  Future<void> start(WidgetTester tester) async {
    rig.social.start('me');
    await tester.pump();
  }

  Future<void> openMine(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    rig.site.self = true;
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    showSocialProfile(tester.element(find.byType(Scaffold)), rig.social, 'me');
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    rig.dispose();
  }

  testWidgets('登录后启动时问一次；刚送到的只说一次', (tester) async {
    rig = await SocialRig.create();
    var gift = true;
    rig.site.prefs = {
      ...rig.site.prefs,
      'frame': 'newyear2027',
      'frames': ['newyear2027'],
    };
    rig.site.answer = (request) {
      if (request.uri.path != '/social/preferences' || !gift) return null;
      gift = false;
      return {'preferences': rig.site.prefs, 'frameNew': 'newyear2027'};
    };
    await start(tester);
    expect(rig.site.sent('GET', '/social/preferences'), hasLength(1));
    expect(rig.social.frame, 'newyear2027');
    expect(rig.social.frames, ['newyear2027']);
    expect(rig.social.newFrame, 'newyear2027');

    rig.social.newFrame = null;
    await rig.social.loadPreferences();
    expect(rig.social.newFrame, isNull);

    rig.social.stop();
    expect(rig.social.frame, '');
    expect(rig.social.frames, isEmpty);
    rig.dispose();
  });

  testWidgets('老服务器没有头像框，主页上不出现选择', (tester) async {
    rig = await SocialRig.create();
    await start(tester);
    expect(rig.social.frame, '');
    expect(rig.social.frames, isEmpty);
    expect(rig.social.newFrame, isNull);
    await openMine(tester);
    expect(find.text('隐私设置'), findsOneWidget);
    expect(find.text('头像框'), findsNothing);
    await close(tester);
  });

  testWidgets('在我的主页里换和摘', (tester) async {
    rig = await SocialRig.create();
    rig.site.prefs = {
      ...rig.site.prefs,
      'frame': 'newyear2027',
      'frames': ['newyear2027', 'spring2099'],
    };
    await start(tester);
    await openMine(tester);
    String worn() => tester.widget<AvatarFrame>(find.byType(AvatarFrame).first).frame;
    expect(worn(), 'newyear2027');

    await tester.tap(find.text('头像框'));
    await tester.pumpAndSettle();
    expect(find.text('2027 元旦'), findsOneWidget);
    expect(find.textContaining('spring'), findsNothing, reason: '不认识的不拿出来选');
    await tester.tap(find.text('不戴'));
    await tester.pumpAndSettle();
    expect(rig.site.sent('PUT', '/social/preferences').single.body, {'frame': ''});
    expect(rig.snacks, ['头像框已摘下']);

    // 没换成就还是原来的
    rig.site.failing = '/social/preferences';
    await tester.tap(find.text('2027 元旦'));
    await tester.pumpAndSettle();
    expect(rig.social.frame, '');
    expect(rig.snacks.last, '服务器出了点问题');
    rig.site.failing = null;
    await tester.tap(find.text('2027 元旦'));
    await tester.pumpAndSettle();
    expect(rig.snacks.last, '头像框已戴上');

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(worn(), 'newyear2027');
    await close(tester);
  });

  testWidgets('框不占地方；太小的头像和不认识的框不画', (tester) async {
    Future<void> show(String frame, double size) => tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: AvatarFrame(frame: frame, size: size, child: SizedBox.square(dimension: size)),
        ),
      ),
    );
    await show('newyear2027', 72);
    expect(tester.getSize(find.byType(AvatarFrame)), const Size(72, 72));
    expect(tester.getSize(find.byType(Image)), const Size(100, 100));
    expect(tester.getCenter(find.byType(Image)), tester.getCenter(find.byType(AvatarFrame)));
    await show('newyear2027', 24);
    expect(find.byType(Image), findsNothing);
    await show('newyear2099', 72);
    expect(find.byType(Image), findsNothing);
    await show('', 72);
    expect(find.byType(Image), findsNothing);
  });

  test('别人的资料里带着头像框，老服务器没有就当没戴', () {
    expect(SocialProfile.fromJson({'id': '1', 'frame': 'newyear2027'}).frame, 'newyear2027');
    expect(SocialProfile.fromJson({'id': '1'}).frame, '');
  });
}
