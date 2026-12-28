import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper_cache.dart';

import 'wallpaper_fakes.dart';

Wallpaper _item(String id, {WallpaperSource source = WallpaperSource.site, String cloudId = ''}) =>
    Wallpaper(id: id, source: source, width: 1920, height: 1080, cloudId: cloudId);

void main() {
  late WallpaperRig rig;
  late WallpaperCache cache;
  setUp(() async {
    rig = WallpaperRig(maxBytes: 1000);
    cache = rig.cache();
    await cache.load();
  });
  tearDown(() {
    cache.dispose();
    rig.clean();
  });

  Future<CachedWallpaper> put(Wallpaper item, {int bytes = 300}) async {
    final part = cache.partFile(item)..writeAsBytesSync(List.filled(bytes, 1));
    final entry = await cache.put(item, part);
    // 用过的先后要分得开
    await Future<void>.delayed(const Duration(milliseconds: 3));
    return entry;
  }

  test('列出每一张和大小，删一张，文件也没了', () async {
    final a = await put(_item('site-a'));
    await put(_item('site-b'), bytes: 200);
    final list = await cache.list();
    expect([for (final item in list) (item.id, item.bytes)], [('site-b', 200), ('site-a', 300)]);
    expect(cache.downloadedBytes, 500);
    expect(await cache.remove('site-a'), isTrue);
    expect(await cache.remove('site-a'), isFalse);
    expect(File(a.path).existsSync(), isFalse);
    expect(cache.items.single.id, 'site-b');
  });

  test('清空时留着的、正在用的、只有本机一份的都不删', () async {
    await put(_item('site-gone'), bytes: 111);
    final kept = await put(_item('site-kept'), bytes: 100);
    await put(_item('site-used'), bytes: 100);
    await put(_item('local-own', source: WallpaperSource.local));
    await put(_item('local-cloud', source: WallpaperSource.local, cloudId: 'w1'), bytes: 50);
    await cache.setKept('site-kept', true);
    cache.use({'site-used'});
    expect(cache['local-own']!.onlyCopy, isTrue);
    expect(cache['local-cloud']!.onlyCopy, isFalse);
    expect(await cache.clear(), 161);
    expect(cache.items.map((item) => item.id).toSet(), {'site-kept', 'site-used', 'local-own'});
    expect(File(kept.path).existsSync(), isTrue);
    await cache.setKept('site-kept', false);
    cache.use({});
    expect(await cache.clear(), 200);
    expect(cache.items.single.id, 'local-own');
  });

  test('下载来的超过上限，从最久没用的删起，跳过留着的和正在用的', () async {
    await put(_item('site-1'));
    await put(_item('site-2'));
    await put(_item('site-3'));
    await cache.setKept('site-1', true);
    cache.use({'site-2'});
    await put(_item('site-4'));
    expect(cache.items.map((item) => item.id).toSet(), {'site-1', 'site-2', 'site-4'});
    // 自己从本机加的不算在里面
    await put(_item('local-big', source: WallpaperSource.local), bytes: 5000);
    expect(cache.items, hasLength(4));
  });

  test('重新打开后还在；没下完的、不认识的下载文件清掉，别的文件不动', () async {
    await put(_item('site-a'));
    await put(_item('local-b', source: WallpaperSource.local));
    await cache.setKept('site-a', true);
    await cache.settled;
    final folder = File(cache['site-a']!.path).parent.path;
    File('$folder/site-half.part').writeAsStringSync('x');
    File('$folder/site-lost.image').writeAsStringSync('x');
    File('$folder/readme.txt').writeAsStringSync('x');

    final later = rig.cache();
    final list = await later.list();
    expect({for (final item in list) item.id: item.kept}, {'site-a': true, 'local-b': false});
    expect(Directory(folder).listSync().whereType<File>().map((file) => file.uri.pathSegments.last).toSet(), {
      'site-a.image',
      'readme.txt',
    });
    later.dispose();

    // 系统清了缓存目录：下载的没了，自己加的在数据目录里，还在
    Directory(folder).deleteSync(recursive: true);
    final cleaned = rig.cache();
    expect((await cleaned.list()).single.id, 'local-b');
    cleaned.dispose();
  });

  test('清单坏了不报错，也不碰自己加的文件', () async {
    final own = await put(_item('local-own', source: WallpaperSource.local));
    await cache.settled;
    rig.files.value = '{broken';
    final later = rig.cache();
    expect(await later.list(), isEmpty);
    expect(File(own.path).existsSync(), isTrue);
    later.dispose();
  });

  test('云端没了的挪到数据目录，成了自己的；保留的标记跟着走', () async {
    final before = await put(_item('cloud-w1', source: WallpaperSource.cloud, cloudId: 'w1'));
    await cache.setKept('cloud-w1', true);
    final own = await cache.adopt('cloud-w1');
    expect((own!.source, own.inCloud), (WallpaperSource.local, false));
    final after = cache['cloud-w1']!;
    expect((after.onlyCopy, after.kept), (true, true));
    expect(after.path, isNot(before.path));
    expect(File(after.path).existsSync(), isTrue);
    expect(File(before.path).existsSync(), isFalse);
    expect(await cache.adopt('cloud-none'), isNull);
  });

  test('小图存一次就够；没网时下次再试', () async {
    var asked = 0;
    final item = Wallpaper(
      id: 'site-a',
      source: WallpaperSource.site,
      width: 2,
      height: 1,
      thumb: '/cloud/wallpapers/site/a/thumb.jpg',
    );
    Future<void> broken(String url, File target) async {
      asked++;
      throw const SocketException('offline');
    }

    Future<void> works(String url, File target) async {
      asked++;
      await target.writeAsString('thumb');
    }

    expect(await cache.thumb(item, broken), isNull);
    await pumpEventQueue();
    final file = await cache.thumb(item, works);
    expect(file!.readAsStringSync(), 'thumb');
    expect((await cache.thumb(item, broken))!.path, file.path);
    expect(asked, 2);
    expect(await cache.clear(), 5);
    expect(file.existsSync(), isFalse);
  });
}
