import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../data/portable.dart';
import '../domain/cpu_architecture.dart';
import 'update_checker.dart';

/// 启动外部程序的出口，测试里换成假的。只收参数数组，不经过 shell 拼接。
class UpdateProcesses {
  const UpdateProcesses();

  /// 运行到结束，返回退出码和标准输出。
  Future<({int exitCode, String output})> run(
    String executable,
    List<String> arguments,
  ) async {
    final result = await Process.run(executable, arguments);
    return (exitCode: result.exitCode, output: '${result.stdout}');
  }

  /// 启动后不再管它，本程序退出也不影响它。
  Future<void> detach(String executable, List<String> arguments) async {
    await Process.start(executable, arguments, mode: ProcessStartMode.detached);
  }

  /// 在 PATH 里找程序的完整路径。
  String? find(String name) {
    final separator = Platform.isWindows ? ';' : ':';
    for (final directory in (Platform.environment['PATH'] ?? '').split(
      separator,
    )) {
      if (directory.isEmpty) continue;
      final candidate = p.join(directory, name);
      if (File(candidate).existsSync()) return candidate;
    }
    return null;
  }
}

/// 安装动作做到哪一步。
enum InstallOutcome {
  /// 已装好或安装程序已接手，本程序应立即退出，新版会自己启动。
  quit,

  /// 交给系统的安装程序（或打开了所在文件夹），由用户完成。
  handedOff,

  /// 用户在授权框里点了取消。
  cancelled,
}

class UpdateInstallException implements Exception {
  const UpdateInstallException(this.message);
  final String message;
  @override
  String toString() => 'UpdateInstallException: $message';
}

/// 把下载好并校验过的安装包装上。
abstract class UpdateInstaller {
  CpuArchitecture get architecture;

  /// 这份软件是怎么装上的，决定下载哪种包；认不出来返回 null（只能打开发布页）。
  Future<UpdatePackageKind?> detect();

  Future<InstallOutcome> install(
    File package,
    UpdatePackageKind kind, {
    required String version,
  });
}

UpdateInstaller createUpdateInstaller() =>
    Platform.isWindows ? WindowsUpdateInstaller() : LinuxUpdateInstaller();

/// 本程序退出后重新启动它自己。
Future<void> relaunchAfterExit() =>
    Platform.isWindows ? WindowsUpdateInstaller().relaunchSelf() : LinuxUpdateInstaller().relaunchSelf();

class WindowsUpdateInstaller implements UpdateInstaller {
  WindowsUpdateInstaller({
    this.processes = const UpdateProcesses(),
    CpuArchitecture? architecture,
    bool? portable,
  }) : architecture = architecture ?? CpuArchitecture.current,
       portable = portable ?? portableFolder() != null;

  final UpdateProcesses processes;
  final bool portable;

  @override
  final CpuArchitecture architecture;

  /// Inno Setup 的静默参数。`/relaunch=1` 是安装脚本自定义的：装完启动新版。
  static const arguments = [
    '/SILENT',
    '/SUPPRESSMSGBOXES',
    '/NORESTART',
    '/CLOSEAPPLICATIONS',
    '/FORCECLOSEAPPLICATIONS',
    '/relaunch=1',
  ];

  /// 新进程的启动器会先等这个进程退出（windows/runner/hotfix.cpp）。
  Future<void> relaunchSelf() => processes.detach(Platform.resolvedExecutable, ['--after-exit=$pid']);

  @override
  Future<UpdatePackageKind?> detect() async => portable
      ? UpdatePackageKind.windowsPortable
      : UpdatePackageKind.windowsSetup.supports(architecture)
      ? UpdatePackageKind.windowsSetup
      : null;

  @override
  Future<InstallOutcome> install(
    File package,
    UpdatePackageKind kind, {
    required String version,
  }) async {
    if (kind == UpdatePackageKind.windowsPortable) {
      // 程序开着时自己的文件换不掉，把压缩包指给用户，由用户退出后解压覆盖
      await processes.detach('explorer.exe', ['/select,', package.path]);
      return InstallOutcome.handedOff;
    }
    await processes.detach(package.path, arguments);
    return InstallOutcome.quit;
  }
}

class LinuxUpdateInstaller implements UpdateInstaller {
  LinuxUpdateInstaller({
    this.processes = const UpdateProcesses(),
    String? executable,
    CpuArchitecture? architecture,
    Map<String, String>? environment,
    this.systemDirectory = '/usr/lib/nekoplayer',
    this.dpkgRecord = '/var/lib/dpkg/info/nekoplayer.list',
    this.pacmanDatabase = '/var/lib/pacman/local',
  }) : executable = executable ?? Platform.resolvedExecutable,
       environment = environment ?? Platform.environment,
       architecture = architecture ?? CpuArchitecture.current;

  final UpdateProcesses processes;
  final String executable;
  final Map<String, String> environment;
  final String systemDirectory;
  final String dpkgRecord;
  final String pacmanDatabase;
  @override
  final CpuArchitecture architecture;

  String get _directory => p.dirname(executable);

  /// 等旧进程退出再启动新版：单实例端口还被旧进程占着时，新进程会直接退出。
  /// 脚本是固定的，进程号和路径作为参数传入。
  static const _relaunchScript =
      'n=0; while kill -0 "\$1" 2>/dev/null && [ \$n -lt 150 ]; '
      'do sleep 0.2; n=\$((n+1)); done; exec "\$2"';

  Future<void> _relaunch(String program) => processes.detach('/bin/sh', [
    '-c',
    _relaunchScript,
    'nekoplayer-update',
    '$pid',
    program,
  ]);

  Future<void> relaunchSelf() => _relaunch(_appImage ?? executable);

  /// 从 AppImage 里启动时，那个文件的位置。
  String? get _appImage {
    final file = environment['APPIMAGE'], mounted = environment['APPDIR'];
    return file != null && mounted != null && p.isWithin(mounted, executable) && File(file).existsSync() ? file : null;
  }

  /// 用我们发布的包装的；从 AUR 之类装的 nekoplayer-bin 由那边更新。
  bool get _installedByPacman {
    final database = Directory(pacmanDatabase);
    return database.existsSync() &&
        database.listSync().any((entry) => RegExp(r'^nekoplayer-\d').hasMatch(p.basename(entry.path)));
  }

  @override
  Future<UpdatePackageKind?> detect() async {
    if (_appImage != null) return UpdatePackageKind.appImage;
    if (p.equals(_directory, systemDirectory)) {
      if (File(dpkgRecord).existsSync()) return UpdatePackageKind.deb;
      if (_installedByPacman) return UpdatePackageKind.pacman;
      if (processes.find('rpm') case final rpm?) {
        final query = await processes.run(rpm, ['-q', 'nekoplayer']);
        if (query.exitCode == 0) return UpdatePackageKind.rpm;
      }
      return null;
    }
    return _looksLikeBundle(_directory) ? UpdatePackageKind.tarball : null;
  }

  @override
  Future<InstallOutcome> install(
    File package,
    UpdatePackageKind kind, {
    required String version,
  }) => switch (kind) {
    UpdatePackageKind.tarball => _replaceBundle(package, version),
    UpdatePackageKind.appImage => _replaceAppImage(package),
    _ => _installPackage(package, kind),
  };

  // ---------- AppImage ----------

  /// 先在旁边放好新文件再改名换上：正在运行的这份仍然开着旧文件，不受影响。
  Future<InstallOutcome> _replaceAppImage(File package) async {
    final current = _appImage;
    if (current == null) throw const UpdateInstallException('not running from an AppImage');
    final next = File('$current.new');
    try {
      await package.copy(next.path);
      final result = await processes.run('/bin/chmod', ['755', next.path]);
      if (result.exitCode != 0) throw UpdateInstallException('chmod exit ${result.exitCode}');
      await next.rename(current);
    } on FileSystemException {
      try {
        await next.delete();
      } on FileSystemException {
        // 没有写成，也就没有要删的
      }
      // 没有写权限，自己换不了
      return _open(package.parent.path);
    }
    await _relaunch(current);
    return InstallOutcome.quit;
  }

  // ---------- deb / rpm / pacman ----------

  Future<InstallOutcome> _installPackage(
    File package,
    UpdatePackageKind kind,
  ) async {
    final pkexec = processes.find('pkexec');
    final command = _packageCommand(package.path, kind);
    if (pkexec == null || command == null) return _open(package.path);
    final result = await processes.run(pkexec, command);
    switch (result.exitCode) {
      case 0:
        await _relaunch('/usr/bin/nekoplayer');
        return InstallOutcome.quit;
      case 126:
        return InstallOutcome.cancelled;
      case 127:
        // 没有授权代理，或没通过授权
        return _open(package.path);
      default:
        throw UpdateInstallException(
          '${p.basename(command.first)} exit ${result.exitCode}',
        );
    }
  }

  List<String>? _packageCommand(String path, UpdatePackageKind kind) {
    if (kind == UpdatePackageKind.deb) {
      final apt = processes.find('apt-get');
      return apt == null ? null : [apt, 'install', '-y', path];
    }
    if (kind == UpdatePackageKind.pacman) {
      final pacman = processes.find('pacman');
      return pacman == null ? null : [pacman, '-U', '--noconfirm', path];
    }
    if (processes.find('dnf') case final dnf?) {
      return [dnf, 'install', '-y', path];
    }
    if (processes.find('zypper') case final zypper?) {
      // 安装包没有 RPM 签名，完整性已经用 SHA-256 核对过
      return [
        zypper,
        '--non-interactive',
        'install',
        '--allow-unsigned-rpm',
        path,
      ];
    }
    return null;
  }

  Future<InstallOutcome> _open(String path) async {
    final opener = processes.find('xdg-open');
    if (opener == null) {
      throw const UpdateInstallException('xdg-open not found');
    }
    await processes.detach(opener, [path]);
    return InstallOutcome.handedOff;
  }

  // ---------- 便携版 ----------

  static const _bundleFiles = ['NekoPlayer', 'nekoplayer', 'release-info.json'];
  static const _bundleDirectories = ['data', 'lib'];

  static bool _looksLikeBundle(String directory) =>
      _bundleFiles.every(
        (name) => File(p.join(directory, name)).existsSync(),
      ) &&
      _bundleDirectories.every(
        (name) => Directory(p.join(directory, name)).existsSync(),
      );

  Future<InstallOutcome> _replaceBundle(File package, String version) async {
    final current = Directory(_directory);
    final Directory staging;
    try {
      staging = await current.parent.createTemp('.nekoplayer-update-');
    } on FileSystemException {
      // 没有写权限，自己换不了
      return _open(package.parent.path);
    }
    try {
      final next = await _extract(package, staging, version);
      await _swap(current, next);
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        // 留下一个临时目录不影响使用
      }
    }
    await _relaunch(p.join(current.path, 'NekoPlayer'));
    return InstallOutcome.quit;
  }

  Future<Directory> _extract(
    File package,
    Directory staging,
    String version,
  ) async {
    final tar = processes.find('tar');
    if (tar == null) throw const UpdateInstallException('tar not found');
    final listing = await processes.run(tar, ['-tzf', package.path]);
    final names = const LineSplitter()
        .convert(listing.output)
        .where((name) => name.isNotEmpty);
    if (listing.exitCode != 0 || names.isEmpty) {
      throw const UpdateInstallException('unreadable archive');
    }
    for (final name in names) {
      final parts = name.split('/');
      if (parts.first != 'NekoPlayer' || parts.contains('..')) {
        throw UpdateInstallException('unexpected path in archive: $name');
      }
    }
    final extracted = await processes.run(tar, [
      '-xzf',
      package.path,
      '-C',
      staging.path,
      '--no-same-owner',
    ]);
    if (extracted.exitCode != 0) {
      throw UpdateInstallException('tar exit ${extracted.exitCode}');
    }
    final next = Directory(p.join(staging.path, 'NekoPlayer'));
    if (!_looksLikeBundle(next.path)) {
      throw const UpdateInstallException('incomplete bundle');
    }
    await for (final entity in next.list(recursive: true, followLinks: false)) {
      if (entity is! Link) continue;
      final target = await entity.target();
      final resolved = p.normalize(p.join(entity.parent.path, target));
      if (p.isAbsolute(target) || !p.isWithin(next.path, resolved)) {
        throw UpdateInstallException('link leaves the bundle: ${entity.path}');
      }
    }
    final Object? info;
    try {
      info = jsonDecode(
        await File(p.join(next.path, 'release-info.json')).readAsString(),
      );
    } on FormatException {
      throw const UpdateInstallException('invalid release-info.json');
    }
    if (info is! Map || info['version'] != version) {
      throw const UpdateInstallException('unexpected version in archive');
    }
    return next;
  }

  /// 旧目录改名留底，新目录换上来；换不上就改回去。
  Future<void> _swap(Directory current, Directory next) async {
    final backup = await _backupPath(current.path, next);
    await current.rename(backup);
    try {
      await next.rename(current.path);
    } catch (_) {
      await Directory(backup).rename(current.path);
      rethrow;
    }
  }

  /// 上一次留下的 `.previous` 会被替换；里面有安装包以外的东西（用户自己放的文件）时
  /// 不删，换个名字。
  Future<String> _backupPath(String current, Directory next) async {
    final known = {
      await for (final entity in next.list(followLinks: false))
        p.basename(entity.path),
    };
    for (var index = 0; ; index++) {
      final path = '$current.previous${index == 0 ? '' : '-$index'}';
      final type = await FileSystemEntity.type(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) return path;
      if (type != FileSystemEntityType.directory || !_looksLikeBundle(path)) {
        continue;
      }
      final extras = await Directory(path)
          .list(followLinks: false)
          .any((entity) => !known.contains(p.basename(entity.path)));
      if (extras) continue;
      await Directory(path).delete(recursive: true);
      return path;
    }
  }
}
