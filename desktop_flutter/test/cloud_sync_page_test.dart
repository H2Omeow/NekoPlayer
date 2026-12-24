import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/site_client.dart';
import 'package:nekoplayer_desktop/site_controller.dart';
import 'package:nekoplayer_desktop/sync/cloud_sync_controller.dart';
import 'package:nekoplayer_desktop/ui/cloud_sync_page.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/social/social_widgets.dart';

import 'fakes.dart';
import 'social_fakes.dart';

void main() {
  late SocialRig rig;
  late SiteController site;
  late CloudSyncController sync;

  Future<void> show(WidgetTester tester, Map<String, dynamic> user, {bool social = true}) async {
    rig = await SocialRig.create();
    rig.site.prefs = {
      ...rig.site.prefs,
      'frame': 'newyear2027',
      'frames': ['newyear2027'],
    };
    site = SiteController(
      accounts: rig.accounts,
      player: rig.player,
      client: SiteClient(
        transport: (request) async => request.uri.path == '/auth/sso/me'
            ? {'code': 0, 'user': user}
            : {'code': 0, 'data': <String, dynamic>{}, 'meta': <String, dynamic>{}},
      ),
    );
    await site.refresh();
    sync = CloudSyncController(site: site, player: rig.player, store: MemoryStore());
    if (social) rig.social.start('me');
    await tester.pumpWidget(
      MaterialApp(
        theme: nekoTheme(),
        home: CloudSyncPage(controller: sync, site: site, social: social ? rig.social : null),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    sync.dispose();
    site.dispose();
    rig.dispose();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('账号卡片有头像就显示头像，戴着头像框', (tester) async {
    await show(tester, {'id': 'me', 'nickname': '小鱼干', 'avatar': 'https://example.test/face.png'});
    final avatar = tester.widget<SocialAvatar>(find.byType(SocialAvatar));
    expect(avatar.profile!.avatar, 'https://example.test/face.png');
    expect(tester.widget<AvatarFrame>(find.byType(AvatarFrame)).frame, 'newyear2027');
    expect(find.text('小鱼干'), findsOneWidget);
    await close(tester);
  });

  testWidgets('没有头像时还是名字首字；没接社区也照常', (tester) async {
    await show(tester, {'id': 'me', 'nickname': '小鱼干'}, social: false);
    expect(find.text('小'), findsOneWidget);
    expect(tester.widget<AvatarFrame>(find.byType(AvatarFrame)).frame, '');
    await close(tester);
  });
}
