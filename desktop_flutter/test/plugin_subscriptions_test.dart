import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/library_store.dart';
import 'package:nekoplayer_desktop/data/native_music_catalog.dart';
import 'package:nekoplayer_desktop/data/plugin_subscriptions.dart';
import 'package:nekoplayer_desktop/data/plugins/plugin_runtime.dart';
import 'package:nekoplayer_desktop/data/plugins/plugin_integrity.dart';
import 'package:nekoplayer_desktop/domain/music_plugin.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';

class MemoryStore implements LibraryStore {
  String? value;
  bool fail = false;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async {
    if (fail) throw const FileSystemException('storage unavailable');
    value = next;
  }
}

class FixtureRuntime implements PluginScriptRuntime {
  @override
  Future<Map<String, dynamic>> inspect(
    String script,
    Uri url, {
    String? format,
  }) async => {
    'format': format ?? 'baka',
    'platform': 'Fixture',
    'capabilities': ['search', 'getMediaSource'],
  };
  @override
  Future<Object?> invoke(
    MusicPluginSource source,
    String method,
    List<Object?> args,
  ) async => source.lx ? 'https://audio.example/lx.mp3' : null;
}

Future<String> bundled() =>
    File('../shared_assets/assets/music_plugins/animemusic.json').readAsString();

void main() {
  test('script checksums accept hex and base64 and reject modifications', () {
    const digest = 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad';
    verifyPluginChecksum('abc', digest);
    verifyPluginChecksum('abc', 'sha256-ungWv48Bz+pBQUDeXa4iI7ADYaOWF3qctBD/YfIAFa0=');
    expect(() => verifyPluginChecksum('modified', digest), throwsFormatException);
    expect(() => verifyPluginChecksum('abc', 123), throwsFormatException);
  });

  test(
    'local native scripts and JSON URL arrays round trip without executing native metadata',
    () async {
      final store = MemoryStore();
      final subscriptions = PluginSubscriptions(
        store: store,
        bundled: bundled,
        runtime: FixtureRuntime(),
        loader: (_) async => 'module.exports={platform:"Fixture"}',
      );
      addTearDown(subscriptions.dispose);
      await subscriptions.initialize();
      final meta = {
        'format': 'animemusic/1',
        'platform': 'all',
        'platforms': ['kg', 'wy'],
        'name': '聚合测试',
        'api': 'https://example.test/v1',
        'capabilities': ['search'],
      };
      final local = await subscriptions.previewText(
        'const META = ${jsonEncode(meta)};',
        Uri.file('/tmp/plugin.js'),
      );
      await subscriptions.save(local);
      final source = local.sources.single;
      expect(source.supportedPlatforms, ['kg', 'wy']);
      expect(source.api.path, '/v1/index.php');
      final requests = <String>[];
      final catalog = NativeMusicCatalog(
        subscriptions: subscriptions,
        transport: (request) async {
          final platform = request.uri.queryParameters['platform']!;
          requests.add(platform);
          return {
            'code': 200,
            'data': [
              {'id': '1', 'title': platform},
            ],
            'isEnd': true,
          };
        },
      );
      final songs = (await catalog.searchPlugin(source, '歌', 1)).songs;
      expect(requests, ['kg', 'wy']);
      expect(songs.map((song) => song.key).toSet(), hasLength(2));
      final external = await subscriptions.previewText(
        '["https://example.test/a.js"]',
        Uri.parse('https://example.test/sub.json'),
      );
      expect(external.sources.single.format, 'baka');
      final restored = PluginSubscriptions(
        store: store,
        bundled: bundled,
        runtime: FixtureRuntime(),
      );
      addTearDown(restored.dispose);
      await restored.initialize();
      expect(restored.readable, isTrue);
      expect(restored.sources.last.supportedPlatforms, ['kg', 'wy']);
    },
  );

  test(
    'updates preserve variables; failed persistence preserves active state',
    () async {
      final store = MemoryStore();
      final subscriptions = PluginSubscriptions(
        store: store,
        bundled: bundled,
        runtime: FixtureRuntime(),
      );
      addTearDown(subscriptions.dispose);
      await subscriptions.initialize();
      final url = Uri.parse('https://example.test/plugin.js');
      final imported = await subscriptions.previewText(
        'module.exports={platform:"Fixture"}',
        url,
      );
      await subscriptions.save(imported);
      await subscriptions.configure(imported.sources.single, {
        'token': 'configured',
      });
      await subscriptions.save(imported);
      expect(subscriptions.sources.last.variables, {'token': 'configured'});
      store.fail = true;
      await expectLater(
        subscriptions.setEnabled(imported, false),
        throwsA(isA<FileSystemException>()),
      );
      expect(subscriptions.sources.last.id, imported.sources.single.id);
      store.fail = false;
      await subscriptions.setEnabled(imported, false);
      final catalog = NativeMusicCatalog(subscriptions: subscriptions);
      expect(
        () => catalog.searchPlugin(imported.sources.single, '歌', 1),
        throwsA(isA<MusicSearchException>()),
      );
    },
  );

  Future<PluginSubscriptions> open(MemoryStore store) async {
    final subscriptions = PluginSubscriptions(store: store, bundled: bundled, runtime: FixtureRuntime());
    addTearDown(subscriptions.dispose);
    await subscriptions.initialize();
    return subscriptions;
  }

  test('the built-in service is gone: its subscription starts off, but stays on if the user turns it on', () async {
    final store = MemoryStore();
    final fresh = await open(store);
    expect(fresh.subscriptions.single.enabled, isFalse);
    expect(fresh.sources, isEmpty);

    // 1.8.3 存下的都是开着的，也没有这个标记
    await fresh.setEnabled(fresh.subscriptions.single, true);
    final chosen = store.value!;
    store.value = jsonEncode((jsonDecode(chosen) as Map<String, dynamic>)..remove('gatewayOff'));
    expect((await open(store)).subscriptions.single.enabled, isFalse);

    store.value = chosen;
    expect((await open(store)).sources, hasLength(7));
  });

  test('songs saved from the built-in sources play through the platforms themselves while it is off', () async {
    const hash = 'ABCDEF0123456789ABCDEF0123456789';
    OnlineSong saved(MusicProvider provider, String id) => OnlineSong(
      provider: provider,
      id: id,
      title: '夜曲',
      artist: '周杰伦',
      albumAudioId: '32100650',
    );
    final store = MemoryStore();
    final subscriptions = await open(store);
    final requests = <CatalogRequest>[];
    final catalog = NativeMusicCatalog(
      subscriptions: subscriptions,
      initializeSessions: false,
      transport: (request) async {
        requests.add(request);
        return switch (request.uri.path) {
          '/eapi/song/music/detail/get' => {
            'code': 200,
            'data': {
              'h': {'size': 9},
            },
          },
          '/eapi/song/enhance/player/url/v1' => {
            'code': 200,
            'data': [
              {'url': 'https://audio.example/netease.mp3', 'level': 'exhigh'},
            ],
          },
          '/v2/get_res_privilege/lite' => {
            'status': 1,
            'data': [
              {
                'quality': '320',
                'hash': hash,
                'publish': 1,
                'info': {'filesize': 9},
              },
            ],
          },
          '/v5/url' => {
            'status': 1,
            'url': ['https://audio.example/kugou.mp3'],
          },
          '/v1/index.php/music/url' => {'code': 200, 'url': 'https://audio.example/gateway.mp3', 'quality': '320k'},
          _ => throw StateError('${request.uri}'),
        };
      },
    );
    Future<String> play(OnlineSong song) async => (await catalog.resolve(song)).uri.path;

    final netease = saved(MusicProvider.gatewayNetease, '347230');
    expect(await play(netease), '/netease.mp3');
    expect(netease.key, 'animemusic-wy:347230', reason: '歌自己记的来源不变');
    expect(await play(saved(MusicProvider.gatewayKugou, hash)), '/kugou.mp3');
    expect(requests.last.uri.queryParameters['album_audio_id'], '32100650');

    // 没有官方接口，或者编号不是那个平台的
    final gone = throwsA(isA<MusicSearchException>().having((e) => e.message, '原因', contains('内置音源的服务已经停了')));
    final tencent = saved(MusicProvider.gatewayTencent, '003abc');
    await expectLater(catalog.resolve(tencent), gone);
    await expectLater(catalog.downloadable(tencent), gone);
    await expectLater(catalog.resolve(saved(MusicProvider.gatewayNetease, 'abc')), gone);
    await expectLater(catalog.resolve(saved(MusicProvider.gatewayKugou, '12')), gone);

    // 自己装的脚本音源支持这个平台就照样能放
    await subscriptions.save(
      MusicSubscription(
        url: Uri.parse('https://example.test/lx.js'),
        sources: [
          MusicPluginSource.fromScript(
            {
              'format': 'lx',
              'platform': 'LX',
              'capabilities': <String>[],
              'sources': {
                'tx': {
                  'actions': ['musicUrl'],
                  'qualitys': ['320k'],
                },
              },
            },
            Uri.parse('https://example.test/lx.js'),
            'script',
          ),
        ],
      ),
    );
    expect(await play(tencent), '/lx.mp3');

    // 用户自己又把它打开，就还走原来的接口
    await subscriptions.setEnabled(subscriptions.subscriptions.firstWhere((item) => item.builtin), true);
    expect(await play(netease), '/gateway.mp3');
  });

  test(
    'corrupt persistence remains untouched and subscriptions cannot be written',
    () async {
      final store = MemoryStore()..value = '{broken';
      final subscriptions = PluginSubscriptions(
        store: store,
        bundled: bundled,
        runtime: FixtureRuntime(),
      );
      addTearDown(subscriptions.dispose);
      await subscriptions.initialize();
      expect(subscriptions.readable, isFalse);
      expect(subscriptions.subscriptions.single.sources, hasLength(7));
      await expectLater(
        subscriptions.setEnabled(subscriptions.subscriptions.single, false),
        throwsStateError,
      );
      expect(store.value, '{broken');
      expect(
        () => subscriptionUri('file://remote/plugin.js'),
        throwsFormatException,
      );
      expect(
        () => subscriptionUri('https://user:password@example.test/plugin.js'),
        throwsFormatException,
      );
    },
  );
}
