import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;

import '../diagnostics/crash_log.dart';

/// 热更新补丁放在哪、状态怎么记。启动器按同一份文件决定用不用补丁，
/// 规则和各个键的意思写在 `native/hotfix_state.h`，两边要一起改。
const hotfixStateName = 'state.txt';
const _maxStateSize = 4096;

/// 版本号会拼进文件名。
bool isSafeHotfixVersion(String version) =>
    RegExp(r'^\d[0-9A-Za-z.\-]{0,40}$').hasMatch(version) && !version.contains('..');

String hotfixLibraryName(String version) => 'app-$version.so';

/// 每行一个 `键=值`；有一行不对就当整份是坏的，返回空表。
Map<String, String> parseHotfixState(String text) {
  if (text.isEmpty || text.length > _maxStateSize || !text.endsWith('\n')) return {};
  final state = <String, String>{};
  for (final line in text.substring(0, text.length - 1).split('\n')) {
    final match = RegExp(r'^([ -<>-~]+)=([ -~]+)$').firstMatch(line);
    if (match == null || state.containsKey(match.group(1))) return {};
    state[match.group(1)!] = match.group(2)!;
  }
  return state;
}

String encodeHotfixState(Map<String, String> state) =>
    [for (final entry in state.entries) '${entry.key}=${entry.value}\n'].join();

/// 放补丁的文件夹。都是几百字节的小文件，用同步读写，免得几处同时改互相覆盖。
class HotfixFolder {
  const HotfixFolder(this.directory);
  final Directory directory;

  File get stateFile => File(p.join(directory.path, hotfixStateName));
  File library(String version) => File(p.join(directory.path, hotfixLibraryName(version)));

  Map<String, String> read() {
    try {
      if (stateFile.lengthSync() > _maxStateSize) return {};
      return parseHotfixState(stateFile.readAsStringSync());
    } on FileSystemException {
      return {};
    }
  }

  /// 写到一半断电也不能留下半份，所以先写旁边再改名。
  void write(Map<String, String> state) {
    directory.createSync(recursive: true);
    final next = File('${stateFile.path}.$pid.tmp')..writeAsStringSync(encodeHotfixState(state), flush: true);
    next.renameSync(stateFile.path);
  }

  static final _ours = RegExp(r'^(?:app-.+\.so|.+\.part|state\.txt(?:\..+)?)$');

  /// 删掉用不着的补丁和没下完的文件；正在用的文件 Windows 删不掉，下次再删。
  void clean({Set<String> keep = const {}, bool state = false}) {
    if (!directory.existsSync()) return;
    final kept = {if (!state) hotfixStateName, for (final version in keep) hotfixLibraryName(version)};
    for (final entity in directory.listSync(followLinks: false)) {
      final name = p.basename(entity.path);
      if (entity is Directory || kept.contains(name) || !_ours.hasMatch(name)) continue;
      try {
        entity.deleteSync();
      } on FileSystemException {
        // 下次启动再清
      }
    }
  }
}

/// 这次启动的情况，由启动器通过环境变量告诉我们。
class HotfixRuntime {
  HotfixRuntime({required this.installed, required this.target, required this.folder, this.active, this.failed});

  /// 不支持热更新时（32 位 x86、调试版、测试里）返回 null。
  static HotfixRuntime? fromEnvironment(String target, [Map<String, String>? environment]) {
    final values = environment ?? Platform.environment;
    final installed = values['NEKOPLAYER_INSTALLED_VERSION'] ?? '';
    final folder = values['NEKOPLAYER_HOTFIX_DIR'] ?? '';
    if (folder.isEmpty || !p.isAbsolute(folder) || !isSafeHotfixVersion(installed)) return null;
    String? version(String name) {
      final value = values[name] ?? '';
      return isSafeHotfixVersion(value) ? value : null;
    }

    return HotfixRuntime(
      installed: installed,
      target: target,
      folder: HotfixFolder(Directory(folder)),
      active: version('NEKOPLAYER_HOTFIX_ACTIVE'),
      failed: version('NEKOPLAYER_HOTFIX_FAILED'),
    );
  }

  /// 真正启动的软件才有；测试里是 null。
  static HotfixRuntime? current;

  /// 装着的版本，不是正在运行的补丁的版本。
  final String installed;

  /// 形如 `linux-x64`，和 `hotfix.json` 里的键相同。
  final String target;
  final HotfixFolder folder;

  /// 这次正在用的补丁。
  final String? active;

  /// 没能启动、这次刚被放弃的补丁。
  final String? failed;

  bool _framed = false;
  bool _settled = false;
  Timer? _timer;

  /// 状态文件，不是给现在这份软件写的就当没有。
  Map<String, String> state() {
    final state = folder.read();
    return state['installed'] == installed && state['target'] == target ? state : {};
  }

  void _update(void Function(Map<String, String> state) change) {
    try {
      final next = state();
      if (next.isEmpty) return;
      change(next);
      folder.write(next);
    } on FileSystemException catch (failure) {
      CrashLog.info('hotfix', 'cannot store the state: $failure');
    }
  }

  /// 装了新的完整版以后，旧补丁没用了。
  void tidy() {
    CrashLog.info(
      'hotfix',
      'installed $installed${active == null ? '' : ', running $active'}${failed == null ? '' : ', gave up on $failed'}',
    );
    try {
      final state = this.state();
      folder.clean(keep: {?state['patch'], ?active}, state: state.isEmpty);
    } on FileSystemException catch (failure) {
      CrashLog.info('hotfix', 'cannot tidy up: $failure');
    }
  }

  /// 第一帧画出来 5 秒后算启动成功。
  void watch({Duration delay = const Duration(seconds: 5)}) {
    if (active == null) return;
    unawaited(
      WidgetsBinding.instance.waitUntilFirstFrameRasterized.then((_) {
        _framed = true;
        _timer = Timer(delay, settle);
      }),
    );
  }

  void settle() {
    if (active == null || _settled) return;
    _settled = true;
    _update((state) {
      if (state['patch'] == active) state['tries'] = '0';
    });
  }

  /// 补丁没有问题，只是没跑满 5 秒：把启动器加的那一次减回去。
  /// 软件已经开着时再点一次图标，新进程马上就退出，不能算失败。
  void giveBack() {
    if (active == null || _settled) return;
    _settled = true;
    _timer?.cancel();
    _update((state) {
      final tries = int.tryParse(state['tries'] ?? '') ?? 0;
      if (state['patch'] == active && tries > 0) state['tries'] = '${tries - 1}';
    });
  }

  /// 正常退出。画面都没出来就退出的仍然算一次失败。
  void closed() {
    if (_framed) giveBack();
  }

  /// 这个补丁是不是第一次生效；问过一次以后就不再是了。
  bool takeFirstRun() {
    final version = active;
    if (version == null) return false;
    final state = this.state();
    if (state['patch'] != version || state['told'] == version) return false;
    _update((state) => state['told'] = version);
    return true;
  }
}
