import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/account_store.dart';
import 'package:nekoplayer_desktop/data/audio_cache.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/download_controller.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/site_controller.dart';
import 'package:nekoplayer_desktop/storage/storage_book.dart';
import 'package:nekoplayer_desktop/storage/storage_controller.dart';
import 'package:nekoplayer_desktop/storage/storage_rules.dart';
import 'package:nekoplayer_desktop/storage/storage_shelves.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper.dart';

import 'fakes.dart';
import 'wallpaper_fakes.dart';

final _now = DateTime(2026, 12, 25, 12);

StorageItem _item(
  String id, {
  StorageKind kind = StorageKind.music,
  int size = 10,
  int uses = 1,
  int daysAgo = 10,
  bool kept = false,
  bool inUse = false,
  bool onlyCopy = false,
}) => StorageItem(
  kind: kind,
  id: id,
  title: id,
  size: size,
  uses: uses,
  used: _now.subtract(Duration(days: daysAgo, hours: daysAgo == 0 ? 1 : 0)).millisecondsSinceEpoch,
  kept: kept,
  inUse: inUse,
  onlyCopy: onlyCopy,
);

List<String> _plan(List<StorageItem> items, StorageRule rule) => [
  for (final item in cleanupPlan(items, rule, _now)) item.id,
];

class _Source implements OnlineDownloadSource {
  @override
  Future<ResolvedAudio> resolveDownload(OnlineSong song, String quality) => throw UnimplementedError();
}

OnlineSong _song(String id) =>
    OnlineSong(provider: MusicProvider.netease, id: id, title: 'Song $id', artist: 'Neko');

void main() {
  group('该删哪些', () {
    test('没超就不删；保留的和正在用的占地方但不删', () {
      final items = [
        _item('kept', size: 50, kept: true),
        _item('playing', size: 40, inUse: true),
        _item('a', size: 10),
        _item('b', size: 5, daysAgo: 3),
      ];
      expect(_plan(items, const StorageRule(limit: 105)), isEmpty);
      expect(_plan(items, const StorageRule(limit: 100)), ['a']);
      expect(_plan(items, const StorageRule(limit: 1)), ['a', 'b'], reason: '删光能删的也只能到这');
    });

    test('先删最少用的：次数一样就删最久没用的', () {
      final items = [
        _item('often', uses: 9, daysAgo: 60),
        _item('old', uses: 1, daysAgo: 30),
        _item('recent', uses: 1, daysAgo: 3),
      ];
      expect(_plan(items, const StorageRule(limit: 5)), ['old', 'recent', 'often']);
    });

    test('先删最大的：一样大就删最久没用的', () {
      final items = [
        _item('small', size: 1, daysAgo: 90),
        _item('big', size: 9, daysAgo: 3),
        _item('big and old', size: 9, daysAgo: 30),
      ];
      expect(_plan(items, const StorageRule(limit: 1, order: StorageOrder.largest)), ['big and old', 'big']);
    });

    test('一天内用过的最后才删，两种顺序都一样', () {
      final items = [
        _item('today', size: 9, uses: 1, daysAgo: 0),
        _item('last month', size: 1, uses: 5, daysAgo: 30),
      ];
      for (final order in StorageOrder.values) {
        expect(_plan(items, StorageRule(limit: 9, order: order)), ['last month']);
        expect(_plan(items, StorageRule(limit: 1, order: order)), ['last month', 'today']);
      }
    });

    test('刚下好的文件再超也不删', () {
      final items = [
        _item('today', kind: StorageKind.download, size: 90, daysAgo: 0),
        _item('old', kind: StorageKind.download, size: 10, daysAgo: 9),
      ];
      expect(_plan(items, const StorageRule(limit: 1, order: StorageOrder.largest)), ['old']);
    });

    test('很久没用的先删；删完不超就停', () {
      final items = [
        _item('ancient', size: 5, uses: 50, daysAgo: 91),
        _item('kept', size: 5, daysAgo: 400, kept: true),
        _item('a', size: 5, daysAgo: 20),
        _item('b', size: 5, daysAgo: 10),
      ];
      expect(_plan(items, const StorageRule(idleDays: 90)), ['ancient']);
      expect(_plan(items, const StorageRule(idleDays: 90, limit: 15)), ['ancient']);
      expect(_plan(items, const StorageRule(idleDays: 90, limit: 10)), ['ancient', 'a']);
    });

    test('只有本机一份的不删，也不算进上限', () {
      final items = [_item('mine', size: 500, daysAgo: 400, onlyCopy: true), _item('a', size: 60), _item('b', size: 30)];
      expect(_plan(items, const StorageRule(limit: 90, idleDays: 30)), isEmpty);
      expect(_plan(items, const StorageRule(limit: 80, order: StorageOrder.largest)), ['a']);
    });

    test('不知道什么时候用过的不按时间删', () {
      const item = StorageItem(kind: StorageKind.other, id: 'x', title: 'x', size: 5);
      expect(_plan(const [item], const StorageRule(idleDays: 7)), isEmpty);
    });
  });

  group('记录', () {
    test('规则、标记、存下的文件重开还在', () async {
      final store = MemoryStore();
      final book = StorageBook(store, now: () => _now);
      await book.load();
      book.setRule(StorageKind.music, const StorageRule(limit: 7, order: StorageOrder.largest, idleDays: 30));
      book.keep(StorageKind.music, 'a', true);
      book.touch(StorageKind.wallpaper, 'w');
      book.addSaved('/videos/a.mp4');
      book.recordTidy(StorageKind.music, 3, 99);
      await book.flushed;
      final again = StorageBook(store);
      await again.load();
      expect(again.rule(StorageKind.music), const StorageRule(limit: 7, order: StorageOrder.largest, idleDays: 30));
      expect(again.rule(StorageKind.wallpaper), defaultStorageRules[StorageKind.wallpaper]);
      expect(again.mark(StorageKind.music, 'a').kept, isTrue);
      expect(again.mark(StorageKind.wallpaper, 'w').uses, 1);
      expect(again.saved.single.path, '/videos/a.mp4');
      expect(again.tidied(StorageKind.music)?.count, 3);
    });

    test('半小时内反复用只算一次，时间照样更新', () {
      var now = _now;
      final book = StorageBook(MemoryStore(), now: () => now);
      book.touch(StorageKind.music, 'a');
      now = now.add(const Duration(minutes: 10));
      book.touch(StorageKind.music, 'a');
      expect(book.mark(StorageKind.music, 'a').uses, 1);
      expect(book.mark(StorageKind.music, 'a').used, now.millisecondsSinceEpoch);
      now = now.add(const Duration(hours: 1));
      book.touch(StorageKind.music, 'a');
      expect(book.mark(StorageKind.music, 'a').uses, 2);
    });

    test('东西没了就忘掉标记，标了保留的不忘', () {
      final book = StorageBook(MemoryStore(), now: () => _now)
        ..touch(StorageKind.music, 'gone')
        ..touch(StorageKind.music, 'here')
        ..keep(StorageKind.music, 'unplugged', true)
        ..prune(StorageKind.music, {'here'});
      expect(book.mark(StorageKind.music, 'gone').uses, 0);
      expect(book.mark(StorageKind.music, 'here').uses, 1);
      expect(book.mark(StorageKind.music, 'unplugged').kept, isTrue);
      book.forget(StorageKind.music, {'unplugged'});
      expect(book.mark(StorageKind.music, 'unplugged').kept, isFalse);
    });

    test('记录读坏了不覆盖，也不自动删；重新开始以后才写', () async {
      final store = MemoryStore()..value = '{"version":1,"rules":{"music":{"limit":-1}}}';
      final before = store.value;
      final shelf = MemoryShelf(StorageKind.music, [_item('a', size: 1024 * storageMegabyte)]);
      final storage = StorageController(book: StorageBook(store), shelves: [shelf], now: () => _now);
      await storage.tidy();
      expect(storage.book.readable, isFalse);
      expect(shelf.rows, hasLength(1));
      await storage.setRule(StorageKind.music, const StorageRule(limit: 1));
      expect(shelf.rows, hasLength(1));
      expect(store.value, before);
      storage.restart();
      await storage.settled;
      await storage.book.flushed;
      expect(storage.book.readable, isTrue);
      expect(jsonDecode(store.value!)['version'], 1);
      storage.dispose();
    });
  });

  group('总控制', () {
    late MemoryShelf shelf;
    late StorageController storage;
    late MemoryStore store;
    setUp(() {
      store = MemoryStore();
      shelf = MemoryShelf(StorageKind.wallpaper, [
        _item('a', kind: StorageKind.wallpaper, size: 30),
        _item('b', kind: StorageKind.wallpaper, size: 50, daysAgo: 40),
        _item('shown', kind: StorageKind.wallpaper, size: 20, inUse: true),
      ]);
      storage = StorageController(book: StorageBook(store, now: () => _now), shelves: [shelf], now: () => _now);
    });
    tearDown(() => storage.dispose());

    test('从大到小列出来，带上标记', () async {
      storage.touch(StorageKind.wallpaper, 'a');
      await storage.refresh();
      expect(storage.items(StorageKind.wallpaper)!.map((item) => item.id), ['b', 'a', 'shown']);
      expect(storage.items(StorageKind.wallpaper)![1].uses, 1);
      expect(storage.items(StorageKind.wallpaper)![1].used, _now.millisecondsSinceEpoch);
      expect(storage.total, 100);
    });

    test('手动能删保留的，不能删正在用的；删不掉的如实说', () async {
      await storage.refresh();
      storage.keep(storage.items(StorageKind.wallpaper)!.first, true);
      expect(storage.items(StorageKind.wallpaper)!.first.kept, isTrue);
      expect(await storage.remove(StorageKind.wallpaper, {'b', 'shown'}), 0);
      expect(shelf.rows.map((row) => row.id), ['a', 'shown']);
      expect(storage.book.mark(StorageKind.wallpaper, 'b').kept, isFalse);
      shelf.stuck.add('a');
      expect(await storage.remove(StorageKind.wallpaper, {'a'}), 1);
      expect(storage.items(StorageKind.wallpaper), hasLength(2));
    });

    test('改了规则马上清理，记下删了多少；保留的不动', () async {
      await storage.refresh();
      storage.keep(storage.items(StorageKind.wallpaper)!.first, true);
      await storage.setRule(StorageKind.wallpaper, const StorageRule(limit: 80));
      expect(shelf.rows.map((row) => row.id), ['b', 'shown']);
      expect(storage.book.tidied(StorageKind.wallpaper)?.bytes, 30);
      expect(storage.size(StorageKind.wallpaper), 70);
    });

    test('架子自己记「保留」时听它的，不另记一份', () async {
      shelf.marks = {'b': true};
      await storage.refresh();
      expect(storage.items(StorageKind.wallpaper)!.first.kept, isTrue);
      storage.keep(storage.items(StorageKind.wallpaper)!.first, false);
      storage.keep(storage.items(StorageKind.wallpaper)![1], true);
      expect(shelf.marks, {'b': false, 'a': true});
      expect(storage.book.mark(StorageKind.wallpaper, 'a').kept, isFalse);
      await storage.setRule(StorageKind.wallpaper, const StorageRule(limit: 60));
      expect(shelf.rows.map((row) => row.id), ['a', 'shown']);
    });

    test('没设规则的不去数，也不删', () async {
      await storage.setRule(StorageKind.wallpaper, const StorageRule());
      final counted = shelf.counted;
      await storage.tidy();
      expect(shelf.counted, counted);
      expect(shelf.rows, hasLength(3));
    });
  });

  group('真的文件', () {
    late Directory directory;
    late HttpServer server;
    late AudioCache cache;
    late FakeEngine engine;
    late PlayerController player;
    late DownloadController downloads;
    late MemoryStore downloadStore;
    setUp(() async {
      directory = await Directory.systemTemp.createTemp('neko-storage-test-');
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        request.response.headers.contentType = ContentType('audio', 'mpeg');
        request.response.add(List.filled(int.parse(request.uri.pathSegments.last), 1));
        unawaited(request.response.close());
      });
      cache = AudioCache(directory: Directory('${directory.path}/audio'), store: MemoryStore());
      await cache.setEnabled(true);
      engine = FakeEngine();
      downloadStore = MemoryStore();
      downloads = DownloadController(source: _Source(), store: downloadStore);
      player = PlayerController(engine: engine, store: MemoryStore(), downloads: downloads);
    });
    tearDown(() async {
      cache.dispose();
      await cache.settled;
      player.dispose();
      await server.close(force: true);
      await directory.delete(recursive: true);
    });

    Future<String> save(String id, int size) async {
      cache.remember(_song(id), ResolvedAudio(Uri.parse('http://127.0.0.1:${server.port}/$size'), 'exhigh', size: size));
      await cache.settled;
      return AudioCache.filename(_song(id), 'exhigh');
    }

    test('音乐缓存超过上限就删，正在播放的和刚用过的留着', () async {
      var now = _now;
      final book = StorageBook(MemoryStore(), now: () => now);
      final storage = StorageController(
        book: book,
        shelves: [MusicShelf(cache: cache, player: player)],
        cache: cache,
        now: () => now,
      );
      await storage.setRule(StorageKind.music, const StorageRule(limit: 100));
      expect(cache.capacity, 100);
      final watch = StorageWatch(storage: storage, player: player, cache: cache, tidies: false);
      final first = await save('1', 40), second = await save('2', 40);
      await storage.settled;
      expect(book.mark(StorageKind.music, first).uses, 1, reason: '存下来就算听过一次');
      await player.play([Track.fromOnline(_song('1'))], 0);
      now = DateTime.now().add(const Duration(days: 2));
      final third = await save('3', 40);
      await storage.tidy();
      expect(cache.entries.map((entry) => entry.file), [first, third]);
      expect(File('${cache.directory.path}/$second').existsSync(), isFalse);
      expect(storage.items(StorageKind.music)!.firstWhere((item) => item.id == first).inUse, isTrue);
      expect(await storage.remove(StorageKind.music, {first, third}), 0);
      expect(cache.entries.map((entry) => entry.file), [first]);
      watch.dispose();
      storage.dispose();
    });

    test('下载的歌连歌词一起算；没下完的也列出来；删了记录和文件都没', () async {
      const id = '100-ab';
      final path = '${directory.path}/Neko - Song 1 - $id.mp3';
      await File(path).writeAsBytes(List.filled(30, 1));
      await File('${directory.path}/Neko - Song 1 - $id.lrc').writeAsString('12345');
      await File('${directory.path}/.nekoplayer-200-cd.part').writeAsBytes([1, 2, 3]);
      Map<String, dynamic> task(String id, String phase, String? path) => {
        'id': id,
        'song': _song('1').toJson(),
        'directory': directory.path,
        'quality': 'exhigh',
        'path': path,
        'phase': phase,
        'received': 1,
        'total': 30,
        'lyricsOwned': path != null,
      };
      downloadStore.value = jsonEncode({
        'version': 1,
        'tasks': [
          task(id, 'completed', path),
          task('200-cd', 'paused', null),
          task('300-ef', 'completed', '${directory.path}/missing - 300-ef.mp3'),
        ],
      });
      await downloads.initialize();
      final video = File('${directory.path}/video.mp4');
      await video.writeAsBytes(List.filled(99, 1));
      final book = StorageBook(MemoryStore())
        ..addSaved(video.path)
        ..addSaved('${directory.path}/deleted.mp4')
        ..addSaved('/not-mounted/${directory.path.hashCode}/movie.mp4');
      final storage = StorageController(
        book: book,
        shelves: [DownloadShelf(book: book, player: player)],
      );
      await storage.refresh();
      expect(storage.items(StorageKind.download)!.map((item) => (item.id, item.size)), [
        ('file:${video.path}', 99),
        ('song:$id', 35),
        ('song:200-cd', 3),
      ]);
      expect(book.saved, hasLength(2), reason: '用户自己删掉的不再记，没插上的硬盘先记着');

      await player.importDownload(downloads.tasks.first, play: true);
      await storage.refresh();
      expect(storage.items(StorageKind.download)![1].inUse, isTrue);
      expect(await storage.remove(StorageKind.download, {'song:$id', 'song:200-cd', 'file:${video.path}'}), 0);
      expect(File(path).existsSync(), isTrue, reason: '正在播放');
      expect(video.existsSync(), isFalse);
      expect(downloads.tasks.map((task) => task.id), [id, '300-ef']);
      expect(File('${directory.path}/.nekoplayer-200-cd.part').existsSync(), isFalse);

      await player.play([Track.fromOnline(_song('9'))], 0);
      await storage.refresh();
      expect(await storage.remove(StorageKind.download, {'song:$id'}), 0);
      expect(File(path).existsSync(), isFalse);
      expect(File('${directory.path}/Neko - Song 1 - $id.lrc').existsSync(), isFalse);
      storage.dispose();
    });

    test('壁纸：正在用的不删，只有本机一份的不自动删，保留记在壁纸库那边', () async {
      final rig = WallpaperRig();
      final cache = rig.cache();
      await cache.load();
      Future<void> put(String id, {WallpaperSource source = WallpaperSource.site}) async {
        final item = Wallpaper(id: id, source: source, width: 1920, height: 1080);
        await cache.put(item, cache.partFile(item)..writeAsBytesSync([1, 2, 3]));
      }

      await put('site-sea');
      await put('site-old');
      await put('local-own', source: WallpaperSource.local);
      cache.use({'site-sea'});
      final storage = StorageController(book: StorageBook(MemoryStore()), shelves: [WallpaperShelf(cache)]);
      await storage.refresh();
      StorageItem item(String id) => storage.items(StorageKind.wallpaper)!.singleWhere((item) => item.id == id);
      expect(item('site-sea').inUse, isTrue);
      expect(item('local-own').onlyCopy, isTrue);
      expect(File(item('site-old').path!).existsSync(), isTrue);
      expect(WallpaperShelf(cache).keep(item('site-old'), true), isTrue);
      await pumpEventQueue();
      expect(cache['site-old']!.kept, isTrue);
      await storage.remove(StorageKind.wallpaper, {'site-sea', 'site-old'});
      expect([for (final entry in cache.items) entry.id]..sort(), ['local-own', 'site-sea']);
      storage.dispose();
      cache.dispose();
      rig.clean();
    });

    test('其他缓存只碰自己的文件夹', () async {
      final root = Directory('${directory.path}/cache');
      await File('${root.path}/updates/new.deb').create(recursive: true).then((file) => file.writeAsBytes([1, 2, 3]));
      await File('${root.path}/WebKitCache/v/1').create(recursive: true).then((file) => file.writeAsBytes([1, 2]));
      await File('${root.path}/nekoplayer-thumbs/k').create(recursive: true).then((file) => file.writeAsBytes([1]));
      await File('${root.path}/unrelated').writeAsBytes([1]);
      final storage = StorageController(
        book: StorageBook(MemoryStore()),
        shelves: [
          OtherShelf(cacheDirectory: () async => root, webCaches: [Directory('${root.path}/WebKitCache')]),
        ],
      );
      await storage.refresh();
      expect(storage.items(StorageKind.other)!.map((item) => (item.id, item.size)), [('updates', 3), ('web', 2), ('thumbs', 1)]);
      expect(await storage.remove(StorageKind.other, {'updates', 'web', 'thumbs'}), 0);
      expect(storage.items(StorageKind.other), isEmpty);
      expect(File('${root.path}/unrelated').existsSync(), isTrue);
      storage.dispose();
    });

    test('账户：只列登录过的，退出一个不影响别的', () async {
      final accounts = AccountStore();
      await accounts.initialize();
      await accounts.update(netease: {'MUSIC_U': 'secret-cookie-value'});
      await accounts.update(kugou: {'token': 'abc', 'userid': '12'}, platform: 1);
      final site = SiteController(accounts: accounts, player: player);
      final storage = StorageController(
        book: StorageBook(MemoryStore()),
        shelves: [AccountShelf(accounts: accounts, site: site)],
      );
      await storage.refresh();
      expect({for (final item in storage.items(StorageKind.account)!) item.id}, {'netease', 'kugou1'});
      final device = accounts.kugou(1)['KUGOU_API_GUID'];
      expect(await storage.remove(StorageKind.account, {'kugou1'}), 0);
      expect(accounts.kugouLoggedIn(1), isFalse);
      expect(accounts.kugou(1)['KUGOU_API_GUID'], device);
      expect(accounts.neteaseLoggedIn, isTrue);
      expect(await storage.remove(StorageKind.account, {'netease'}), 0);
      expect(accounts.neteaseLoggedIn, isFalse);
      storage.dispose();
      site.dispose();
    });
  });
}
