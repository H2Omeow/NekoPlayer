import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/update/update_checker.dart';
import 'package:nekoplayer_desktop/update/update_controller.dart';
import 'package:nekoplayer_desktop/ui/settings/update_dialog.dart';

import 'fakes.dart';

/// 记录每次请求的假 HTTP 客户端；[handler] 按请求地址给出响应或抛出异常。
class FakeTransport {
  FakeTransport(this.handler);

  final FutureOr<UpdateHttpResponse> Function(Uri uri, bool followRedirects)
  handler;
  final requests = <({Uri uri, Map<String, String> headers, bool follow})>[];

  Future<UpdateHttpResponse> call(
    Uri uri,
    Map<String, String> headers, {
    bool followRedirects = true,
  }) async {
    requests.add((uri: uri, headers: headers, follow: followRedirects));
    return handler(uri, followRedirects);
  }

  List<String> get urls => [for (final r in requests) r.uri.toString()];
}

const _api = latestReleaseApi;
const _page = latestReleasePage;

Map<String, Object?> _releaseJson({String tag = 'v1.6.0'}) => {
  'tag_name': tag,
  'name': 'NekoPlayer ${tag.substring(1)}',
  'body': '# NekoPlayer $tag\n\n- **修复**：若干问题',
  'html_url': 'https://github.com/H2Omeow/NekoPlayer/releases/tag/$tag',
  'published_at': '2026-12-20T08:00:00Z',
  'assets': [
    for (final name in [
      'NekoPlayer-$tag-linux-x64.deb',
      'NekoPlayer-$tag-windows-arm64-setup.exe',
      'NekoPlayer-$tag-windows-x64-setup.exe',
    ])
      {
        'name': name,
        'browser_download_url':
            'https://github.com/H2Omeow/NekoPlayer/releases/download/$tag/$name',
        'size': 1234,
      },
    {'name': 'broken'},
  ],
};

UpdateHttpResponse _json(Object value) =>
    UpdateHttpResponse(200, jsonEncode(value));

void main() {
  group('版本比较', () {
    test('去掉 v 前缀和构建号', () {
      expect(normalizeVersion('v1.5.3'), '1.5.3');
      expect(normalizeVersion('1.5.2+41'), '1.5.2');
      expect(normalizeVersion(' V2.0 '), '2.0');
      expect(normalizeVersion('1.4.9-fix+38'), '1.4.9-fix');
    });

    test('按数字逐段比较', () {
      expect(compareVersions('1.10.0', '1.9.9'), greaterThan(0));
      expect(compareVersions('v1.5.3', '1.5.2+41'), greaterThan(0));
      expect(compareVersions('v1.5.2', '1.5.2+41'), 0);
      expect(compareVersions('1.5', '1.5.0'), 0);
      expect(compareVersions('1.5.0.1', '1.5'), greaterThan(0));
      expect(compareVersions('2.0.0', '10.0.0'), lessThan(0));
      expect(isNewerVersion('1.5.1', '1.5.2'), isFalse);
    });

    test('-fix 是之后的修复版，-pre 是之前的预览版', () {
      expect(compareVersions('1.4.9-fix', '1.4.9'), greaterThan(0));
      expect(compareVersions('1.2.4-fix.2', '1.2.4-fix'), greaterThan(0));
      expect(compareVersions('1.5.0', '1.4.9-fix'), greaterThan(0));
      expect(compareVersions('1.2.0-pre.2', '1.2.0'), lessThan(0));
      expect(compareVersions('1.2.0-pre.3', '1.2.0-pre.2'), greaterThan(0));
    });
  });

  group('发布信息与安装包', () {
    final release = ReleaseInfo.fromJson(_releaseJson());

    test('解析接口 JSON', () {
      expect(release.tagName, 'v1.6.0');
      expect(release.version, '1.6.0');
      expect(release.name, 'NekoPlayer 1.6.0');
      expect(release.body, contains('若干问题'));
      expect(release.htmlUrl, endsWith('/releases/tag/v1.6.0'));
      expect(release.publishedAt, DateTime.utc(2026, 12, 20, 8));
      expect(release.assets, hasLength(3));
      expect(release.assets.first.size, 1234);
      expect(release.source, UpdateSource.github);
    });

    test('缺少 tag 或发布页地址时报格式错误', () {
      expect(
        () => ReleaseInfo.fromJson({'html_url': 'x'}),
        throwsFormatException,
      );
      expect(
        () => ReleaseInfo.fromJson({'tag_name': 'v1'}),
        throwsFormatException,
      );
      expect(() => ReleaseInfo.fromJson('[]'), throwsFormatException);
    });

    test('Windows 按架构选 setup.exe，Linux 和找不到时打开发布页', () {
      expect(
        installerAsset(release, UpdateTarget.windowsX64)!.name,
        'NekoPlayer-v1.6.0-windows-x64-setup.exe',
      );
      expect(
        installerAsset(release, UpdateTarget.windowsArm64)!.name,
        'NekoPlayer-v1.6.0-windows-arm64-setup.exe',
      );
      expect(installerAsset(release, UpdateTarget.linux), isNull);
      expect(
        updateDownloadUri(release, UpdateTarget.linux).toString(),
        release.htmlUrl,
      );
      final bare = ReleaseInfo(tagName: 'v1.6.0', htmlUrl: release.htmlUrl);
      expect(installerAsset(bare, UpdateTarget.windowsX64), isNull);
      expect(
        updateDownloadUri(bare, UpdateTarget.windowsX64).toString(),
        release.htmlUrl,
      );
    });

    test('下载地址默认走检查成功的源，也可以指定别的源', () {
      final viaMirror = release.withSource(UpdateSource.ghProxyCom);
      expect(
        updateDownloadUri(viaMirror, UpdateTarget.windowsX64).toString(),
        'https://gh-proxy.com/https://github.com/H2Omeow/NekoPlayer/releases/download/v1.6.0/NekoPlayer-v1.6.0-windows-x64-setup.exe',
      );
      expect(
        updateDownloadUri(
          viaMirror,
          UpdateTarget.linux,
          via: UpdateSource.ghfastTop,
        ).toString(),
        'https://ghfast.top/https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.6.0',
      );
      expect(
        updateDownloadUri(
          viaMirror,
          UpdateTarget.windowsArm64,
          via: UpdateSource.github,
        ).toString(),
        'https://github.com/H2Omeow/NekoPlayer/releases/download/v1.6.0/NekoPlayer-v1.6.0-windows-arm64-setup.exe',
      );
    });

    test('只有 tag 时按命名规则拼出发布页和安装包地址', () {
      final built = ReleaseInfo.fromTag(
        'v1.6.1',
        source: UpdateSource.ghfastTop,
      );
      expect(
        built.htmlUrl,
        'https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.6.1',
      );
      expect(built.publishedAt, isNull);
      expect(
        installerAsset(built, UpdateTarget.windowsArm64)!.downloadUrl,
        'https://github.com/H2Omeow/NekoPlayer/releases/download/v1.6.1/NekoPlayer-v1.6.1-windows-arm64-setup.exe',
      );
      expect(
        updateDownloadUri(built, UpdateTarget.windowsX64).toString(),
        'https://ghfast.top/https://github.com/H2Omeow/NekoPlayer/releases/download/v1.6.1/NekoPlayer-v1.6.1-windows-x64-setup.exe',
      );
    });
  });

  group('镜像', () {
    test('镜像地址 = 前缀 + 完整的 GitHub 地址', () {
      expect(UpdateSource.github.wrap(_api).toString(), _api);
      expect(
        UpdateSource.ghProxyCom.wrap(_api).toString(),
        'https://gh-proxy.com/https://api.github.com/repos/H2Omeow/NekoPlayer/releases/latest',
      );
      expect(
        UpdateSource.ghfastTop.wrap(_page).toString(),
        'https://ghfast.top/https://github.com/H2Omeow/NekoPlayer/releases/latest',
      );
    });

    test('自定义前缀必须是 http(s)://，自动补结尾的 /', () {
      expect(
        normalizeMirrorPrefix('https://mirror.example'),
        'https://mirror.example/',
      );
      expect(
        normalizeMirrorPrefix(' HTTP://m.example/gh/ '),
        'http://m.example/gh/',
      );
      expect(normalizeMirrorPrefix('https://m.example/'), 'https://m.example/');
      expect(normalizeMirrorPrefix('mirror.example'), isNull);
      expect(normalizeMirrorPrefix('ftp://mirror.example'), isNull);
      expect(normalizeMirrorPrefix('https://'), isNull);
      expect(normalizeMirrorPrefix('https://a b.example'), isNull);
      expect(normalizeMirrorPrefix(''), isNull);
    });

    test('按设置得到要尝试的源', () {
      expect(updateSourcesFor('auto', ''), UpdateSource.builtins);
      expect(
        updateSourcesFor('auto', 'https://m.example/'),
        UpdateSource.builtins,
      );
      expect(updateSourcesFor('ghfast.top', ''), [UpdateSource.ghfastTop]);
      expect(updateSourcesFor('github', ''), [UpdateSource.github]);
      expect(updateSourcesFor('custom', 'https://m.example'), [
        const UpdateSource.custom('https://m.example/'),
      ]);
      expect(updateSourcesFor('custom', ''), UpdateSource.builtins);
      expect(updateSourcesFor('unknown', ''), UpdateSource.builtins);
      expect(downloadSourcesFor(''), UpdateSource.builtins);
      expect(
        downloadSourcesFor('https://m.example/').last.prefix,
        'https://m.example/',
      );
    });

    test('从发布页跳转地址里读 tag', () {
      expect(
        tagFromReleaseUrl(
          '/https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.2.3',
        ),
        'v1.2.3',
      );
      expect(
        tagFromReleaseUrl(
          'https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.4.9-fix?x=1#top',
        ),
        'v1.4.9-fix',
      );
      expect(
        tagFromReleaseUrl('https://github.com/o/r/releases/tag/v1%2B2'),
        'v1+2',
      );
      expect(
        tagFromReleaseUrl('https://github.com/o/r/releases/latest'),
        isNull,
      );
      expect(tagFromReleaseUrl('https://github.com/o/r/releases/tag/'), isNull);
    });
  });

  group('UpdateChecker', () {
    test('直连：带 Accept 和 UA、不带凭据，解析接口 JSON', () async {
      final transport = FakeTransport((uri, _) => _json(_releaseJson()));
      final checker = UpdateChecker(
        transport: transport.call,
        currentVersion: '1.5.2+41',
      );
      final release = await checker.fetchFrom(UpdateSource.github);
      expect(release.version, '1.6.0');
      expect(transport.urls, [_api]);
      final headers = transport.requests.single.headers;
      expect(headers['Accept'], 'application/vnd.github+json');
      expect(headers['User-Agent'], 'NekoPlayer/1.5.2');
      expect(
        headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('authorization')),
      );
      expect(
        headers.keys.map((k) => k.toLowerCase()),
        isNot(contains('cookie')),
      );
    });

    test('直连失败按原因分类，且不走备用方式', () async {
      Future<UpdateFailure> failureOf(
        FutureOr<UpdateHttpResponse> Function(Uri, bool) handler,
      ) async {
        final transport = FakeTransport(handler);
        try {
          await UpdateChecker(
            transport: transport.call,
          ).fetchFrom(UpdateSource.github);
        } on UpdateCheckException catch (failure) {
          expect(transport.requests, hasLength(1));
          return failure.failure;
        }
        fail('should have failed');
      }

      expect(
        await failureOf(
          (_, _) => const UpdateHttpResponse(
            403,
            '{}',
            headers: {'x-ratelimit-remaining': '0'},
          ),
        ),
        UpdateFailure.rateLimited,
      );
      expect(
        await failureOf((_, _) => const UpdateHttpResponse(429, '')),
        UpdateFailure.rateLimited,
      );
      expect(
        await failureOf((_, _) => const UpdateHttpResponse(404, '')),
        UpdateFailure.notFound,
      );
      expect(
        await failureOf((_, _) => const UpdateHttpResponse(502, '')),
        UpdateFailure.server,
      );
      expect(
        await failureOf((_, _) => const UpdateHttpResponse(200, '<html>')),
        UpdateFailure.invalidResponse,
      );
      expect(
        await failureOf(
          (_, _) => throw const SocketException('Network is unreachable'),
        ),
        UpdateFailure.network,
      );
      expect(
        await failureOf((_, _) => throw TimeoutException('slow')),
        UpdateFailure.timeout,
      );
    });

    test('镜像不代理接口时，从 302 的相对 Location 读 tag 并取仓库里的更新说明', () async {
      final transport = FakeTransport((uri, follow) {
        final url = uri.toString();
        if (url == 'https://ghfast.top/$_api') {
          return const UpdateHttpResponse(403, 'denied');
        }
        if (url == 'https://ghfast.top/$_page') {
          expect(follow, isFalse);
          return const UpdateHttpResponse(
            302,
            '',
            headers: {
              'location':
                  '/https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.6.2',
            },
          );
        }
        if (url ==
            'https://ghfast.top/https://raw.githubusercontent.com/H2Omeow/NekoPlayer/v1.6.2/docs/RELEASE_v1.6.2.md') {
          return const UpdateHttpResponse(200, '## 修复\n\n- 一些问题\n');
        }
        throw StateError('unexpected $url');
      });
      final release = await UpdateChecker(
        transport: transport.call,
      ).fetchFrom(UpdateSource.ghfastTop);
      expect(release.tagName, 'v1.6.2');
      expect(release.body, '## 修复\n\n- 一些问题');
      expect(release.publishedAt, isNull);
      expect(release.source, UpdateSource.ghfastTop);
      expect(
        updateDownloadUri(release, UpdateTarget.windowsX64).toString(),
        'https://ghfast.top/https://github.com/H2Omeow/NekoPlayer/releases/download/v1.6.2/NekoPlayer-v1.6.2-windows-x64-setup.exe',
      );
      expect(transport.requests, hasLength(3));
    });

    test('镜像间的跳转（Location 里没有 tag）会跟过去再看；说明 404 时留空', () async {
      final transport = FakeTransport((uri, follow) {
        final url = uri.toString();
        if (url.endsWith(_api)) {
          return const UpdateHttpResponse(200, 'not json');
        }
        if (url == 'https://gh-proxy.org/$_page') {
          return const UpdateHttpResponse(
            301,
            '',
            headers: {'location': 'https://gh-proxy.com/$_page'},
          );
        }
        if (url == 'https://gh-proxy.com/$_page') {
          return const UpdateHttpResponse(
            302,
            '',
            headers: {
              'location':
                  'https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.7.0',
            },
          );
        }
        if (url.contains('raw.githubusercontent.com')) {
          return const UpdateHttpResponse(404, '');
        }
        throw StateError('unexpected $url');
      });
      final release = await UpdateChecker(
        transport: transport.call,
      ).fetchFrom(UpdateSource.ghProxyOrg);
      expect(release.tagName, 'v1.7.0');
      expect(release.body, isEmpty);
      expect(release.source, UpdateSource.ghProxyOrg);
      expect(transport.urls, [
        'https://gh-proxy.org/$_api',
        'https://gh-proxy.org/$_page',
        'https://gh-proxy.com/$_page',
        'https://gh-proxy.org/https://raw.githubusercontent.com/H2Omeow/NekoPlayer/v1.7.0/docs/RELEASE_v1.7.0.md',
      ]);
    });

    test('镜像返回网页当作没有说明', () async {
      final transport = FakeTransport((uri, follow) {
        final url = uri.toString();
        if (url.endsWith(_api)) return const UpdateHttpResponse(403, '');
        if (url.endsWith(_page)) {
          return const UpdateHttpResponse(
            302,
            '',
            headers: {
              'location':
                  '/https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.7.0',
            },
          );
        }
        return const UpdateHttpResponse(
          200,
          '<!DOCTYPE html><title>error</title>',
        );
      });
      final release = await UpdateChecker(
        transport: transport.call,
      ).fetchFrom(UpdateSource.ghfastTop);
      expect(release.body, isEmpty);
    });

    test('自动模式按顺序回退，第一个成功的为准', () async {
      final transport = FakeTransport((uri, follow) {
        final url = uri.toString();
        if (url == _api) throw const SocketException('connection reset');
        if (url.startsWith('https://gh-proxy.com/')) {
          return const UpdateHttpResponse(500, '');
        }
        if (url == 'https://ghfast.top/$_api') {
          return _json(_releaseJson(tag: 'v1.6.3'));
        }
        throw StateError('unexpected $url');
      });
      final release = await UpdateChecker(
        transport: transport.call,
      ).fetchLatest();
      expect(release.tagName, 'v1.6.3');
      expect(release.source, UpdateSource.ghfastTop);
      expect(transport.urls, [
        _api,
        'https://gh-proxy.com/$_api',
        'https://gh-proxy.com/$_page',
        'https://ghfast.top/$_api',
      ]);
    });

    test('全部失败时报最后一个错误', () async {
      final transport = FakeTransport((uri, follow) {
        if (uri.host == 'gh-proxy.org') throw TimeoutException('slow');
        return const UpdateHttpResponse(503, '');
      });
      await expectLater(
        UpdateChecker(transport: transport.call).fetchLatest(),
        throwsA(
          isA<UpdateCheckException>().having(
            (e) => e.failure,
            'failure',
            UpdateFailure.timeout,
          ),
        ),
      );
      expect(transport.requests.first.uri.toString(), _api);
      expect(transport.requests.last.uri.host, 'gh-proxy.org');
    });
  });

  group('设置、忽略版本与 24 小时节流', () {
    final now = DateTime(2026, 12, 20, 12);

    test('设置读写往返，读不出时用默认值', () {
      const saved = UpdatePreferences(
        autoCheck: false,
        lastCheckedAt: 42,
        ignoredVersion: '1.6.0',
        source: 'custom',
        customMirror: 'https://m.example/',
      );
      final restored = UpdatePreferences.decode(saved.encode());
      expect(restored.autoCheck, isFalse);
      expect(restored.lastCheckedAt, 42);
      expect(restored.ignoredVersion, '1.6.0');
      expect(restored.source, 'custom');
      expect(restored.customMirror, 'https://m.example/');
      expect(restored.sources, [
        const UpdateSource.custom('https://m.example/'),
      ]);

      final fallback = UpdatePreferences.decode('not json');
      expect(fallback.autoCheck, isTrue);
      expect(fallback.source, 'auto');
      expect(UpdatePreferences.decode(null).autoCheck, isTrue);
      expect(UpdatePreferences.decode('{"source":"nope"}').source, 'auto');
    });

    test('距上次检查不足 24 小时跳过', () {
      expect(autoCheckDue(const UpdatePreferences(), now), isTrue);
      expect(
        autoCheckDue(const UpdatePreferences(autoCheck: false), now),
        isFalse,
      );
      int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch;
      expect(
        autoCheckDue(
          UpdatePreferences(lastCheckedAt: ago(const Duration(hours: 23))),
          now,
        ),
        isFalse,
      );
      expect(
        autoCheckDue(
          UpdatePreferences(lastCheckedAt: ago(const Duration(hours: 24))),
          now,
        ),
        isTrue,
      );
      // 系统时间被往回调：上次检查时间在未来
      expect(
        autoCheckDue(
          UpdatePreferences(lastCheckedAt: ago(const Duration(hours: -5))),
          now,
        ),
        isTrue,
      );
    });

    test('被忽略的版本只在手动检查时提示', () {
      final release = ReleaseInfo.fromJson(_releaseJson());
      bool offer({
        String ignored = '',
        bool manual = false,
        String current = '1.5.2+41',
      }) => shouldOfferUpdate(
        release,
        currentVersion: current,
        ignoredVersion: ignored,
        manual: manual,
      );
      expect(offer(), isTrue);
      expect(offer(ignored: '1.6.0'), isFalse);
      expect(offer(ignored: '1.6.0', manual: true), isTrue);
      expect(offer(ignored: '1.5.9'), isTrue);
      expect(offer(current: '1.6.0'), isFalse);
      expect(offer(current: '1.7.0', manual: true), isFalse);
    });
  });

  group('UpdateController', () {
    late MemoryStore store;
    late DateTime now;
    late FakeTransport transport;
    var failNetwork = false;

    UpdateController controller() => UpdateController(
      store: store,
      checker: UpdateChecker(
        transport: transport.call,
        currentVersion: '1.5.2+41',
      ),
      clock: () => now,
      currentVersion: '1.5.2+41',
    );

    setUp(() {
      store = MemoryStore();
      now = DateTime(2026, 12, 20, 12);
      failNetwork = false;
      transport = FakeTransport((uri, _) {
        if (failNetwork) throw const SocketException('offline');
        return _json(_releaseJson());
      });
    });

    test('自动检查：首次检查并提示，24 小时内不再请求', () async {
      final updates = controller();
      final found = await updates.runAutoCheck();
      expect(found?.version, '1.6.0');
      expect(transport.requests, hasLength(1));
      expect(
        UpdatePreferences.decode(store.value).lastCheckedAt,
        now.millisecondsSinceEpoch,
      );

      now = now.add(const Duration(hours: 3));
      expect(await updates.runAutoCheck(), isNull);
      expect(transport.requests, hasLength(1));

      now = now.add(const Duration(hours: 22));
      expect(await updates.runAutoCheck(), isNotNull);
      expect(transport.requests, hasLength(2));
      updates.dispose();
    });

    test('忽略的版本不再自动弹出，手动检查仍显示', () async {
      final updates = controller();
      final release = (await updates.checkNow()).release!;
      await updates.ignore(release);
      expect(UpdatePreferences.decode(store.value).ignoredVersion, '1.6.0');

      now = now.add(const Duration(days: 2));
      expect(await updates.runAutoCheck(), isNull);
      expect(transport.requests, hasLength(2));

      final manual = await updates.checkNow();
      expect(manual.status, UpdateStatus.available);
      updates.dispose();
    });

    test('自动检查失败时静默，且不记为已检查', () async {
      failNetwork = true;
      final updates = controller();
      expect(await updates.runAutoCheck(), isNull);
      expect(UpdatePreferences.decode(store.value).lastCheckedAt, 0);
      final manual = await updates.checkNow();
      expect(manual.status, UpdateStatus.failed);
      expect(manual.failure, UpdateFailure.network);
      expect(updates.checking, isFalse);
      updates.dispose();
    });

    test('已是最新版本', () async {
      transport = FakeTransport((uri, _) => _json(_releaseJson(tag: 'v1.5.2')));
      final updates = controller();
      expect((await updates.checkNow()).status, UpdateStatus.upToDate);
      updates.dispose();
    });

    test('关掉自动检查后不请求，设置会保存', () async {
      final updates = controller();
      await updates.setAutoCheck(false);
      expect(await updates.runAutoCheck(), isNull);
      expect(transport.requests, isEmpty);
      expect(UpdatePreferences.decode(store.value).autoCheck, isFalse);
      updates.dispose();

      final reloaded = controller();
      await reloaded.load();
      expect(reloaded.autoCheck, isFalse);
      reloaded.dispose();
    });

    test('更新源：自定义镜像要校验，选定单个源时只用它', () async {
      final updates = controller();
      expect(
        await updates.setSource('custom', customMirror: 'mirror.example'),
        isFalse,
      );
      expect(await updates.setSource('custom'), isFalse);
      expect(updates.sourceChoice, 'auto');

      expect(
        await updates.setSource('custom', customMirror: 'https://m.example'),
        isTrue,
      );
      expect(updates.customMirror, 'https://m.example/');
      expect(
        updates.downloadSources.last,
        const UpdateSource.custom('https://m.example/'),
      );
      await updates.checkNow();
      expect(transport.urls.single, 'https://m.example/$_api');

      expect(await updates.setSource('gh-proxy.com'), isTrue);
      await updates.checkNow();
      expect(transport.urls.last, 'https://gh-proxy.com/$_api');
      final saved = UpdatePreferences.decode(store.value);
      expect(saved.source, 'gh-proxy.com');
      expect(saved.customMirror, 'https://m.example/');
      updates.dispose();
    });

    test('启动后延迟检查，发现新版本时回调', () async {
      final updates = controller();
      final found = Completer<ReleaseInfo>();
      updates.scheduleAutoCheck(found.complete, delay: Duration.zero);
      expect((await found.future).version, '1.6.0');
      updates.dispose();
    });
  });

  group('更新说明渲染', () {
    test('行内粗体、代码和链接', () {
      final segments = parseInlineMarkdown(
        '- **修复**：校验 `SHA256SUMS`，见 [发布页](https://x)',
      );
      expect(segments.map((s) => s.text).join(), '- 修复：校验 SHA256SUMS，见 发布页');
      expect(segments.firstWhere((s) => s.bold).text, '修复');
      expect(segments.firstWhere((s) => s.code).text, 'SHA256SUMS');
    });

    testWidgets('更新弹窗：下载走检查成功的源，可换下载源，可忽略此版本', (tester) async {
      final store = MemoryStore();
      final updates = UpdateController(
        store: store,
        checker: UpdateChecker(
          transport: FakeTransport((_, _) => _json(_releaseJson())).call,
        ),
        currentVersion: '1.5.2+41',
      );
      final release = ReleaseInfo.fromJson(
        _releaseJson(),
      ).withSource(UpdateSource.ghProxyCom);
      final opened = <Uri>[];
      Future<bool> launcher(Uri uri) async {
        opened.add(uri);
        return true;
      }

      Future<void> open() async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () => showUpdateDialog(
                    context,
                    controller: updates,
                    release: release,
                    target: UpdateTarget.windowsX64,
                    launcher: launcher,
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
      }

      await open();
      expect(find.text('发现新版本 1.6.0'), findsOneWidget);
      expect(find.textContaining('发布于 2026-12-20'), findsOneWidget);
      expect(find.textContaining('若干问题'), findsOneWidget);
      await tester.tap(find.text('下载更新'));
      await tester.pumpAndSettle();
      expect(
        opened.single.toString(),
        startsWith('https://gh-proxy.com/https://github.com/'),
      );
      expect(opened.single.toString(), endsWith('windows-x64-setup.exe'));
      expect(find.text('发现新版本 1.6.0'), findsNothing);

      await open();
      await tester.tap(find.text('换个下载源'));
      await tester.pumpAndSettle();
      expect(find.text('GitHub 直连'), findsOneWidget);
      expect(find.text('ghfast.top'), findsOneWidget);
      await tester.tap(find.text('ghfast.top'));
      await tester.pumpAndSettle();
      expect(
        opened.last.toString(),
        startsWith('https://ghfast.top/https://github.com/'),
      );

      await open();
      await tester.tap(find.text('忽略此版本'));
      await tester.pumpAndSettle();
      expect(UpdatePreferences.decode(store.value).ignoredVersion, '1.6.0');
      updates.dispose();
    });
  });
}
