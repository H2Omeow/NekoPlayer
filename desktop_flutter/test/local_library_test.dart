import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/cloud/cloud_transfers.dart';
import 'package:nekoplayer_desktop/data/media_probe.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/local_media.dart';
import 'package:nekoplayer_desktop/local/local_library.dart';
import 'package:nekoplayer_desktop/local/media_walker.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:path/path.dart' as paths;

import 'fakes.dart';

void main() {
  late Directory directory;
  late MemoryStore store;
  late LocalLibrary library;
  late List<String> read;
  Duration length = const Duration(minutes: 3);
  Completer<void>? hold;

  Future<LocalMedia> probe(String path, int size) async {
    read.add(path.split(Platform.pathSeparator).last);
    if (hold case final hold?) await hold.future;
    final media = await describeMedia(path, size, {
      'format': {'duration': '${length.inSeconds}'},
    });
    return media;
  }

  LocalLibrary create({List<String> disk = const []}) =>
      LocalLibrary(store: store, probe: probe, diskRoots: () => disk);

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('neko-local-');
    store = MemoryStore();
    read = [];
    length = const Duration(minutes: 3);
    hold = null;
    library = create();
    await library.load();
  });
  tearDown(() async {
    library.dispose();
    await directory.delete(recursive: true);
  });

  Future<File> put(String name, [String? content]) async {
    final file = File(paths.normalize('${directory.path}/$name'));
    await file.parent.create(recursive: true);
    return file.writeAsString(content ?? 'content of $name');
  }

  Future<String> fingerprint(File file) => mediaFingerprint(file);

  test('files that only exist in OneDrive are left alone', () {
    expect(isCloudOnly(0x20), isFalse);
    expect(isCloudOnly(0x400020), isTrue);
    expect(isCloudOnly(0x1020), isTrue);
    expect(isCloudOnly(0xFFFFFFFF), isFalse);
  });

  test('finds music and videos, skips hidden folders, code and other files', () async {
    await put('猫 - 夜曲.mp3');
    await put('专辑/一.flac');
    await put('电影.mkv');
    await put('笔记.txt');
    await put('.cache/临时.mp3');
    await put('node_modules/a/提示音.wav');
    await put('src/index.ts', 'export const answer = 42;');
    final result = await library.addFolder(directory.path);
    expect(library.music.map((file) => file.media.title), unorderedEquals(['夜曲', '一']));
    expect(library.videos.single.media.title, '电影');
    expect((result!.added, result.removed), (3, 0));
    expect(library.scanning, isFalse);
  });

  test('scanning again only reads what changed', () async {
    final first = await put('一.mp3');
    await put('二.mp3');
    await library.addFolder(directory.path);
    expect(read, hasLength(2));
    read.clear();
    await library.scan();
    expect(read, isEmpty);

    await first.writeAsString('改过了，变长了');
    await File('${directory.path}/二.mp3').delete();
    await put('三.mp3');
    final result = await library.scan();
    expect(read, unorderedEquals(['一.mp3', '三.mp3']));
    expect((result!.added, result.removed), (1, 1));
    expect(library.music.map((file) => file.media.name), unorderedEquals(['一.mp3', '三.mp3']));
  });

  test('a restart keeps the index, so nothing is read twice', () async {
    await put('一.mp3');
    await library.addFolder(directory.path);
    await library.saved;
    read.clear();
    final next = create();
    addTearDown(next.dispose);
    await next.load();
    expect(next.folders, [directory.path]);
    expect(next.music.single.media.title, '一');
    await next.scan();
    expect(read, isEmpty);
  });

  test('a long scan is saved along the way', () async {
    await put('一.mp3');
    await put('二.mp3');
    final gate = Completer<void>();
    var reads = 0;
    final slow = LocalLibrary(
      store: store,
      diskRoots: () => const [],
      saveEvery: Duration.zero,
      probe: (path, size) async {
        if (++reads == 2) await gate.future;
        return describeMedia(path, size, null);
      },
    );
    addTearDown(slow.dispose);
    await slow.load();
    final scan = slow.addFolder(directory.path);
    while (!(store.value ?? '').contains('.mp3')) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(slow.scanning, isTrue);
    final saved = jsonDecode(store.value!) as Map<String, dynamic>;
    expect(saved['files'], hasLength(1));
    expect(saved['folders'], [directory.path]);
    gate.complete();
    expect((await scan)!.added, 2);
  });

  test('a broken index starts over instead of failing', () async {
    store.value = '{oops';
    final next = create();
    addTearDown(next.dispose);
    await next.load();
    expect(next.music, isEmpty);
    await put('一.mp3');
    await next.addFolder(directory.path);
    expect(next.music, hasLength(1));
  });

  test('cancelling stops reading, keeps what was read and allows another scan', () async {
    for (var i = 0; i < 12; i++) {
      await put('$i.mp3');
    }
    hold = Completer();
    final scan = library.addFolder(directory.path);
    while (read.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    library.cancel();
    expect(library.scanning, isFalse);
    hold!.complete();
    expect(await scan, isNull);
    expect(library.scanning, isFalse);
    expect(read.length, lessThan(12));
    hold = null;
    await library.scan();
    expect(library.music, hasLength(12));
  });

  test('a folder that is gone keeps its files and is reported', () async {
    await put('盘/一.mp3');
    final drive = Directory(paths.join(directory.path, '盘'));
    await library.addFolder(drive.path);
    await drive.rename('${directory.path}/拔掉了');
    final result = await library.scan();
    expect(result!.unreadable, [drive.path]);
    expect(library.music, hasLength(1));
  });

  test('a whole disk scan leaves out short sounds and remembers them', () async {
    await put('游戏/跳.wav');
    length = const Duration(seconds: 2);
    final disk = create(disk: [directory.path]);
    addTearDown(disk.dispose);
    await disk.addWholeDisk();
    expect(disk.music, isEmpty);
    read.clear();
    await disk.scan();
    expect(read, isEmpty);
    // 自己选的文件夹，多短都收
    await disk.addFolder(paths.join(directory.path, '游戏'));
    expect(disk.music, hasLength(1));
    disk.removeWholeDisk();
    expect(disk.music, hasLength(1));
    disk.removeFolder(paths.join(directory.path, '游戏'));
    expect(disk.music, isEmpty);
    expect(disk.hasSources, isFalse);
  });

  group('with a player', () {
    late PlayerController player;
    late FakeEngine engine;

    setUp(() async {
      engine = FakeEngine();
      player = PlayerController(engine: engine, store: MemoryStore());
      await player.initialize();
      player.setFadePlayback(enabled: false);
      await library.connect(player);
    });
    tearDown(() => player.dispose());

    /// 别的设备同步来的歌。
    Future<Track> fromElsewhere(String content, {String cloudId = ''}) async {
      final other = await put('../${paths.basename(directory.path)}-other.mp3', content);
      final hash = await fingerprint(other);
      await other.delete();
      final track = Track.fromLocal(
        LocalMedia(fingerprint: hash, name: '别处的名字.mp3', size: content.length, title: '同一首', cloudId: cloudId),
        synced: true,
      );
      player.tracks = [...player.tracks, track];
      player.playlists = [LocalPlaylist(id: 'p', name: '歌单', paths: [track.path])];
      return track;
    }

    test('imported files are identified and sync once they are known', () async {
      final touched = <String>[];
      player.addSectionListener(touched.add);
      final audio = await put('猫 - 夜曲.mp3');
      await player.importFiles([audio.path]);
      expect(player.tracks.single.artist, '猫');
      player.toggleFavorite(player.tracks.single);
      touched.clear();
      await library.identify([audio.path]);
      final track = player.tracks.single;
      expect(track.path, audio.path);
      expect(track.local!.fingerprint, await fingerprint(audio));
      expect(track.syncable, isTrue);
      expect(touched, ['favorites']);
      expect(library.music.single.media.title, '夜曲');
      expect(library.trackOf(library.music.single).path, audio.path);
    });

    test('songs from another device are found by content after a scan', () async {
      final track = await fromElsewhere('相同的内容');
      expect(player.missing, [track]);
      expect(library.takeUnasked(), [track]);
      expect(library.takeUnasked(), isEmpty);
      expect(await player.findFile(track), isNull);

      await put('子目录/改过名.mp3', '相同的内容');
      final result = await library.addFolder(directory.path);
      expect(result!.matched, 1);
      expect(player.missing, isEmpty);
      expect(await player.findFile(track), endsWith('改过名.mp3'));
      await player.play([track], 0);
      expect(engine.currentPath, track.path);
      expect(player.error, isNull);
    });

    test('a missing song explains itself instead of playing', () async {
      final track = await fromElsewhere('没有这个文件');
      await player.play([track], 0);
      expect(engine.playing, isFalse);
      expect(player.error, contains('这台电脑上没有这个文件'));
    });

    test('importing the same file joins the synced song instead of doubling it', () async {
      final track = await fromElsewhere('相同的内容');
      player.favorites = {track.path};
      final audio = await put('导入的.mp3', '相同的内容');
      await player.importFiles([audio.path]);
      await library.identify([audio.path]);
      expect(player.tracks.map((track) => track.path), [audio.path]);
      expect(player.favorites, {audio.path});
      expect(player.playlists.single.paths, [audio.path]);
      expect(player.tracks.single.synced, isTrue);
    });

    test('retagging a file on this computer keeps playlists working', () async {
      final audio = await put('一.mp3', '原来的');
      await library.addFolder(directory.path);
      final track = library.trackOf(library.music.single);
      player.toggleFavorite(track);
      await audio.writeAsString('改了标签以后');
      await library.scan();
      expect(await player.findFile(track), audio.path);
      expect(player.isMissing(track), isFalse);
    });

    test('sends a file to the cloud and fetches one that is missing', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final base = 'http://127.0.0.1:${server.port}';
      const content = '云存储里的内容';
      final data = utf8.encode(content);
      server.listen((request) async {
        await request.drain<void>();
        final path = request.uri.path;
        Object? body = <String, Object>{};
        if (path.endsWith('/chunk')) {
          body = {
            'url': '$base/object',
            'range': 'bytes=0-${data.length - 1}',
            'start': 0,
            'end': data.length - 1,
            'size': data.length,
          };
        } else if (path == '/object') {
          request.response.statusCode = 206;
          request.response.add(data);
          return request.response.close();
        } else if (path == '/files/upload-url') {
          // 上传会话的编号，和传好以后的文件编号不是同一个
          body = {'fileId': 'p-1', 'uploadUrl': '$base/put'};
        } else if (path == '/files/complete') {
          body = {'id': 'cloud-1'};
        }
        request.response.headers.set('etag', '"e"');
        request.response.write(jsonEncode({'code': 0, 'data': body}));
        await request.response.close();
      });
      final transfers = CloudTransfers(
        client: CloudFilesClient(token: () => 't', baseUrl: base),
        store: MemoryStore(),
      );
      Future<void> settle() async {
        for (var i = 0; i < 200 && transfers.activeCount > 0; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }

      await put('一.mp3');
      await library.addFolder(directory.path);
      player.toggleFavorite(library.trackOf(library.music.single));
      expect(await library.sendToCloud(transfers, library.music), 1);
      expect(library.isSending(library.music.single.media.fingerprint), isTrue);
      await settle();
      expect(transfers.tasks.single.error, isNull);
      expect(library.music.single.media.cloudId, 'cloud-1');
      expect(player.tracks.single.local!.cloudId, 'cloud-1');

      final wanted = await fromElsewhere(content, cloudId: 'cloud-2');
      expect(await player.findFile(wanted), isNull);
      final fresh = Track.fromLocal(
        LocalMedia(
          fingerprint: wanted.local!.fingerprint,
          name: '取回来.mp3',
          size: data.length,
          cloudId: 'cloud-2',
        ),
      );
      expect(library.fetchFromCloud(transfers, [fresh], '${directory.path}/下载'), 1);
      await settle();
      expect(await player.findFile(wanted), endsWith('取回来.mp3'));
      expect(library.isFetching(wanted.local!.fingerprint), isFalse);
    });
  });
}
