import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nekoplayer_desktop/deep_links.dart';
import 'package:nekoplayer_desktop/domain/social.dart';
import 'package:nekoplayer_desktop/domain/social_community.dart';
import 'package:nekoplayer_desktop/social_pictures.dart';

import 'community_fakes.dart';
import 'social_fakes.dart';

void main() {
  group('读服务器的数据', () {
    test('文字动态的图片、歌、点赞数', () {
      final item = SocialFeedItem.fromJson({
        'type': 'post',
        'id': 't1',
        'text': '你好',
        'images': [FakeCommunity.picture('k', width: 400, height: 200), {'key': '没有地址'}, 3],
        'song': socialSong('1', '夜曲', '周杰伦'),
        'audience': 'mutual',
        'likes': 4,
        'replies': 1,
        'liked': true,
        'owned': true,
      });
      expect(item.images.single.aspect, 2);
      expect(item.track?.title, '夜曲');
      expect((item.audience, item.likes, item.replies, item.liked, item.owned, item.reactable),
          ('mutual', 4, 1, true, true, true));
    });

    test('旧服务器没有这些字段，照样能显示，只是不能互动', () {
      final item = SocialFeedItem.fromJson({'type': 'favorite', 'id': 'a1', 'song': null, 'images': 'x'});
      expect((item.reactable, item.likes, item.images.length, item.hidden), (false, 0, 0, false));
      final profile = SocialProfile.fromJson({'id': 'u1'});
      expect(profile.posts, isEmpty);
      expect(SocialPreferences.fromJson(const {}).discoverable, isNull);
      final message = SocialMessage.fromJson({'id': 'm1', 'kind': 'text', 'text': '在吗'});
      expect((message.attachment, message.quote, message.body, message.preview), (null, null, '在吗', '在吗'));
      expect(SocialDiscovery.fromJson(const {}).isEmpty, isTrue);
    });

    test('私信的图片和歌单显示附言，引用带着状态', () {
      SocialMessage message(Object attachment, [Object? quote]) => SocialMessage.fromJson({
        'id': 'm1',
        'kind': 'text',
        'text': '[图片] 旧版本看的',
        'attachment': attachment,
        'quote': quote,
      });
      final pictures = message(
        {'type': 'images', 'caption': '看', 'images': [FakeCommunity.picture('k')]},
        {'id': 'm0', 'name': '小鱼干', 'kind': 'song', 'text': '夜曲', 'deleted': false},
      );
      expect((pictures.body, pictures.preview, pictures.attachment!.images.length), ('看', '[图片] 看', 1));
      expect(pictures.quote!.preview, '[歌曲] 夜曲');
      expect(pictures.withQuoteDeleted.quote!.preview, '[消息已撤回]');
      expect(pictures.withQuoteDeleted.attachment, isNotNull);
      final playlist = message({'type': 'playlist', 'caption': '', 'playlist': {'id': 'x', 'name': '夏夜', 'count': 3}});
      expect((playlist.body, playlist.preview, playlist.attachment!.playlist!.count), ('', '[歌单] 夏夜', 3));
      expect(message({'type': 'hologram'}).body, '[图片] 旧版本看的', reason: '不认识的附件按文字显示');
    });

    test('通知：不认识的种类跳过，禁言说清到什么时候、为什么', () {
      expect(CommunityNotice.parse({'id': 1, 'kind': 'party'}), isNull);
      final forever = CommunityNotice.parse({'id': 1, 'kind': 'muted', 'ref': '0', 'text': '刷屏'})!;
      expect(forever.detail, '原因：刷屏');
      final until = DateTime(2027, 1, 2, 3, 4).millisecondsSinceEpoch;
      expect(muteDetails(until, ''), ['到 2027-01-02 03:04 解除']);
      expect(muteDetails('$until', '广告'), ['到 2027-01-02 03:04 解除', '原因：广告']);
    });

    test('通知的深链', () => expect(AppDeepLink.parse(Uri.parse('nekoplayer://notices'))?.notices, isTrue));
  });

  group('处理图片', () {
    img.Image read(Uint8List bytes) => img.decodeJpg(bytes)!;

    test('太大的缩到 2048，太窄的补到 16', () {
      final large = read(packSocialPicture(smallPicture(width: 3000, height: 1500))!);
      expect((large.width, large.height), (2048, 1024));
      final thin = read(packSocialPicture(smallPicture(width: 300, height: 4))!);
      expect((thin.width, thin.height), (300, 16));
    });

    test('透明的地方变成白色', () {
      final clear = img.Image(width: 32, height: 32, numChannels: 4);
      final pixel = read(packSocialPicture(img.encodePng(clear))!).getPixel(10, 10);
      expect((pixel.r > 250, pixel.g > 250, pixel.b > 250), (true, true, true));
    });

    test('照片转正，拍摄信息不跟着走', () {
      final photo = img.Image(width: 64, height: 32)
        ..exif.imageIfd.orientation = 6
        ..exif.imageIfd.make = 'Camera';
      final packed = read(packSocialPicture(img.encodeJpg(photo))!);
      expect((packed.width, packed.height), (32, 64));
      expect(packed.exif.imageIfd.make == 'Camera', isFalse);
    });

    test('打不开的是 null', () => expect(packSocialPicture(Uint8List.fromList([1, 2, 3, 4])), isNull));
  });

  late SocialRig rig;
  late FakeCommunity fake;

  Future<void> start(WidgetTester tester) async {
    final original = preparePicture;
    preparePicture = (bytes) async => packSocialPicture(bytes);
    addTearDown(() => preparePicture = original);
    rig = await SocialRig.create();
    fake = FakeCommunity(rig.site);
    rig.site.conversations.add(rig.site.conversation('c1', 'u1', '小鱼干'));
    rig.site.messages['c1'] = [
      rig.site.message('c1', 1, '在听什么'),
      {
        ...rig.site.message('c1', 2, '夜曲', owned: true),
        'quote': {'id': 'm1', 'name': '小鱼干', 'kind': 'text', 'text': '在听什么'},
      },
    ];
    rig.social.start('me');
    await tester.pump();
    rig.push('ready', {});
    await tester.pump();
  }

  testWidgets('点赞马上变，没成变回去，等的时候再点不会重复发', (tester) async {
    await start(tester);
    await rig.social.loadFeed();
    final item = rig.social.feed.first;
    final community = rig.social.community;
    rig.site.failing = '/social/items/t1/like';
    final waiting = community.toggleLike(item);
    expect(community.marksOf(item), (likes: 3, replies: 2, liked: true));
    unawaited(community.toggleLike(item));
    await waiting;
    expect(community.marksOf(item), (likes: 2, replies: 2, liked: false));
    expect(rig.site.sent('POST', '/social/items/t1/like'), hasLength(1));
    expect(rig.snacks, ['服务器出了点问题']);

    rig.site.failing = null;
    await community.toggleLike(item);
    expect(community.marksOf(item), (likes: 3, replies: 2, liked: true));
    rig.dispose();
  });

  testWidgets('动态没发成内容还在，原样重发用同一个编号，改过就换一个', (tester) async {
    await start(tester);
    final community = rig.social.community;
    final draft = community.draft
      ..text = '  今天很好  '
      ..audience = 'mutual';
    draft.pictures.add([pictureFile()]);
    await tester.runAsync(() async {
      while (!draft.pictures.ready) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    rig.site.failing = '/social/posts';
    expect(await community.publish(), '服务器出了点问题');
    expect(community.draft, same(draft));
    expect(await community.publish(), isNotNull);
    draft.text = '今天很好，真的';
    expect(await community.publish(), isNotNull);
    rig.site.failing = null;
    expect(await community.publish(), isNull);

    final bodies = [for (final request in rig.site.sent('POST', '/social/posts')) request.body!];
    final ids = [for (final body in bodies) body['clientId']];
    expect(ids[0], ids[1]);
    expect(ids[2], isNot(ids[0]));
    expect(ids[3], ids[2]);
    expect(bodies.first['text'], '今天很好');
    expect(bodies.first['images'], ['up1']);
    expect(community.draft.isEmpty, isTrue);
    expect(community.audience, 'mutual', reason: '记住上次选的');
    expect(rig.social.feed.first.id, 't9');
    rig.dispose();
  });

  testWidgets('图片没传成能重试，最多九张', (tester) async {
    await start(tester);
    final pictures = rig.social.community.draft.pictures;
    Future<void> settle() => tester.runAsync(() async {
      while (pictures.items.any((item) => item.uploaded == null && item.error == null)) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });
    rig.site.failing = '/social/images';
    pictures.add([pictureFile()]);
    await settle();
    expect(pictures.items.single.error, '服务器出了点问题');
    expect((pictures.ready, pictures.failed), (false, true));
    rig.site.failing = null;
    pictures.retry(pictures.items.single);
    await settle();
    expect(pictures.keys, ['up1']);
    expect(pictures.add([for (var i = 0; i < 12; i++) pictureFile('$i.png')]), isFalse);
    expect(pictures.items, hasLength(9));
    await settle();
    rig.dispose();
  });

  testWidgets('没看的通知算进社区的数字，推送来的加一条，打开列表后清零', (tester) async {
    await start(tester);
    final social = rig.social;
    expect((social.unread, social.community.unread, social.badge), (0, 3, 3));
    rig.push('notice', {'notice': fake.notice(12, 'follow'), 'unread': 4});
    rig.push('follow', {'userId': 'u1'});
    await tester.pump();
    expect(social.badge, 4);
    expect(rig.snacks, ['小鱼干 关注了你'], reason: '新粉丝只说一次');
    expect(rig.notices, ['小鱼干 关注了你：']);

    await social.community.loadNotices();
    expect(social.community.notices.map((item) => item.id), [12, 9, 8, 7, 6], reason: '不认识的不显示');
    expect(rig.site.sent('POST', '/social/notices/read'), isEmpty, reason: '没打开着不算看过');
    social.community.watching = true;
    await tester.pump();
    expect(rig.site.sent('POST', '/social/notices/read').single.body, {'upTo': 12});
    expect(social.badge, 0);
    social.stop();
    expect(social.community.notices, isEmpty);
    rig.dispose();
  });

  testWidgets('旧服务器：没有通知接口时安静，动态翻不出新的就到底', (tester) async {
    await start(tester);
    fake.override = (request) => request.uri.path == '/social/unread'
        ? {'other': 1}
        : request.uri.path == '/social/feed'
        ? {'items': fake.feed}
        : null;
    rig.social.stop();
    rig.social.start('me');
    await tester.pump();
    expect(rig.social.community.supported, isFalse);
    rig.push('follow', {'userId': 'u1'});
    await tester.pump();
    expect(rig.snacks, ['有新粉丝关注了你']);
    await rig.social.loadFeed();
    expect(rig.social.feedMore, isTrue);
    await rig.social.loadMoreFeed();
    expect((rig.social.feed.length, rig.social.feedMore), (2, false));
    rig.dispose();
  });

  testWidgets('动态往前翻页接在后面', (tester) async {
    await start(tester);
    fake.override = (request) => request.uri.path == '/social/feed' && request.uri.queryParameters['before'] != null
        ? {'items': [fake.feed.last, fake.post('t3', '更早的', ageMs: 900000)]}
        : null;
    await rig.social.loadFeed();
    await rig.social.loadMoreFeed();
    expect(rig.social.feed.map((item) => item.id), ['t1', 't2', 't3']);
    final request = rig.site.sent('GET', '/social/feed').last.uri.queryParameters;
    expect((request['posts'], request['before']), ('1', '${rig.site.now - 60000}'));
    rig.dispose();
  });

  testWidgets('私信发图片、歌单和引用；被引用的撤回后引用也变', (tester) async {
    await start(tester);
    await rig.social.openChat('u1');
    expect(rig.social.messages.last.quote?.text, '在听什么');
    expect(await rig.social.sendImages(['k1', 'k2'], text: ' 看 ', replyTo: 'm1'), isTrue);
    final images = rig.site.sent('POST', '/social/messages').single.body!;
    expect((images['kind'], images['body'], images['replyTo']), ('images', '看', 'm1'));
    expect(images['images'], ['k1', 'k2']);

    final id = rig.player.createPlaylist('通勤', songs: [socialTrack('1', '夜曲', '周杰伦')]);
    final playlist = rig.player.playlists.firstWhere((item) => item.id == id);
    expect(await rig.social.sendPlaylist(playlist), isTrue);
    final sent = rig.site.sent('POST', '/social/messages/playlist').single.body!;
    expect((sent['kind'], sent['to'], (sent['playlist'] as Map)['name']), ('playlist', 'u1', '通勤'));
    expect(rig.social.messages.last.attachment?.playlist?.name, '通勤');

    rig.push('messageDeleted', {'conversationId': 'c1', 'messageId': 'm1'});
    await tester.pump();
    expect(rig.social.messages.firstWhere((item) => item.id == 'm2').quote?.deleted, isTrue);
    rig.dispose();
  });

  testWidgets('回复成功后数目加一，没成重发用同一个编号', (tester) async {
    await start(tester);
    await rig.social.loadFeed();
    final community = rig.social.community;
    rig.site.failing = '/social/items/t1/replies';
    expect(await community.reply('t1', '好看'), isNull);
    rig.site.failing = null;
    expect((await community.reply('t1', '好看'))?.id, '30');
    final ids = rig.site.sent('POST', '/social/items/t1/replies').map((request) => request.body!['clientId']).toSet();
    expect(ids, hasLength(1));
    expect(community.marksOf(rig.social.feed.first).replies, 3);
    rig.dispose();
  });
}
