import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/settings/hotfix_prompts.dart';
import 'package:nekoplayer_desktop/ui/settings/update_dialog.dart';
import 'package:nekoplayer_desktop/update/hotfix.dart';
import 'package:nekoplayer_desktop/update/hotfix_state.dart';
import 'package:nekoplayer_desktop/update/update_checker.dart';
import 'package:nekoplayer_desktop/update/update_controller.dart';
import 'package:nekoplayer_desktop/update/update_installer.dart';
import 'package:nekoplayer_desktop/update/update_task.dart';
import 'package:path/path.dart' as p;

import 'fakes.dart';

const target = 'linux-x64';
const tag = 'v3.0.0-fix.2';
const version = '3.0.0-fix.2';
const patchName = 'NekoPlayer-$tag-$target.patch';
final library = [0x7f, 0x45, 0x4c, 0x46, ...List<int>.generate(90000, (index) => index * 7 % 251)];

/// 假的发布：[files] 是各来源给的文件，[sums] 是各来源的校验清单（默认由真文件算出来）。
class Release {
  Release(this.root) {
    patch = gzip.encode(library);
    describe();
  }

  final Directory root;
  late List<int> patch;
  late String manifest;
  late Map<String, String> sums;

  /// 按来源换掉某个文件的内容；值为 null 表示这个来源没有它。
  final replaced = <(String, String), List<int>?>{};
  final offline = <String>{};
  final badSums = <String, Map<String, String>>{};
  final requests = <String>[];
  var running = '3.0.0';
  Completer<void>? gate;
  final store = MemoryStore();
  var quits = 0;
  var relaunches = 0;

  late final folder = HotfixFolder(Directory(p.join(root.path, 'hotfix')));
  HotfixRuntime runtime = HotfixRuntime(installed: '3.0.0', target: target, folder: HotfixFolder(Directory('')));

  void describe({
    List<String> from = const ['3.0.0', '3.0.0-fix'],
    String name = patchName,
    String version = version,
    String key = target,
    int? size,
    String? sum,
  }) {
    manifest = jsonEncode({
      'version': version,
      key: {'from': from, 'name': name, 'size': size ?? patch.length, 'sha256': sum ?? '${sha256.convert(patch)}'},
    });
    sums = {hotfixManifestName: '${sha256.convert(utf8.encode(manifest))}', patchName: '${sha256.convert(patch)}'};
  }

  void run({String installed = '3.0.0', String? active, String? failed}) => runtime = HotfixRuntime(
    installed: installed,
    target: target,
    folder: folder,
    active: active,
    failed: failed,
  );

  static (String, String) _split(Uri uri) {
    final text = '$uri';
    final source = UpdateSource.builtins.reversed.firstWhere((source) => text.startsWith(source.prefix));
    return (source.id, text.split('/').last);
  }

  Future<UpdateHttpResponse> _text(Uri uri, Map<String, String> headers, {bool followRedirects = true}) async {
    final (source, name) = _split(uri);
    if (offline.contains(source)) throw const SocketException('offline');
    if (name == 'latest') {
      return UpdateHttpResponse(200, jsonEncode({'tag_name': tag, 'html_url': releasePageUrl(tag)}));
    }
    expect(name, checksumsName);
    final lines = {...sums, ...?badSums[source]};
    return UpdateHttpResponse(200, [for (final entry in lines.entries) '${entry.value}  ${entry.key}\n'].join());
  }

  Future<UpdateDownload> _bytes(Uri uri, Map<String, String> headers) async {
    final (source, name) = _split(uri);
    requests.add('$source $name');
    if (offline.contains(source)) throw const SocketException('offline');
    await gate?.future;
    final bytes = replaced.containsKey((source, name))
        ? replaced[(source, name)]
        : name == patchName
        ? patch
        : name == hotfixManifestName
        ? utf8.encode(manifest)
        : null;
    if (bytes == null) return UpdateDownload(404, Stream.value([1, 2, 3]));
    final middle = bytes.length ~/ 2;
    return UpdateDownload(200, Stream.fromIterable([bytes.sublist(0, middle), bytes.sublist(middle)]));
  }

  late final checker = UpdateChecker(transport: _text, currentVersion: running);

  HotfixController hotfix({int maxLibrarySize = 1 << 20}) => HotfixController(
    runtime: runtime,
    checker: checker,
    sources: () => UpdateSource.builtins,
    currentVersion: running,
    transport: _bytes,
    maxLibrarySize: maxLibrarySize,
  );

  UpdateController updates() => UpdateController(
    store: store,
    checker: checker,
    currentVersion: running,
    downloadTransport: _bytes,
    directory: () async => root,
    quit: () async => quits++,
    relaunch: () async => relaunches++,
    hotfix: runtime,
  );

  List<String> get stored => folder.directory.existsSync()
      ? ([for (final file in folder.directory.listSync()) p.basename(file.path)]..sort())
      : [];
}

ReleaseInfo info([String tag = tag, UpdateSource source = UpdateSource.github]) =>
    ReleaseInfo.fromTag(tag, body: '- 说明', source: source);

void main() {
  late Directory root;
  late Release env;

  setUp(() {
    root = Directory.systemTemp.createTempSync('neko-hotfix');
    env = Release(root)..run();
  });
  tearDown(() => root.deleteSync(recursive: true));

  Map<String, String> save(Map<String, String> more) {
    final state = {'installed': '3.0.0', 'target': target, ...more};
    env.folder.write(state);
    return state;
  }

  group('状态文件', () {
    test('写进去的读得出来，不留临时文件', () {
      final state = save({'patch': version, 'size': '100', 'tries': '0', 'else': 'a=b'});
      expect(env.folder.read(), state);
      expect(env.folder.stateFile.readAsStringSync(), startsWith('installed=3.0.0\ntarget=$target\npatch=$version\n'));
      expect(env.stored, ['state.txt']);
    });

    test('坏内容当作没有', () {
      for (final text in ['', '\n', 'a=1', 'a=1\nb\n', 'a=1\na=2\n', 'a=\n', '=1\n', 'a=中\n', '\x00\x00\n']) {
        expect(parseHotfixState(text), isEmpty, reason: jsonEncode(text));
      }
      expect(env.folder.read(), isEmpty);
      env.folder.write({'a': 'x' * 5000});
      expect(env.folder.read(), isEmpty);
      env.folder.stateFile.writeAsBytesSync([0xff, 0xfe, 0x0a]);
      expect(env.folder.read(), isEmpty);
    });

    test('版本号要能放心拼进文件名', () {
      for (final good in ['3.0.0', '3.0.0-fix', version]) {
        expect(isSafeHotfixVersion(good), isTrue);
      }
      for (final bad in ['', '../3', '3/0', r'3\0', '3..0', 'v3', '3.0.0 fix', '3.0.0\n', '3${'0' * 41}']) {
        expect(isSafeHotfixVersion(bad), isFalse, reason: bad);
      }
    });
  });

  group('这次启动', () {
    test('从环境变量认出装着的版本和补丁', () {
      final values = {'NEKOPLAYER_INSTALLED_VERSION': '3.0.0', 'NEKOPLAYER_HOTFIX_DIR': root.path};
      HotfixRuntime? read(Map<String, String> more) => HotfixRuntime.fromEnvironment(target, {...values, ...more});
      expect(read({})!.installed, '3.0.0');
      expect(read({})!.active, isNull);
      expect(read({'NEKOPLAYER_HOTFIX_ACTIVE': version})!.active, version);
      expect(read({'NEKOPLAYER_HOTFIX_FAILED': version})!.failed, version);
      expect(read({'NEKOPLAYER_HOTFIX_ACTIVE': '../x'})!.active, isNull);
      expect(read({'NEKOPLAYER_HOTFIX_DIR': ''}), isNull);
      expect(read({'NEKOPLAYER_HOTFIX_DIR': 'hotfix'}), isNull);
      expect(read({'NEKOPLAYER_INSTALLED_VERSION': ''}), isNull);
      expect(HotfixRuntime.fromEnvironment(target, {}), isNull);
    });

    test('正常跑起来以后失败次数清零', () {
      save({'patch': version, 'size': '1', 'tries': '2'});
      env.run(active: version);
      env.runtime.settle();
      expect(env.folder.read()['tries'], '0');
    });

    test('已经开着时又启动一次，不算失败，也不替别人清零', () {
      save({'patch': version, 'size': '1', 'tries': '2'});
      env.run(active: version);
      env.runtime
        ..giveBack()
        ..giveBack()
        ..settle();
      expect(env.folder.read()['tries'], '1');
    });

    test('画面没出来就退出仍然算失败', () {
      save({'patch': version, 'size': '1', 'tries': '1'});
      env.run(active: version);
      env.runtime.closed();
      expect(env.folder.read()['tries'], '1');
    });

    test('用着旧补丁时下好了新补丁，清零不碰新的', () {
      save({'patch': version, 'size': '1', 'tries': '1'});
      env.run(active: '3.0.0-fix');
      env.runtime.settle();
      expect(env.folder.read()['tries'], '1');
    });

    test('「已更新到」只说一次，换了补丁再说', () {
      save({'patch': version, 'size': '1', 'tries': '0', 'told': '3.0.0-fix'});
      env.run(active: version);
      expect(env.runtime.takeFirstRun(), isTrue);
      expect(env.runtime.takeFirstRun(), isFalse);
      env.run();
      expect(env.runtime.takeFirstRun(), isFalse);
    });

    test('清理：留下要用的，装了新版全删，别人的文件不碰', () {
      void fill() {
        for (final name in ['app-3.0.0-fix.so', 'app-$version.so', '$version.patch.part', 'state.txt.12.tmp', '我的.txt']) {
          File(p.join(env.folder.directory.path, name)).writeAsStringSync('x');
        }
      }

      save({'patch': version, 'size': '1', 'tries': '0'});
      fill();
      env.run(active: '3.0.0-fix');
      env.runtime.tidy();
      expect(env.stored, ['app-$version.so', 'app-3.0.0-fix.so', 'state.txt', '我的.txt']);
      env.run();
      env.runtime.tidy();
      expect(env.stored, ['app-$version.so', 'state.txt', '我的.txt']);
      fill();
      env.run(installed: version);
      env.runtime.tidy();
      expect(env.stored, ['我的.txt']);
    });
  });

  group('下载补丁', () {
    test('哪些版本之间可以热更新', () {
      expect(isHotfixOf('3.0.0-fix', '3.0.0'), isTrue);
      expect(isHotfixOf('3.0.0-fix.2', '3.0.0-fix'), isTrue);
      expect(isHotfixOf('3.0.1-fix', '3.0.0'), isFalse);
      expect(isHotfixOf('3.0.1', '3.0.0'), isFalse);
      expect(isHotfixOf('3.0.0-fix', '3.0.0-fix'), isFalse);
      expect(isHotfixOf('3.0.0-fix', '3.0.0-fix.2'), isFalse);
      expect(isHotfixOf('3.0.0-fixed', '3.0.0'), isFalse);
    });

    test('核对过再放好，写下状态', () async {
      save({'patch': '3.0.0-fix', 'size': '5', 'tries': '1', 'bad': '3.0.0-fix', 'told': '3.0.0-fix'});
      expect(await env.hotfix().prepare(info()), isTrue);
      expect(env.folder.library(version).readAsBytesSync(), library);
      expect(env.folder.read(), {
        'bad': '3.0.0-fix',
        'told': '3.0.0-fix',
        'installed': '3.0.0',
        'target': target,
        'patch': version,
        'size': '${library.length}',
        'tries': '0',
      });
      expect(env.stored, ['app-$version.so', 'state.txt']);
      expect(env.requests, ['github $hotfixManifestName', 'github $patchName']);
      // 已经放好了，不再下载
      expect(await env.hotfix().prepare(info()), isTrue);
      expect(env.requests, hasLength(2));
    });

    test('同一个版本同时要两次只下载一次', () async {
      final hotfix = env.hotfix();
      expect(await Future.wait([hotfix.prepare(info()), hotfix.prepare(info())]), [true, true]);
      expect(env.requests, hasLength(2));
    });

    test('文件被删或不完整时重新下载', () async {
      expect(await env.hotfix().prepare(info()), isTrue);
      env.folder.library(version).writeAsStringSync('short');
      expect(await env.hotfix().prepare(info()), isTrue);
      expect(env.folder.library(version).readAsBytesSync(), library);
    });

    Future<void> refused(String reason, {ReleaseInfo? release, bool asks = true}) async {
      env.requests.clear();
      expect(await env.hotfix().prepare(release ?? info()), isFalse, reason: reason);
      expect(env.requests.isNotEmpty, asks, reason: reason);
      expect(env.stored.where((name) => name != 'state.txt'), isEmpty, reason: reason);
      expect(env.folder.read()['patch'], isNull, reason: reason);
    }

    test('以前没能启动的版本不再下载', () async {
      save({'bad': version});
      await refused('bad', asks: false);
    });

    test('版本不合适时不联网', () async {
      for (final other in ['v3.0.1', 'v3.0.1-fix', 'v3.0.0', 'v3.0.0-fix/../x', '../v3.0.0-fix', 'v3.0.0..1-fix']) {
        await refused(other, release: info(other), asks: false);
      }
    });

    test('说明里没有本机能用的补丁', () async {
      env.describe(from: ['2.0.0']);
      await refused('from');
      env.describe(key: 'windows-x64');
      await refused('platform');
      env.describe(name: '../../evil.patch');
      await refused('name');
      env.describe(version: '3.0.0-fix.3');
      await refused('version');
      env.describe(size: 65 * 1024 * 1024);
      await refused('too large');
      env.describe(sum: 'f' * 64);
      await refused('sum in the manifest');
      env
        ..manifest = '<html>'
        ..sums[hotfixManifestName] = '${sha256.convert(utf8.encode('<html>'))}';
      await refused('not json');
    });

    test('没有可信的校验值就不用', () async {
      env.sums.remove(patchName);
      await refused('patch');
      env.describe();
      env.sums.remove(hotfixManifestName);
      await refused('manifest', asks: false);
      env.describe();
      // GitHub 连不上，几家镜像说法不一
      env.offline.addAll(['github', 'gh-proxy.org']);
      env.badSums['ghfast.top'] = {patchName: 'a' * 64};
      await refused('mirrors disagree', release: info(tag, UpdateSource.ghProxyCom));
    });

    test('GitHub 不通时，两家镜像说法一致就用', () async {
      env.offline.addAll(['github', 'gh-proxy.org']);
      expect(await env.hotfix().prepare(info(tag, UpdateSource.ghfastTop)), isTrue);
      expect(env.requests.first, 'ghfast.top $hotfixManifestName');
    });

    test('内容被换掉的来源跳过，都不对就放弃', () async {
      final evil = gzip.encode([...library, 1]);
      env.replaced[('github', patchName)] = evil;
      env.replaced[('gh-proxy.com', patchName)] = null;
      expect(await env.hotfix().prepare(info()), isTrue);
      expect(env.folder.library(version).readAsBytesSync(), library);
      expect(env.requests.last, 'ghfast.top $patchName');

      env.folder.clean(state: true);
      env.replaced[('ghfast.top', patchName)] = evil;
      env.replaced[('gh-proxy.org', patchName)] = List.filled(env.patch.length * 3, 0);
      await refused('every source');
    });

    test('假的说明也不认', () async {
      for (final source in UpdateSource.builtins) {
        env.replaced[(source.id, hotfixManifestName)] = utf8.encode(env.manifest.replaceAll('"3.0.0"', '"2.9.9"'));
      }
      await refused('manifest');
    });

    test('解压出来太大、不是程序、压缩包坏了都不用', () async {
      expect(await env.hotfix(maxLibrarySize: library.length - 1).prepare(info()), isFalse);
      expect(env.stored, isEmpty);
      env
        ..patch = gzip.encode(utf8.encode('#!/bin/sh'))
        ..describe();
      await refused('script');
      env
        ..patch = library
        ..describe();
      await refused('not gzip');
    });
  });

  group('开关', () {
    test('没问过和关着时都走完整更新，开着才下载；选择会记住', () async {
      final updates = env.updates();
      expect(updates.hotfixChoice, isNull);
      expect(await updates.prepareHotfix(info()), isFalse);
      await updates.setHotfix(false);
      expect(await updates.prepareHotfix(info()), isFalse);
      expect(env.requests, isEmpty);
      await updates.setHotfix(true);
      expect(await updates.prepareHotfix(info()), isTrue);
      expect(updates.patching, isFalse);
      updates.dispose();
      final again = env.updates();
      await again.load();
      expect(again.hotfixChoice, isTrue);
      again.dispose();
      expect(UpdatePreferences.decode('{"autoCheck":false}').hotfix, isNull);
    });

    test('立即重启：先安排好新进程再退出，安排不了就不退', () async {
      final updates = env.updates();
      expect(await updates.restart(), isTrue);
      expect((env.relaunches, env.quits), (1, 1));
      updates.dispose();
      final stuck = UpdateController(
        store: env.store,
        checker: env.checker,
        quit: () async => env.quits++,
        relaunch: () async => throw const ProcessException('x', []),
      );
      expect(await stuck.restart(), isFalse);
      expect(env.quits, 1);
      expect(stuck.hotfix, isNull);
      stuck.dispose();
    });

    test('Windows 上新进程带着旧进程的编号启动', () async {
      final processes = _Processes();
      await WindowsUpdateInstaller(processes: processes, portable: false).relaunchSelf();
      expect(processes.started.single, [Platform.resolvedExecutable, '--after-exit=$pid']);
    });

    test('Linux 上等旧进程退出再启动', () async {
      final processes = _Processes();
      await LinuxUpdateInstaller(processes: processes, executable: '/opt/NekoPlayer/nekoplayer', environment: {}).relaunchSelf();
      expect(processes.started.single.first, '/bin/sh');
      expect(processes.started.single.sublist(4), ['$pid', '/opt/NekoPlayer/nekoplayer']);
    });
  });

  group('界面', () {
    late UpdateController updates;
    late HotfixPrompts prompts;
    final offered = <String>[];
    var busy = false;

    Future<BuildContext> open(WidgetTester tester) async {
      offered.clear();
      busy = false;
      updates = env.updates();
      addTearDown(updates.dispose);
      late BuildContext inside;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) {
                inside = context;
                return TextButton(
                  onPressed: () => unawaited(checkForUpdatesManually(context, updates)),
                  child: const Text('检查'),
                );
              },
            ),
          ),
        ),
      );
      prompts = HotfixPrompts(
        context: () => inside.mounted ? inside : null,
        updates: updates,
        offer: (release) => offered.add(release.version),
        busy: () => busy,
      );
      return inside;
    }

    /// 文件读写走真实事件循环，界面走假时钟，两边交替推进直到 [done]。
    Future<void> until(WidgetTester tester, bool Function() done) async {
      final watch = Stopwatch()..start();
      for (var step = 0; !done() && (step < 400 || watch.elapsed < const Duration(seconds: 20)); step++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 5)));
        // 电脑忙的时候文件读写要等很久，假时钟别跟着一直走
        await tester.pump(step < 400 ? const Duration(milliseconds: 16) : Duration.zero);
      }
      expect(done(), isTrue);
      await tester.pump(const Duration(milliseconds: 400));
    }

    bool shown(String text) => find.text(text).evaluate().isNotEmpty;
    const ready = '修复版 $version 已下载，下次打开软件时生效';

    testWidgets('没选过才问，点旁边关不掉；检查到新版本要等选完', (tester) async {
      await open(tester);
      unawaited(prompts.start());
      unawaited(prompts.found(info()));
      await until(tester, () => shown('开启热更新？'));
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(const Duration(milliseconds: 400));
      expect(shown('开启热更新？'), isTrue);
      expect(offered, isEmpty);
      expect(env.requests, isEmpty);
      await tester.tap(find.text('开启（推荐）'));
      await until(tester, () => shown(ready));
      expect(offered, isEmpty);
      await tester.tap(find.text('立即重启'));
      await until(tester, () => env.quits == 1);
      expect(env.relaunches, 1);
    });

    testWidgets('选了暂不开启：以后不再问，新版本走原来的弹窗', (tester) async {
      await open(tester);
      unawaited(prompts.start());
      await until(tester, () => shown('开启热更新？'));
      await tester.tap(find.text('暂不开启'));
      unawaited(prompts.found(info()));
      await until(tester, () => offered.isNotEmpty);
      expect(env.requests, isEmpty);
      await open(tester);
      unawaited(prompts.start());
      await tester.pump(const Duration(seconds: 5));
      expect(shown('开启热更新？'), isFalse);
    });

    testWidgets('有别的弹窗或在全屏看视频时先不问', (tester) async {
      final context = await open(tester);
      unawaited(showDialog<void>(context: context, builder: (_) => const AlertDialog(content: Text('别的弹窗'))));
      unawaited(prompts.start());
      await tester.pump(const Duration(seconds: 4));
      expect(shown('别的弹窗'), isTrue);
      expect(shown('开启热更新？'), isFalse);
      busy = true;
      Navigator.of(context, rootNavigator: true).pop();
      for (var second = 0; second < 3; second++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(shown('开启热更新？'), isFalse);
      busy = false;
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(milliseconds: 400));
      expect(shown('开启热更新？'), isTrue);
      await tester.tap(find.text('暂不开启'));
      await tester.pump(const Duration(milliseconds: 400));
    });

    testWidgets('生效后说一声，退回后也说一声', (tester) async {
      env.store.value = '{"hotfix":true}';
      save({'patch': version, 'size': '1', 'tries': '1'});
      env.run(active: version);
      await open(tester);
      unawaited(prompts.start());
      await until(tester, () => shown('已更新到 $version'));
      env.run(failed: version);
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      unawaited(prompts.start());
      await until(tester, () => shown('修复版 $version 没能正常启动，已换回 3.0.0'));
    });

    testWidgets('手动检查：能热更新就下好并说一声', (tester) async {
      env.store.value = '{"hotfix":true}';
      await open(tester);
      env.gate = Completer<void>();
      await tester.tap(find.text('检查'));
      await until(tester, () => updates.patching && env.requests.isNotEmpty);
      env.gate!.complete();
      await until(tester, () => shown(ready));
      expect(shown('发现新版本 $version'), isFalse);
    });

    testWidgets('手动检查：补丁走不通就弹原来的窗', (tester) async {
      env.store.value = '{"hotfix":true}';
      env.sums.remove(patchName);
      await open(tester);
      await tester.tap(find.text('检查'));
      await until(tester, () => shown('发现新版本 $version'));
      expect(shown(ready), isFalse);
    });
  });
}

class _Processes extends UpdateProcesses {
  final started = <List<String>>[];
  @override
  Future<void> detach(String executable, List<String> arguments) async => started.add([executable, ...arguments]);
}
