import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show ServicesBinding;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/library_store.dart';
import '../data/preferences_file.dart';
import '../diagnostics/app_info.dart';
import '../diagnostics/crash_guard.dart';
import '../diagnostics/crash_log.dart';
import 'hotfix.dart';
import 'hotfix_state.dart';
import 'update_checker.dart';
import 'update_installer.dart';
import 'update_task.dart';

Future<Directory> _updatesDirectory() async =>
    Directory(p.join((await getApplicationCacheDirectory()).path, 'updates'));

/// 装新版时退出本程序。直接要求退出，不受「关闭时最小化到托盘」影响。
Future<void> _quitForUpdate() async {
  CrashGuard.shutdown();
  // 正常退出卡住时兜底，否则安装程序会一直等
  Timer(const Duration(seconds: 3), () => exit(0));
  await PreferencesFile.flush();
  await ServicesBinding.instance.exitApplication(AppExitType.required);
}

/// 更新设置的持久化，沿用其他设置的 SharedPreferences JSON 存法。
class PreferencesUpdateStore implements LibraryStore {
  PreferencesUpdateStore(this.preferences);
  final SharedPreferencesAsync preferences;
  static const key = 'nekoplayer.flutter.updates.v1';
  @override
  Future<String?> read() => preferences.getString(key);
  @override
  Future<void> write(String value) => preferences.setString(key, value);
}

enum UpdateStatus { available, upToDate, failed }

/// 一次检查的结果。
class UpdateResult {
  const UpdateResult._(
    this.status, {
    this.release,
    this.failure,
    this.statusCode,
  });

  const UpdateResult.available(ReleaseInfo release)
    : this._(UpdateStatus.available, release: release);

  const UpdateResult.upToDate(ReleaseInfo release)
    : this._(UpdateStatus.upToDate, release: release);

  const UpdateResult.failed(UpdateFailure failure, {int? statusCode})
    : this._(UpdateStatus.failed, failure: failure, statusCode: statusCode);

  final UpdateStatus status;
  final ReleaseInfo? release;
  final UpdateFailure? failure;
  final int? statusCode;
}

/// 检查更新的状态与设置：手动检查、每次启动后的自动检查、忽略某个版本，
/// 以及软件内的下载安装（[task]）。
class UpdateController extends ChangeNotifier {
  UpdateController({
    required LibraryStore store,
    UpdateChecker? checker,
    UpdateInstaller? installer,
    UpdateDownloadTransport? downloadTransport,
    Future<Directory> Function()? directory,
    Future<void> Function()? quit,
    HotfixRuntime? hotfix,
    Future<void> Function()? relaunch,
    String currentVersion = appVersion,
  }) : _store = store,
       _checker = checker ?? UpdateChecker(currentVersion: currentVersion),
       _quit = quit ?? _quitForUpdate,
       _relaunch = relaunch ?? relaunchAfterExit,
       currentVersion = normalizeVersion(currentVersion) {
    if (hotfix ?? HotfixRuntime.current case final runtime?) {
      this.hotfix = HotfixController(
        runtime: runtime,
        checker: _checker,
        sources: () => downloadSources,
        currentVersion: this.currentVersion,
        transport: downloadTransport,
      );
    }
    task = UpdateTask(
      checker: _checker,
      sources: () => downloadSources,
      directory: directory ?? _updatesDirectory,
      quit: _quit,
      currentVersion: this.currentVersion,
      installer: installer,
      transport: downloadTransport,
    );
  }

  final LibraryStore _store;
  final UpdateChecker _checker;

  final Future<void> Function() _quit;
  final Future<void> Function() _relaunch;

  late final UpdateTask task;

  /// 热更新；这份软件不支持时为 null。
  HotfixController? hotfix;

  /// 当前版本号（不带构建号），如 `1.5.2`。
  final String currentVersion;

  UpdatePreferences _preferences = const UpdatePreferences();
  Future<void>? _loading;
  Future<ReleaseInfo>? _fetching;
  Timer? _autoTimer;
  bool _checking = false;
  bool _patching = false;
  bool _disposed = false;

  UpdatePreferences get preferences => _preferences;
  bool get autoCheck => _preferences.autoCheck;
  bool get checking => _checking;

  /// 正在下载补丁。
  bool get patching => _patching;

  /// 「热更新」开关；还没问过用户时为 null。
  bool? get hotfixChoice => _preferences.hotfix;

  /// 「更新源」设置：[updateSourceChoices] 之一。
  String get sourceChoice => _preferences.source;
  String get customMirror => _preferences.customMirror;

  /// 「换个下载源」里可选的源。
  List<UpdateSource> get downloadSources =>
      downloadSourcesFor(_preferences.customMirror);

  /// 读取已保存的设置；多次调用只读一次。
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    try {
      _preferences = UpdatePreferences.decode(await _store.read());
    } catch (_) {
      // 读不到就用默认值（自动检查开启）
    }
    _notify();
  }

  Future<void> setAutoCheck(bool value) async {
    await load();
    _preferences = _preferences.copyWith(autoCheck: value);
    _notify();
    await _save();
  }

  Future<void> setHotfix(bool value) async {
    await load();
    _preferences = _preferences.copyWith(hotfix: value);
    _notify();
    await _save();
  }

  /// 能热更新就把 [release] 的补丁下好，返回 true 表示下次启动时生效；返回 false 时走完整更新。
  Future<bool> prepareHotfix(ReleaseInfo release) async {
    await load();
    final hotfix = this.hotfix;
    if (hotfix == null || _disposed || hotfixChoice != true) return false;
    _patching = true;
    _notify();
    try {
      return await hotfix.prepare(release);
    } finally {
      _patching = false;
      _notify();
    }
  }

  /// 「立即重启」：新进程等这个退出以后再启动，不然会以为软件已经开着。
  Future<bool> restart() async {
    try {
      await _relaunch();
    } catch (failure) {
      CrashLog.info('hotfix', 'cannot restart: $failure');
      return false;
    }
    await _quit();
    return true;
  }

  /// 切换更新源。选自定义镜像时要同时给出前缀（会校验并补结尾的 `/`），
  /// 前缀不合法时返回 false 且不做改动。
  Future<bool> setSource(String choice, {String? customMirror}) async {
    await load();
    if (!updateSourceChoices.contains(choice)) return false;
    var mirror = _preferences.customMirror;
    if (customMirror != null) {
      final normalized = normalizeMirrorPrefix(customMirror);
      if (normalized == null) return false;
      mirror = normalized;
    }
    if (choice == updateSourceCustom && mirror.isEmpty) return false;
    _preferences = _preferences.copyWith(source: choice, customMirror: mirror);
    _notify();
    await _save();
    return true;
  }

  /// 「忽略此版本」：之后自动检查不再为这个版本弹窗，手动检查仍会显示。
  Future<void> ignore(ReleaseInfo release) async {
    await load();
    _preferences = _preferences.copyWith(ignoredVersion: release.version);
    _notify();
    await _save();
  }

  /// 手动检查：比当前版本新就提示（不管是否被忽略过）。
  Future<UpdateResult> checkNow() => _check(manual: true);

  /// 自动检查：开关关闭、已是最新、版本被忽略或检查失败时都返回 null。失败只写日志，不打扰用户。
  Future<ReleaseInfo?> runAutoCheck() async {
    await load();
    if (_disposed || !autoCheck) return null;
    final result = await _check(manual: false);
    return result.status == UpdateStatus.available ? result.release : null;
  }

  /// 应用启动后延迟 [delay] 在后台自动检查一次；发现可提示的新版本时调用 [onAvailable]。
  void scheduleAutoCheck(
    void Function(ReleaseInfo release) onAvailable, {
    Duration delay = const Duration(seconds: 8),
  }) {
    _autoTimer?.cancel();
    _autoTimer = Timer(delay, () async {
      await task.cleanUp();
      final release = await runAutoCheck();
      if (release != null && !_disposed) onAvailable(release);
    });
  }

  Future<UpdateResult> _check({required bool manual}) async {
    await load();
    _checking = true;
    _notify();
    try {
      // 自动检查进行中又点了手动检查时，共用同一个请求
      final release = await (_fetching ??= _checker.fetchLatest(
        sources: _preferences.sources,
      ));
      final offer = shouldOfferUpdate(
        release,
        currentVersion: currentVersion,
        ignoredVersion: _preferences.ignoredVersion,
        manual: manual,
      );
      return offer
          ? UpdateResult.available(release)
          : UpdateResult.upToDate(release);
    } on UpdateCheckException catch (failure) {
      CrashLog.info(
        'update',
        '${manual ? 'manual' : 'automatic'} update check failed: $failure',
      );
      return UpdateResult.failed(
        failure.failure,
        statusCode: failure.statusCode,
      );
    } catch (failure) {
      CrashLog.info('update', 'update check failed: $failure');
      return const UpdateResult.failed(UpdateFailure.network);
    } finally {
      _fetching = null;
      _checking = false;
      _notify();
    }
  }

  Future<void> _save() async {
    try {
      await _store.write(_preferences.encode());
    } catch (_) {
      // 写不进去只影响下次启动，不影响本次
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _autoTimer?.cancel();
    task.dispose();
    super.dispose();
  }
}
