import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/cloud/cloud_transfers.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper_library.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper_probe.dart';

import 'wallpaper_fakes.dart';

void main() {
  late WallpaperRig rig;
  WallpaperLibrary? opened;
  WallpaperLibrary open({bool signedIn = false}) => opened = rig.library(signedIn: signedIn);
  setUp(() => rig = WallpaperRig(site: [for (final id in ['a', 'b', 'c']) siteRow(id)]));
  tearDown(() async {
    await opened?.settled;
    await opened?.cache.settled;
    opened?.dispose();
    opened = null;
    rig.clean();
  });

  group('随机', () {
    test('换一张会打开壁纸背景；不会连着给同一张', () async {
      rig.enabled = false;
      final library = open();
      await library.start();
      expect(rig.fetched, isEmpty, reason: '没点之前不联网');
      String? last;
      for (var i = 0; i < 6; i++) {
        await library.next();
        final now = library.current(WallpaperSide.wide)!.id;
        expect(now, isNot(last));
        last = now;
      }
      expect(rig.enabled, isTrue);
      expect(rig.shown.last.$1, library.cache[last!]!.path);
      expect(rig.shown.last.$2, isNull);
    });

    test('本机存够了就用存着的，每天最多再下一张新的', () async {
      rig.site = [for (var i = 0; i < 20; i++) siteRow('s$i')];
      final library = open();
      for (var i = 0; i < 12; i++) {
        await library.next();
      }
      expect(rig.fetched, hasLength(WallpaperLibrary.enough));
      rig.now = rig.now.add(const Duration(days: 1));
      for (var i = 0; i < 5; i++) {
        await library.next();
      }
      expect(rig.fetched, hasLength(WallpaperLibrary.enough + 1));
    });

    test('只在选的分类里挑；没分类的只在纯随机里；分类没了就退回纯随机', () async {
      rig
        ..categories = [
          {'id': 1, 'name': '甘城猫猫'},
        ]
        ..site = [siteRow('a'), siteRow('cat1', category: 1), siteRow('cat2', category: 1)];
      final library = open()..configure(range: 'c1');
      for (var i = 0; i < 6; i++) {
        await library.next();
        expect(library.current(WallpaperSide.wide)!.category, 1);
      }
      expect(library.catalog.categories.single.name, '甘城猫猫');
      library.configure(range: 'c99');
      await library.next();
      expect(library.error, isNull);
      expect(library.current(WallpaperSide.wide), isNotNull);
    });

    test('横屏窗口只给横图，竖屏窗口只给竖图；两边各记各的', () async {
      rig.site = [siteRow('wide1'), siteRow('wide2'), siteRow('tall1', tall: true), siteRow('tall2', tall: true)];
      final library = open()..configure(change: WallpaperChange.open);
      await library.start();
      // 每次打开换一张：configure 说的是下次，所以这次还没有
      await library.next();
      final wide = library.showing!;
      expect(wide.side, WallpaperSide.wide);

      library.reshape(1000, 1000);
      expect(library.side, WallpaperSide.wide, reason: '接近正方形时不换');
      library.reshape(500, 900);
      expect(library.showing!.id, wide.id, reason: '竖屏还没有图，先用横的');
      await library.next();
      expect(library.showing!.side, WallpaperSide.tall);
      expect(library.current(WallpaperSide.wide)!.id, wide.id);
      library.reshape(1000, 1000);
      expect(library.side, WallpaperSide.tall);
      library.reshape(1600, 900);
      expect(library.showing!.id, wide.id);
      expect(rig.shown.last.$1, library.cache[wide.id]!.path);
    });

    test('随机换的，窗口变成另一个方向时自动取一张；自己选的不会', () async {
      rig.site = [siteRow('wide1'), siteRow('tall1', tall: true)];
      final library = open();
      await library.next();
      library.reshape(400, 900);
      await _until(() => library.current(WallpaperSide.tall) != null && !library.busy);
      expect(library.showing!.id, 'site-tall1');

      library.stop();
      library.reshape(1600, 900);
      await library.use(library.catalog.items.first);
      library.reshape(400, 900);
      await pumpEventQueue();
      expect(library.current(WallpaperSide.tall), isNull);
      expect(library.showing!.id, 'site-wide1');
    });

    test('没网时用本机存着的；一张都没有就说清楚', () async {
      rig.offline = true;
      final library = open();
      await library.next();
      expect(library.error, '无法连接本站，请检查网络。');
      expect((library.showing, library.busy), (null, false));

      rig.offline = false;
      await library.next();
      await library.next();
      expect(rig.fetched, hasLength(2));
      rig.offline = true;
      final before = library.showing!.id;
      await library.next();
      expect(library.error, isNull);
      expect(library.showing!.id, isNot(before));
    });

    test('后点的顶掉前面的：前一张晚下好也不会盖上来', () async {
      final gate = Completer<void>();
      final library = open();
      await library.start();
      await library.loadCatalog();
      rig.hold = () => gate.future;
      final slow = library.use(library.catalog.items[0]);
      await _until(() => rig.fetched.isNotEmpty);
      rig.hold = null;
      expect(await library.use(library.catalog.items[1]), isTrue);
      gate.complete();
      expect(await slow, isFalse);
      expect(library.showing!.id, 'site-b');
      expect((library.busy, library.error), (false, null));
    });

    test('下载时关掉壁纸背景、恢复纯色或退出，都不会再把它打开', () async {
      for (final cancel in <void Function(WallpaperLibrary)>[
        (library) {
          rig.enabled = false;
          library.toggled(false);
        },
        (library) => library.stop(),
      ]) {
        final gate = Completer<void>();
        rig
          ..enabled = true
          ..hold = () => gate.future;
        final library = open();
        final count = rig.fetched.length;
        final pending = library.next();
        await _until(() => rig.fetched.length > count);
        cancel(library);
        expect(library.busy, isFalse);
        gate.complete();
        await pending;
        expect((rig.enabled, library.showing), (false, null));
        await library.settled;
        library.dispose();
        rig.settings.value = null;
      }
      opened = null;
    });
  });

  group('自动更换', () {
    Future<String?> reopen() async {
      await opened!.settled;
      await opened!.cache.settled;
      opened!.dispose();
      final library = open();
      await library.start();
      await _until(() => !library.busy);
      await pumpEventQueue();
      await _until(() => !library.busy);
      return library.showing?.id;
    }

    test('不换：重新打开还是那张，也不联网', () async {
      final library = open();
      await library.next();
      final before = library.showing!.id;
      rig.offline = true;
      expect(await reopen(), before);
    });

    test('每次打开换一张；关着壁纸背景时不换', () async {
      final library = open();
      await library.next();
      library.configure(change: WallpaperChange.open);
      final first = library.showing!.id;
      final second = await reopen();
      expect(second, isNot(first));
      rig.enabled = false;
      expect(await reopen(), second);
    });

    test('每天换一张：同一天不换，第二天换', () async {
      final library = open();
      await library.next();
      library.configure(change: WallpaperChange.daily);
      final first = library.showing!.id;
      expect(await reopen(), first);
      rig.now = rig.now.add(const Duration(days: 1));
      expect(await reopen(), isNot(first));
    });

    test('自己选定一张后不再自动换', () async {
      final library = open()..configure(change: WallpaperChange.open);
      await library.loadCatalog();
      expect(await library.use(library.catalog.items[2]), isTrue);
      expect(library.change, WallpaperChange.off);
      expect(await reopen(), 'site-c');
    });

    test('选定的那张被系统清掉了，打开时再下一次', () async {
      final library = open();
      await library.loadCatalog();
      await library.use(library.catalog.items[2]);
      File(library.cache['site-c']!.path).deleteSync();
      expect(await reopen(), 'site-c');
      expect(rig.fetched, ['site-c', 'site-c']);
    });
  });

  group('以前的设置', () {
    test('随机来的认回本站那张，自己选的收进我的壁纸库', () async {
      final bytes = List.filled(700, 9);
      final id = 'site-${sha256.convert(bytes).toString().substring(0, 16)}';
      final old = File('${rig.dir.path}/cache/nekoplayer-wallpapers/wallpaper-1-2.image')
        ..createSync(recursive: true)
        ..writeAsBytesSync(bytes);
      var library = open();
      await library.start(previous: old.path);
      expect((library.showing!.id, library.mine.length), (id, 0));
      expect(old.existsSync(), isFalse);
      expect(File(rig.shown.last.$1!).readAsBytesSync(), bytes);
      await library.settled;
      library.dispose();

      rig.settings.value = null;
      final mine = rig.local('桌面.png');
      library = open();
      await library.start(previous: mine.path);
      expect(library.mine.single.name, '桌面');
      expect(library.showing!.id, library.mine.single.id);
      expect(mine.existsSync(), isTrue, reason: '用户自己的文件不动');
    });

    test('原来的图没了就当没有壁纸；设置坏了也能重新选', () async {
      final library = open();
      await library.start(previous: '${rig.dir.path}/gone.png');
      expect(library.showing, isNull);
      await library.settled;
      library.dispose();
      rig.settings.value = '[]';
      final later = open();
      await later.start(previous: '/x.png');
      await later.next();
      expect(later.showing, isNotNull);
    });
  });

  group('我的壁纸库', () {
    test('加图片和视频：复制一份，记下大小；同一个文件不会加两次', () async {
      rig.facts['tall.png'] = const WallpaperFacts(1000, 2000);
      final library = open();
      final image = rig.local('tall.png');
      final first = await library.importFile(image.path);
      expect((first.side, first.kind, first.size), (WallpaperSide.tall, WallpaperKind.image, 500));
      await library.importFile(image.path);
      final video = await library.importFile(rig.local('海边.MP4', fill: 4).path);
      expect((video.video, video.duration, video.name), (true, 65000, '海边'));
      expect(library.mine.map((item) => item.id), [video.id, first.id]);
      expect(library.cache[video.id]!.poster, isNotNull);

      await library.use(video);
      final (still, playing) = rig.shown.last;
      expect((still, playing), (library.cache[video.id]!.poster, library.cache[video.id]!.path));
    });

    test('太大的、类型不对的、不存在的都说清楚', () async {
      final library = open();
      final big = File('${rig.dir.path}/big.jpg')..createSync();
      big.openSync(mode: FileMode.append)
        ..truncateSync(16 * 1024 * 1024 + 1)
        ..closeSync();
      final long = File('${rig.dir.path}/long.mp4')..createSync();
      long.openSync(mode: FileMode.append)
        ..truncateSync(200 * 1024 * 1024 + 1)
        ..closeSync();
      for (final (path, message) in [
        (big.path, '图片最多 16 MB，请先缩小。'),
        (long.path, '视频最多 200 MB，请先压缩或剪短。'),
        (rig.local('note.txt').path, '只能用 PNG、JPG、WebP 图片，或 MP4、WebM、MKV、MOV 视频。'),
        ('${rig.dir.path}/gone.png', '文件打不开，它可能被移动或删除了。'),
      ]) {
        await expectLater(
          library.importFile(path),
          throwsA(isA<MusicSearchException>().having((error) => error.message, 'message', message)),
        );
      }
      expect(library.mine, isEmpty);
    });

    test('从我的壁纸库里随机；这个方向没有时说清楚', () async {
      final library = open()..configure(range: WallpaperLibrary.rangeMine);
      await library.next();
      expect(library.error, '我的壁纸库里还没有横屏壁纸。');
      final added = await library.importFile(rig.local('a.png').path);
      await library.next();
      expect((library.showing!.id, library.error), (added.id, null));
      expect(rig.fetched, isEmpty);
    });

    test('删掉正在用的，变回没有壁纸；本站的只是移出去', () async {
      final library = open();
      final added = await library.importFile(rig.local('a.png').path);
      await library.use(added);
      await library.removeFromMine(added);
      expect((library.showing, library.mine.length), (null, 0));
      expect(rig.shown.last, (null, null));

      await library.next();
      final site = library.showing!;
      library.addToMine(site);
      library.addToMine(site);
      expect(library.mine, hasLength(1));
      await library.removeFromMine(site);
      expect((library.mine.length, library.showing!.id), (0, site.id));
    });

    test('存储管理那边删了文件，这里跟着去掉', () async {
      final library = open();
      final added = await library.importFile(rig.local('a.png').path);
      await library.use(added);
      await library.cache.remove(added.id);
      expect((library.mine.length, library.showing), (0, null));
    });

    test('设置和壁纸库重新打开后还在', () async {
      final library = open();
      await library.importFile(rig.local('a.png').path);
      library.configure(
        range: WallpaperLibrary.rangeMine,
        change: WallpaperChange.daily,
        video: const WallpaperVideoOptions(play: false, fps: 15, height: 540),
      );
      await library.settled;
      await library.cache.settled;
      library.dispose();
      final later = open();
      await later.start();
      expect(later.mine.single.name, 'a');
      expect((later.range, later.change), (WallpaperLibrary.rangeMine, WallpaperChange.daily));
      expect(later.video, const WallpaperVideoOptions(play: false, fps: 15, height: 540));
    });
  });

  group('云端', () {
    test('存到云端：传完登记，附上小图；分享用这份文件', () async {
      final library = open(signedIn: true);
      final added = await library.importFile(rig.local('a.png').path);
      await library.upload(added);
      expect(rig.cloud.calls, ['upload a.jpg image', 'register f_1']);
      expect(rig.cloud.registered!.width, 1920);
      expect(rig.cloud.thumbBytes, inInclusiveRange(1, maxWallpaperThumb));
      final now = library.mine.single;
      expect((now.inCloud, now.fromShare, now.source), (true, false, WallpaperSource.local));
      expect(library.cache[now.id]!.onlyCopy, isFalse);
      expect(now.shared, isFalse);
      expect(await library.share(now), contains('/c/'));
      expect(rig.cloud.calls.last, 'share w1');
      expect(library.mine.single.shared, isTrue);
      await library.syncCloud();
      expect(library.mine.single.shared, isTrue);
      await library.unshare(library.mine.single);
      expect((rig.cloud.calls.last, library.mine.single.shared), ('unshare w1', false));
      // 在别的设备上分享过，对一遍就知道；退出登录以后不再显示正在分享
      rig.cloud.sharing.add('w1');
      await library.syncCloud();
      expect(library.mine.single.shared, isTrue);
      await library.settled;
      await library.forgetCloud();
      expect(library.mine.single.shared, isFalse);
    });

    test('正在分享的，重新打开软件还记得', () async {
      final library = open(signedIn: true);
      final added = await library.importFile(rig.local('a.png').path);
      await library.upload(added);
      await library.share(library.mine.single);
      await library.settled;
      final later = open(signedIn: true);
      await later.start();
      expect(later.mine.single.shared, isTrue);
    });

    test('登记没成功：报错，本机那份还在；重试时不用再传一遍', () async {
      final library = open(signedIn: true);
      final added = await library.importFile(rig.local('a.png').path);
      rig.cloud.failRegister = true;
      await expectLater(library.upload(added), throwsA(isA<MusicSearchException>()));
      expect(library.mine.single.inCloud, isFalse);
      rig.cloud.failRegister = false;
      final task = rig.transfers.tasks.single;
      rig.transfers.resume(task);
      await _until(() => task.phase == TransferPhase.done);
      expect(rig.cloud.calls, ['upload a.jpg image', 'register f_1', 'register f_1']);
      expect(library.mine.single.inCloud, isTrue);
    });

    test('收下别人分享的：进我的壁纸库，用的时候才下载，不能再分享', () async {
      final library = open(signedIn: true);
      final saved = await library.save('Token1234567');
      expect((saved.fromShare, saved.side), (true, WallpaperSide.tall));
      expect((await library.save('Token1234567')).id, saved.id);
      expect(library.mine, hasLength(1));
      expect(rig.fetched, isEmpty);
      await library.use(saved);
      expect(rig.fetched, ['cloud-w9']);
    });

    test('和云端对一遍：别处加的出现，没了的只要本机有就留下', () async {
      final library = open(signedIn: true);
      final saved = await library.save('Token1234567');
      await library.use(saved);
      rig.cloud.saved = [const CloudWallpaper(id: 'w5', fileId: 'f5', name: '新的.png', width: 20, height: 10)];
      await library.syncCloud();
      expect([for (final item in library.mine) (item.id, item.source)], [
        ('cloud-w5', WallpaperSource.cloud),
        ('cloud-w9', WallpaperSource.local),
      ]);
      expect(library.showing!.id, 'cloud-w9');
      expect(File(rig.shown.last.$1!).existsSync(), isTrue);

      // 本机没下过的，云端没了就没了
      rig.cloud.saved = [];
      await library.syncCloud();
      expect(library.mine.single.id, 'cloud-w9');
    });

    test('删掉自己存到云端的，两边都删', () async {
      final library = open(signedIn: true);
      final added = await library.importFile(rig.local('a.png').path);
      await library.upload(added);
      await library.removeFromMine(library.mine.single, cloud: true);
      expect(rig.cloud.calls.last, 'remove w1');
      expect((library.mine.length, library.cache.items.length), (0, 0));
    });

    test('退出登录后不再列出云端的，正在用的不会突然没掉；没登录时不能用云端', () async {
      final library = open(signedIn: true);
      final own = await library.importFile(rig.local('a.png').path);
      await library.upload(own);
      final saved = await library.save('Token1234567');
      await library.use(saved);
      rig.accounts.sign('');
      await _until(() => library.mine.length == 1);
      expect(library.mine.single.inCloud, isFalse);
      expect(library.showing!.id, saved.id);
      await expectLater(library.save('Token1234567'), throwsA(isA<CloudException>()));
      await expectLater(library.upload(library.mine.single), throwsA(isA<CloudException>()));

      rig.accounts.sign('again');
      await _until(() => library.mine.length == 3);
      expect(library.mine.map((item) => item.cloudId), containsAll(['w1', 'w9']));
    });
  });

  test('本站列表只收壁纸目录下的地址', () {
    final catalog = WallpaperCatalog.parse(
      jsonDecode(
            jsonEncode({
              'categories': [
                {'id': 1, 'name': '甘城猫猫'},
                {'id': 0, 'name': 'x'},
                'bad',
              ],
              'items': [
                siteRow('ok'),
                {...siteRow('evil'), 'url': 'https://evil.example/a.jpg'},
                {...siteRow('dots'), 'url': '/cloud/wallpapers/../../secret.jpg'},
                {...siteRow('../up')},
                {...siteRow('flat'), 'width': 0},
                7,
              ],
            }),
          )
          as Map<String, dynamic>,
    );
    expect(catalog.items.single.id, 'site-ok');
    expect(catalog.categories.single.name, '甘城猫猫');
    expect(WallpaperCatalog.parse(jsonDecode(jsonEncode(catalog.toJson())) as Map<String, dynamic>).items.single.id, 'site-ok');
  });
}

Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(done(), isTrue);
}
