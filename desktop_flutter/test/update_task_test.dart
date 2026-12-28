import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/cpu_architecture.dart';
import 'package:nekoplayer_desktop/ui/settings/update_dialog.dart';
import 'package:nekoplayer_desktop/update/update_checker.dart';
import 'package:nekoplayer_desktop/update/update_controller.dart';
import 'package:nekoplayer_desktop/update/update_installer.dart';
import 'package:nekoplayer_desktop/update/update_task.dart';
import 'package:path/path.dart' as p;

import 'fakes.dart';

const tag = 'v1.6.0';
/// 便携版只有 Linux 有；用到 GNU tar 和 chmod 的测试在 Windows 上跑不了。
final linuxOnly = Platform.isWindows ? '便携版更新只用于 Linux' : null;
const debName = 'NekoPlayer-$tag-linux-x64.deb';
final content = List<int>.generate(5000, (index) => index % 251);
final goodSum = '${sha256.convert(content)}';
final badSum = 'f' * 64;

/// 记下每次安装请求的假安装器，绝不碰真实系统。
class FakeInstaller implements UpdateInstaller {
  FakeInstaller({this.kind = UpdatePackageKind.deb});
  UpdatePackageKind? kind;
  InstallOutcome outcome = InstallOutcome.quit;
  bool fails = false;
  Completer<void>? gate;
  final installed = <String>[];
  @override
  CpuArchitecture get architecture => CpuArchitecture.x64;
  @override
  Future<UpdatePackageKind?> detect() async => kind;
  @override
  Future<InstallOutcome> install(
    File package,
    UpdatePackageKind kind, {
    required String version,
  }) async {
    installed.add(p.basename(package.path));
    await gate?.future;
    if (fails) throw const UpdateInstallException('boom');
    return outcome;
  }
}

ReleaseInfo release({
  UpdateSource source = UpdateSource.github,
  String digest = '',
  int size = 0,
}) => ReleaseInfo(
  tagName: tag,
  htmlUrl: releasePageUrl(tag),
  body: '- 说明',
  source: source,
  assets: [ReleaseAsset(name: debName, size: size, sha256: digest)],
);

/// 一套测试环境：[sums] 是各来源的校验清单，[files] 是各来源给的安装包。
class Harness {
  Harness(this.folder);
  final Directory folder;
  final installer = FakeInstaller();
  final sums = <String, String>{};
  final files = <String, UpdateDownload Function()>{};
  final downloads = <String>[];
  var quits = 0;
  Duration stall = const Duration(seconds: 20);

  static String sourceOf(Uri uri) {
    final text = '$uri';
    for (final source in UpdateSource.builtins.reversed) {
      if (text.startsWith(source.prefix)) return source.id;
    }
    return '';
  }

  static UpdateDownload ok([List<int>? bytes]) {
    final data = bytes ?? content;
    return UpdateDownload(
      200,
      Stream.fromIterable([data.sublist(0, 2000), data.sublist(2000)]),
      length: data.length,
    );
  }

  late final checker = UpdateChecker(
    currentVersion: '1.5.2',
    transport: (uri, headers, {followRedirects = true}) async {
      expect('$uri', endsWith('/$tag/SHA256SUMS'));
      final sum = sums[sourceOf(uri)];
      if (sum == null) throw const SocketException('offline');
      return UpdateHttpResponse(
        200,
        '${'0' * 64}  other.deb\n$sum  $debName\n',
      );
    },
  );

  Future<UpdateDownload> transport(Uri uri, Map<String, String> headers) async {
    final source = sourceOf(uri);
    downloads.add(source);
    final file = files[source];
    if (file == null) throw const SocketException('offline');
    return file();
  }

  UpdateTask task() => UpdateTask(
    checker: checker,
    sources: () => UpdateSource.builtins,
    directory: () async => folder,
    quit: () async => quits++,
    currentVersion: '1.5.2',
    installer: installer,
    transport: transport,
    stallTimeout: stall,
  );

  List<String> get stored =>
      [for (final file in folder.listSync()) p.basename(file.path)]..sort();
}

void main() {
  late Directory root;
  late Harness env;

  setUp(() {
    root = Directory.systemTemp.createTempSync('neko-update-test-');
    env = Harness(Directory(p.join(root.path, 'updates'))..createSync());
  });
  tearDown(() => root.deleteSync(recursive: true));

  group('校验值从哪里来', () {
    Future<String?> trusted(ReleaseInfo release) => env.checker.trustedChecksum(
      release,
      release.assets.single,
      UpdateSource.builtins,
    );

    test('GitHub 直连给出的值直接采用，不受镜像影响', () async {
      expect(await trusted(release(digest: goodSum)), goodSum);
      env.sums.addAll({
        'github': goodSum,
        'gh-proxy.com': badSum,
        'ghfast.top': badSum,
      });
      expect(
        await trusted(release(source: UpdateSource.ghProxyCom, digest: badSum)),
        goodSum,
      );
    });

    test('镜像自己给的值不能证明自己，同一家的两个域名也不算', () async {
      final fromMirror = release(
        source: UpdateSource.ghProxyCom,
        digest: goodSum,
      );
      expect(await trusted(fromMirror), isNull);
      env.sums.addAll({'gh-proxy.com': goodSum, 'gh-proxy.org': goodSum});
      expect(await trusted(fromMirror), isNull);
    });

    test('直连不通时，两家镜像一致才算，不一致不算', () async {
      final fromMirror = release(source: UpdateSource.ghProxyCom);
      env.sums.addAll({'gh-proxy.com': goodSum, 'ghfast.top': goodSum});
      expect(await trusted(fromMirror), goodSum);
      env.sums['ghfast.top'] = badSum;
      expect(await trusted(fromMirror), isNull);
    });

    test('明文 http 的自定义镜像不作数', () {
      expect(const UpdateSource.custom('http://m.example/').operator, isEmpty);
      expect(
        const UpdateSource.custom('https://M.example/').operator,
        'm.example',
      );
    });
  });

  group('下载与安装', () {
    test('下载、核对后直接安装并退出', () async {
      env.files['github'] = Harness.ok;
      final task = env.task();
      final stages = <UpdateStage>[];
      task.addListener(() {
        if (stages.lastOrNull != task.stage) stages.add(task.stage);
      });
      await task.start(release(digest: goodSum, size: content.length));
      expect(stages, [
        UpdateStage.downloading,
        UpdateStage.verifying,
        UpdateStage.ready,
        UpdateStage.installing,
      ]);
      expect(task.received, content.length);
      expect(env.installer.installed, [debName]);
      expect(env.quits, 1);
      expect(env.stored, [debName, '$debName.sha256']);
      task.dispose();
    });

    test('来源失败、长度不对或半路断开时换下一个', () async {
      env.files.addAll({
        'github': () => const UpdateDownload(503, Stream.empty()),
        'gh-proxy.com': () => Harness.ok(content.sublist(0, 3000)),
        'ghfast.top': () =>
            UpdateDownload(200, Stream.fromIterable([content.sublist(0, 100)])),
        'gh-proxy.org': Harness.ok,
      });
      final task = env.task();
      await task.start(release(digest: goodSum, size: content.length));
      expect(env.downloads, [
        'github',
        'gh-proxy.com',
        'ghfast.top',
        'gh-proxy.org',
      ]);
      expect(env.installer.installed, hasLength(1));
      task.dispose();
    });

    test('先用选中的来源；长时间没数据就断开换下一个', () async {
      env.stall = const Duration(milliseconds: 50);
      var closed = false;
      final stuck = StreamController<List<int>>()..add(content.sublist(0, 10));
      env.files.addAll({
        'ghfast.top': () =>
            UpdateDownload(200, stuck.stream, close: () => closed = true),
        'github': Harness.ok,
      });
      final task = env.task();
      await task.start(release(digest: goodSum), via: UpdateSource.ghfastTop);
      expect(env.downloads, ['ghfast.top', 'github']);
      expect(closed, isTrue);
      expect(env.quits, 1);
      unawaited(stuck.close());
      task.dispose();
    });

    test('全部来源失败', () async {
      final task = env.task();
      await task.start(release(digest: goodSum));
      expect(task.failure, UpdateTaskFailure.download);
      expect(env.downloads, hasLength(4));
      expect(env.installer.installed, isEmpty);
      expect(env.stored, isEmpty);
      task.dispose();
    });

    test('校验不符：删掉文件并报错，不安装', () async {
      final tampered = [...content]..[7] ^= 1;
      env.files['github'] = () => Harness.ok(tampered);
      final task = env.task();
      await task.start(release(digest: goodSum, size: content.length));
      expect(task.stage, UpdateStage.failed);
      expect(task.failure, UpdateTaskFailure.mismatch);
      expect(env.installer.installed, isEmpty);
      expect(env.stored, isEmpty);
      task.dispose();
    });

    test('只有一个镜像可用时没法核对：不下载也不安装', () async {
      env.sums['ghfast.top'] = goodSum;
      env.files['ghfast.top'] = Harness.ok;
      final task = env.task();
      await task.start(
        release(source: UpdateSource.ghfastTop, digest: goodSum),
      );
      expect(task.failure, UpdateTaskFailure.unverified);
      expect(env.downloads, isEmpty);
      expect(env.installer.installed, isEmpty);
      task.dispose();
    });

    test('取消：断开连接、删掉没下完的文件，可以重新开始', () async {
      final body = StreamController<List<int>>()..add(content.sublist(0, 10));
      env.files['github'] = () => UpdateDownload(
        200,
        body.stream,
        close: () {
          if (!body.isClosed) body.close();
        },
      );
      final task = env.task();
      final running = task.start(release(digest: goodSum));
      while (task.received == 0) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      task.cancel();
      await running;
      expect(task.stage, UpdateStage.idle);
      expect(env.downloads, ['github'], reason: '取消不是来源失败，不该换源');
      expect(env.stored, isEmpty);

      env.files['github'] = Harness.ok;
      await task.start(release(digest: goodSum));
      expect(env.quits, 1);
      task.dispose();
    });

    test('转到后台：下好后提示，不直接安装', () async {
      env.files['github'] = Harness.ok;
      final task = env.task();
      final ready = <ReleaseInfo>[];
      task.onReady = ready.add;
      final running = task.start(release(digest: goodSum));
      task.moveToBackground();
      await running;
      expect(task.stage, UpdateStage.ready);
      expect(ready.single.version, '1.6.0');
      expect(env.installer.installed, isEmpty);
      await task.install();
      expect(env.quits, 1);
      task.dispose();
    });

    test('复用已核对过的安装包；内容变了就重新下载', () async {
      env.files['github'] = Harness.ok;
      final first = env.task();
      await first.start(release(digest: goodSum));
      first.dispose();

      final second = env.task();
      expect(await second.prepare(release(digest: goodSum)), isTrue);
      expect(second.stage, UpdateStage.ready);
      await second.start(release(digest: goodSum));
      expect(env.downloads, hasLength(1));
      second.dispose();

      File(p.join(env.folder.path, debName)).writeAsBytesSync([1, 2, 3]);
      final third = env.task();
      await third.prepare(release(digest: goodSum));
      expect(third.stage, UpdateStage.idle);
      expect(env.stored, isEmpty);
      await third.start(release(digest: goodSum));
      expect(env.downloads, hasLength(2));
      third.dispose();
    });

    test('安装失败、用户取消授权、交给系统安装', () async {
      env.files['github'] = Harness.ok;
      final task = env.task();
      env.installer.fails = true;
      await task.start(release(digest: goodSum));
      expect(task.failure, UpdateTaskFailure.install);
      env.installer
        ..fails = false
        ..outcome = InstallOutcome.cancelled;
      await task.start(release(digest: goodSum));
      expect(task.stage, UpdateStage.ready);
      env.installer.outcome = InstallOutcome.handedOff;
      await task.install();
      expect(task.stage, UpdateStage.handedOff);
      expect(env.quits, 0);
      expect(env.downloads, hasLength(1));
      task.dispose();
    });

    test('清理：旧包和没下完的删掉，新包和别的文件留着', () async {
      for (final name in [
        'NekoPlayer-v1.5.2-linux-x64.deb',
        'NekoPlayer-v1.5.2-linux-x64.deb.sha256',
        'NekoPlayer-v1.4.9-fix-windows-x64-setup.exe',
        '$debName.part',
        debName,
        'notes.txt',
      ]) {
        File(p.join(env.folder.path, name)).writeAsStringSync('x');
      }
      final task = env.task();
      await task.cleanUp();
      expect(env.stored, [debName, 'notes.txt']);
      task.dispose();
    });
  });

  group('安装方式', () {
    late FakeProcesses processes;
    setUp(() => processes = FakeProcesses());

    LinuxUpdateInstaller system({bool dpkg = false}) {
      final record = File(p.join(root.path, 'nekoplayer.list'));
      if (dpkg) record.writeAsStringSync('');
      return LinuxUpdateInstaller(
        processes: processes,
        executable: '/usr/lib/nekoplayer/nekoplayer',
        environment: const {},
        dpkgRecord: record.path,
        pacmanDatabase: p.join(root.path, 'pacman'),
        architecture: CpuArchitecture.x64,
      );
    }

    final package = File('/tmp/it has spaces; \$(x).pkg');

    test('32 位 ARM 的 Windows 没有安装程序，改为打开发布页', () async {
      final installer = WindowsUpdateInstaller(
        processes: processes,
        architecture: CpuArchitecture.arm,
      );
      expect(await installer.detect(), isNull);
    });

    test('Windows：静默参数，装完由安装程序重启', () async {
      final installer = WindowsUpdateInstaller(
        processes: processes,
        architecture: CpuArchitecture.arm64,
      );
      expect(await installer.detect(), UpdatePackageKind.windowsSetup);
      expect(
        await installer.install(
          package,
          UpdatePackageKind.windowsSetup,
          version: '1.6.0',
        ),
        InstallOutcome.quit,
      );
      expect(processes.detached.single, [
        package.path,
        '/SILENT',
        '/SUPPRESSMSGBOXES',
        '/NORESTART',
        '/CLOSEAPPLICATIONS',
        '/FORCECLOSEAPPLICATIONS',
        '/relaunch=1',
      ]);
    });

    test('Windows 便携版：不运行安装程序，把压缩包指给用户', () async {
      for (final architecture in [CpuArchitecture.x64, CpuArchitecture.arm]) {
        final installer = WindowsUpdateInstaller(processes: processes, architecture: architecture, portable: true);
        expect(await installer.detect(), UpdatePackageKind.windowsPortable);
        expect(
          await installer.install(package, UpdatePackageKind.windowsPortable, version: '1.6.0'),
          InstallOutcome.handedOff,
        );
        expect(processes.detached.last, ['explorer.exe', '/select,', package.path]);
      }
    });

    test('pacman：装的是我们的包才用它更新，AUR 的由那边管', () async {
      processes.available.addAll(['pkexec', 'pacman']);
      final entry = Directory(p.join(root.path, 'pacman', 'nekoplayer-bin-1.5.2-1'))..createSync(recursive: true);
      expect(await system().detect(), isNull);
      entry.renameSync(p.join(root.path, 'pacman', 'nekoplayer-1.5.2-1'));
      expect(await system().detect(), UpdatePackageKind.pacman);
      expect(
        await system().install(package, UpdatePackageKind.pacman, version: '1.6.0'),
        InstallOutcome.quit,
      );
      expect(processes.ran.last, ['/bin/pkexec', '/bin/pacman', '-U', '--noconfirm', package.path]);
    });

    test('AppImage：换掉原来的文件再从它启动', () async {
      final current = File(p.join(root.path, '我的 播放器.AppImage'))..writeAsStringSync('旧');
      final next = File(p.join(root.path, 'next.AppImage'))..writeAsStringSync('新');
      LinuxUpdateInstaller installer(String mounted) => LinuxUpdateInstaller(
        processes: processes,
        executable: '/tmp/.mount_neko/usr/lib/nekoplayer/nekoplayer',
        environment: {'APPIMAGE': current.path, 'APPDIR': mounted},
        architecture: CpuArchitecture.x64,
      );
      // 从别的 AppImage 里启动的普通安装，不能去换那个文件
      expect(await installer('/tmp/.mount_other').detect(), isNull);
      expect(await installer('/tmp/.mount_neko').detect(), UpdatePackageKind.appImage);
      expect(
        await installer('/tmp/.mount_neko').install(next, UpdatePackageKind.appImage, version: '1.6.0'),
        InstallOutcome.quit,
      );
      expect(current.readAsStringSync(), '新');
      expect(processes.ran.single, ['/bin/chmod', '755', '${current.path}.new']);
      expect(File('${current.path}.new').existsSync(), isFalse);
      expect(processes.detached.single.last, current.path);
    });

    test('deb：dpkg 有记录，pkexec apt-get 安装后重启', () async {
      processes.available.addAll(['pkexec', 'apt-get', 'rpm', 'dnf']);
      final installer = system(dpkg: true);
      expect(await installer.detect(), UpdatePackageKind.deb);
      expect(
        await installer.install(
          package,
          UpdatePackageKind.deb,
          version: '1.6.0',
        ),
        InstallOutcome.quit,
      );
      expect(processes.ran.last, [
        '/bin/pkexec',
        '/bin/apt-get',
        'install',
        '-y',
        package.path,
      ]);
      final relaunch = processes.detached.single;
      expect(relaunch.take(2), ['/bin/sh', '-c']);
      expect(relaunch.last, '/usr/bin/nekoplayer');
      expect(relaunch[4], '$pid');
    });

    test('rpm：有 dnf 用 dnf，否则用 zypper；没有记录就认不出来', () async {
      processes.available.addAll(['pkexec', 'rpm', 'dnf']);
      final installer = system();
      expect(await installer.detect(), UpdatePackageKind.rpm);
      expect(processes.ran.single, ['/bin/rpm', '-q', 'nekoplayer']);
      Future<void> install() =>
          installer.install(package, UpdatePackageKind.rpm, version: '1.6.0');
      await install();
      expect(processes.ran.last, [
        '/bin/pkexec',
        '/bin/dnf',
        'install',
        '-y',
        package.path,
      ]);
      processes.available
        ..remove('dnf')
        ..add('zypper');
      await install();
      expect(processes.ran.last, [
        '/bin/pkexec',
        '/bin/zypper',
        '--non-interactive',
        'install',
        '--allow-unsigned-rpm',
        package.path,
      ]);
      processes.exitCode = 1;
      expect(await installer.detect(), isNull);
      await expectLater(install(), throwsA(isA<UpdateInstallException>()));
    });

    test('没有 pkexec 就交给系统打开；取消授权不算失败', () async {
      processes.available.addAll(['apt-get', 'xdg-open']);
      final installer = system(dpkg: true);
      Future<InstallOutcome> install() =>
          installer.install(package, UpdatePackageKind.deb, version: '1.6.0');
      expect(await install(), InstallOutcome.handedOff);
      expect(processes.detached.single, ['/bin/xdg-open', package.path]);
      expect(processes.ran, isEmpty);
      processes
        ..available.add('pkexec')
        ..exitCode = 126;
      expect(await install(), InstallOutcome.cancelled);
      expect(processes.detached, hasLength(1));
    });
  });

  group('便携版', () {
    late FakeProcesses processes;
    late Directory current;

    setUp(() {
      processes = FakeProcesses(realTar: true)..available.add('tar');
      current = bundle(Directory(p.join(root.path, 'app', '我的 播放器')), '1.5.2');
    });

    LinuxUpdateInstaller installer() => LinuxUpdateInstaller(
      processes: processes,
      executable: p.join(current.path, 'nekoplayer'),
      architecture: CpuArchitecture.x64,
    );
    Future<InstallOutcome> install(File package) => installer().install(
      package,
      UpdatePackageKind.tarball,
      version: '1.6.0',
    );
    String versionOf(String path) =>
        (jsonDecode(File(p.join(path, 'release-info.json')).readAsStringSync())
                as Map)['version']
            as String;
    List<String> siblings() => [
      for (final entity in current.parent.listSync()) p.basename(entity.path),
    ]..sort();

    File archive({
      String version = '1.6.0',
      void Function(Directory bundle)? edit,
      List<String> arguments = const [],
      List<String> members = const ['NekoPlayer'],
    }) {
      final source = Directory(p.join(root.path, 'source-$version'))
        ..createSync();
      final files = bundle(
        Directory(p.join(source.path, 'NekoPlayer')),
        version,
      );
      edit?.call(files);
      final file = File(p.join(root.path, 'update.tar.gz'));
      final result = Process.runSync('tar', [
        '-czf',
        file.path,
        ...arguments,
        '-C',
        source.path,
        ...members,
      ]);
      expect(result.exitCode, 0, reason: '${result.stderr}');
      return file;
    }

    test('替换目录、留下旧版并重启', () async {
      expect(await installer().detect(), UpdatePackageKind.tarball);
      expect(await install(archive()), InstallOutcome.quit);
      expect(versionOf(current.path), '1.6.0');
      expect(versionOf('${current.path}.previous'), '1.5.2');
      expect(siblings(), ['我的 播放器', '我的 播放器.previous']);
      expect(
        processes.detached.single.last,
        p.join(current.path, 'NekoPlayer'),
      );
    });

    test('再次更新会替换旧备份，但不删用户放进去的文件', () async {
      final backup = bundle(Directory('${current.path}.previous'), '1.5.1');
      await install(archive());
      expect(versionOf(backup.path), '1.5.2');

      File(p.join(backup.path, '我的歌单.txt')).writeAsStringSync('x');
      await install(archive());
      expect(File(p.join(backup.path, '我的歌单.txt')).existsSync(), isTrue);
      expect(versionOf('${current.path}.previous-1'), '1.6.0');
    });

    test('越界路径、指向外面的链接、版本不符、缺文件都拒绝，原目录不动', () async {
      final bad = <String, File Function()>{
        '越界路径': () => archive(
          arguments: ['-P', '--transform=s,^NekoPlayer/lib/a.so,../evil,'],
        ),
        '绝对路径': () => archive(
          arguments: ['-P', '--transform=s,^NekoPlayer/lib/a.so,/tmp/evil,'],
        ),
        '链接': () => archive(
          edit: (files) =>
              Link(p.join(files.path, 'lib', 'out')).createSync('/etc'),
        ),
        '相对链接': () => archive(
          edit: (files) =>
              Link(p.join(files.path, 'lib', 'out')).createSync('../../x'),
        ),
        '版本不符': () => archive(version: '1.5.9'),
        '缺文件': () => archive(
          edit: (files) => File(p.join(files.path, 'nekoplayer')).deleteSync(),
        ),
        '不是压缩包': () =>
            File(p.join(root.path, 'update.tar.gz'))..writeAsStringSync('x'),
      };
      for (final entry in bad.entries) {
        for (final name in ['source-1.6.0', 'source-1.5.9']) {
          final old = Directory(p.join(root.path, name));
          if (old.existsSync()) old.deleteSync(recursive: true);
        }
        await expectLater(
          install(entry.value()),
          throwsA(isA<UpdateInstallException>()),
          reason: entry.key,
        );
        expect(versionOf(current.path), '1.5.2', reason: entry.key);
        expect(siblings(), ['我的 播放器'], reason: entry.key);
        expect(processes.detached, isEmpty);
      }
    }, skip: linuxOnly);

    test('换不上新目录时改回原来的', () async {
      final package = archive();
      // 旧目录改名后、新目录换上前，原位置被别的东西占住
      final occupied = IOOverrides.runWithIOOverrides(
        () => install(package),
        _FailSecondRename(current.path),
      );
      await expectLater(occupied, throwsA(isA<FileSystemException>()));
      expect(versionOf(current.path), '1.5.2');
      expect(siblings(), ['我的 播放器']);
      expect(processes.detached, isEmpty);
    });

    test('没有写权限：打开下载所在的文件夹', () async {
      processes.available.add('xdg-open');
      final package = archive();
      Process.runSync('chmod', ['555', current.parent.path]);
      try {
        expect(await install(package), InstallOutcome.handedOff);
      } finally {
        Process.runSync('chmod', ['755', current.parent.path]);
      }
      expect(processes.detached.single, ['/bin/xdg-open', root.path]);
      expect(versionOf(current.path), '1.5.2');
    }, skip: linuxOnly);

    test('不是发布包的目录（比如开发构建）认不出来', () async {
      File(p.join(current.path, 'release-info.json')).deleteSync();
      expect(await installer().detect(), isNull);
    });
  });

  group('更新弹窗', () {
    late MemoryStore store;
    late UpdateController updates;
    late StreamController<List<int>> body;
    final opened = <Uri>[];

    setUp(() {
      store = MemoryStore();
      opened.clear();
      body = StreamController<List<int>>();
      env.files['github'] = () => UpdateDownload(
        200,
        body.stream,
        length: content.length,
        close: () {
          if (!body.isClosed) body.close();
        },
      );
      updates = UpdateController(
        store: store,
        checker: env.checker,
        currentVersion: '1.5.2+41',
        installer: env.installer,
        downloadTransport: env.transport,
        directory: () async => env.folder,
        quit: () async => env.quits++,
      );
    });

    /// 文件读写走真实事件循环，界面走假时钟，两边交替推进直到 [done]。
    Future<void> settle(WidgetTester tester, bool Function() done) async {
      for (var step = 0; step < 600 && !done(); step++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(done(), isTrue);
      await tester.pump(const Duration(milliseconds: 400));
    }

    bool shown(String text) => find.text(text).evaluate().isNotEmpty;
    bool enabled(WidgetTester tester, String text) => tester
        .widget<ButtonStyleButton>(
          find.ancestor(
            of: find.text(text),
            matching: find.bySubtype<ButtonStyleButton>(),
          ),
        )
        .enabled;

    Future<void> open(WidgetTester tester, {ReleaseInfo? info}) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showUpdateDialog(
                  context,
                  controller: updates,
                  release: info ?? release(digest: goodSum, size: 5000),
                  launcher: (uri) async {
                    opened.add(uri);
                    return true;
                  },
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    Future<void> begin(WidgetTester tester) async {
      await open(tester);
      expect(find.text('发现新版本 1.6.0'), findsOneWidget);
      await settle(tester, () => shown('安装') || enabled(tester, '立即更新'));
      await tester.tap(find.text('立即更新'));
      await settle(tester, () => env.downloads.isNotEmpty);
      body.add(content.sublist(0, 2500));
      await settle(tester, () => updates.task.received == 2500);
    }

    testWidgets('下载进度 → 安装中不能关 → 退出', (tester) async {
      env.installer.gate = Completer<void>();
      await begin(tester);
      expect(find.text('正在下载…'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        0.5,
      );
      body.add(content.sublist(2500));
      unawaited(body.close());
      await settle(tester, () => shown('正在安装…'));
      await tester.tapAt(const Offset(5, 5));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('正在安装…'), findsOneWidget);
      env.installer.gate!.complete();
      await settle(tester, () => env.quits == 1);
      updates.dispose();
    });

    testWidgets('取消后回到初始状态', (tester) async {
      await begin(tester);
      await tester.tap(find.text('取消'));
      await settle(tester, () => shown('立即更新'));
      expect(env.installer.installed, isEmpty);
      updates.dispose();
    });

    testWidgets('后台下载：弹窗收起，下好后再提示安装', (tester) async {
      final ready = <ReleaseInfo>[];
      updates.task.onReady = ready.add;
      await begin(tester);
      await tester.tap(find.text('后台下载'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('正在下载…'), findsNothing);
      body.add(content.sublist(2500));
      unawaited(body.close());
      await settle(tester, () => ready.isNotEmpty);
      expect(env.installer.installed, isEmpty);

      await open(tester);
      await settle(tester, () => shown('安装'));
      await tester.tap(find.text('安装'));
      await settle(tester, () => env.quits == 1);
      updates.dispose();
    });

    testWidgets('后台下载时重新打开弹窗：转回前台，下好直接装', (tester) async {
      final ready = <ReleaseInfo>[];
      updates.task.onReady = ready.add;
      await begin(tester);
      await tester.tap(find.text('后台下载'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await open(tester);
      expect(find.text('正在下载…'), findsOneWidget);
      body.add(content.sublist(2500));
      unawaited(body.close());
      await settle(tester, () => env.quits == 1);
      expect(ready, isEmpty);
      updates.dispose();
    });

    testWidgets('没法核对时不安装，可以打开发布页', (tester) async {
      await open(tester, info: release(source: UpdateSource.ghfastTop));
      await settle(tester, () => enabled(tester, '立即更新'));
      await tester.tap(find.text('立即更新'));
      await settle(tester, () => shown('重新下载'));
      expect(find.textContaining('暂时无法核对'), findsOneWidget);
      expect(env.installer.installed, isEmpty);
      await tester.tap(find.text('打开发布页'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        '${opened.single}',
        'https://ghfast.top/https://github.com/H2Omeow/NekoPlayer/releases/tag/v1.6.0',
      );
      updates.dispose();
    });

    testWidgets('换个下载源：从选中的来源开始下', (tester) async {
      await open(tester);
      await settle(tester, () => enabled(tester, '立即更新'));
      await tester.tap(find.text('换个下载源'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('ghfast.top'));
      await settle(tester, () => env.downloads.length == 2);
      expect(env.downloads, ['ghfast.top', 'github']);
      updates.task.cancel();
      await settle(tester, () => !updates.task.busy);
      updates.dispose();
    });

    testWidgets('认不出安装方式时只能打开发布页；忽略此版本会保存', (tester) async {
      env.installer.kind = null;
      await open(tester);
      await settle(tester, () => shown('打开发布页'));
      expect(find.text('立即更新'), findsNothing);
      await tester.tap(find.text('忽略此版本'));
      await settle(tester, () => store.value != null);
      expect(UpdatePreferences.decode(store.value).ignoredVersion, '1.6.0');
      updates.dispose();
    });
  });
}

Directory bundle(Directory directory, String version) {
  Directory(p.join(directory.path, 'data')).createSync(recursive: true);
  Directory(p.join(directory.path, 'lib')).createSync();
  File(p.join(directory.path, 'lib', 'a.so')).writeAsStringSync('a');
  for (final name in ['NekoPlayer', 'nekoplayer']) {
    File(p.join(directory.path, name)).writeAsStringSync('#!/bin/sh\n');
  }
  File(
    p.join(directory.path, 'release-info.json'),
  ).writeAsStringSync(jsonEncode({'version': version}));
  return directory;
}

/// 只记录命令；[realTar] 时 tar 真的运行（只碰测试自己的临时目录）。
class FakeProcesses extends UpdateProcesses {
  FakeProcesses({this.realTar = false});
  final bool realTar;
  final available = <String>{};
  final ran = <List<String>>[];
  final detached = <List<String>>[];
  int exitCode = 0;

  @override
  String? find(String name) => available.contains(name) ? '/bin/$name' : null;

  @override
  Future<({int exitCode, String output})> run(
    String executable,
    List<String> arguments,
  ) async {
    ran.add([executable, ...arguments]);
    if (realTar && p.basename(executable) == 'tar') {
      return super.run('tar', arguments);
    }
    return (exitCode: exitCode, output: '');
  }

  @override
  Future<void> detach(String executable, List<String> arguments) async =>
      detached.add([executable, ...arguments]);
}

/// 让「新目录换到原位置」这一步失败。
final class _FailSecondRename extends IOOverrides {
  _FailSecondRename(this.target);
  final String target;

  @override
  Directory createDirectory(String path) =>
      _RenameGuard(super.createDirectory(path), target);
}

class _RenameGuard implements Directory {
  _RenameGuard(this.inner, this.target);
  final Directory inner;
  final String target;

  @override
  String get path => inner.path;
  @override
  Directory get parent => _RenameGuard(inner.parent, target);
  @override
  bool existsSync() => inner.existsSync();
  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) => inner.list(recursive: recursive, followLinks: followLinks);
  @override
  Future<Directory> createTemp([String? prefix]) async =>
      _RenameGuard(await inner.createTemp(prefix), target);
  @override
  Future<FileSystemEntity> delete({bool recursive = false}) =>
      inner.delete(recursive: recursive);
  @override
  Future<Directory> rename(String newPath) {
    if (newPath == target && path.contains('.nekoplayer-update-')) {
      throw FileSystemException('occupied', newPath);
    }
    return inner.rename(newPath);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
