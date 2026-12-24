import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/playlist_publisher.dart';

import 'social_fakes.dart';

void main() {
  late SocialRig rig;
  late String id;
  PlaylistPublisher playlists() => rig.social.playlists;
  LocalPlaylist mine() => rig.player.playlists.firstWhere((item) => item.id == id);
  Iterable<Map<String, dynamic>?> uploads() =>
      rig.site.sent('PUT', '/social/playlists/mine/$id').map((request) => request.body);

  Future<void> open(WidgetTester tester) async {
    rig = await SocialRig.create();
    id = rig.player.createPlaylist(
      '夏夜',
      songs: [socialTrack('1', '夜曲', '周杰伦'), const Track(path: '/music/本地.mp3', title: '本地', artist: '')],
    )!;
    rig.social.start('me');
    await tester.pump();
  }

  testWidgets('公开时不带本机文件；改了歌单过几秒自动更新，没变就不传', (tester) async {
    await open(tester);
    await playlists().publish(mine(), description: '晚风');
    expect(uploads().single!['name'], '夏夜');
    expect(uploads().single!['description'], '晚风');
    expect(uploads().single!['songs'], hasLength(1));
    expect(playlists().published!.keys, [id]);

    rig.player.addToPlaylist(id, socialTrack('2', '晴天', '周杰伦'));
    await tester.pump(const Duration(seconds: 1));
    rig.player.addToPlaylist(id, socialTrack('3', '稻香', '周杰伦'));
    await tester.pump(const Duration(seconds: 2));
    expect(uploads(), hasLength(1), reason: '还在改，先不传');
    await tester.pump(const Duration(seconds: 2));
    expect(uploads(), hasLength(2));
    expect(uploads().last!['songs'], hasLength(3));
    expect(uploads().last!['description'], '晚风', reason: '简介还是原来的');

    rig.player.createPlaylist('别的歌单');
    await tester.pump(const Duration(seconds: 5));
    expect(uploads(), hasLength(2));
    rig.dispose();
  });

  testWidgets('断网时改的，下次启动补上', (tester) async {
    await open(tester);
    await playlists().publish(mine());
    rig.site.failing = '/social/playlists';
    rig.player.removeFromPlaylist(id, socialTrack('1', '夜曲', '周杰伦'));
    await tester.pump(const Duration(seconds: 5));
    rig.social.stop();
    rig.site.failing = null;
    rig.social.start('me');
    await tester.pump(const Duration(seconds: 5));
    expect(uploads().last!['songs'], isEmpty, reason: '删光了，别人也不该再看到');
    rig.dispose();
  });

  testWidgets('别的设备公开的，本机没改过就不去动它', (tester) async {
    rig = await SocialRig.create();
    id = rig.player.createPlaylist('夏夜', songs: [socialTrack('1', '夜曲', '周杰伦')])!;
    rig.site.published[id] = {'id': 'p', 'localId': id, 'name': '夏夜', 'description': '写在别处的简介', 'owned': true};
    rig.social.start('me');
    await tester.pump(const Duration(seconds: 5));
    expect(uploads(), isEmpty);
    rig.player.addToPlaylist(id, socialTrack('2', '晴天', '周杰伦'));
    await tester.pump(const Duration(seconds: 5));
    expect(uploads().single!['description'], '写在别处的简介');
    rig.dispose();
  });

  testWidgets('删掉歌单就取消公开；只是换账号不会', (tester) async {
    await open(tester);
    await playlists().publish(mine());
    rig.social.stop();
    expect(playlists().published, isNull);
    expect(rig.site.published, isNotEmpty);
    rig.social.start('me');
    await tester.pump();
    rig.player.deletePlaylist(id);
    await tester.pump();
    expect(rig.site.published, isEmpty);
    expect(playlists().published, isEmpty);
    rig.dispose();
  });
}
