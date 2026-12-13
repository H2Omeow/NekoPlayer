import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/library_store.dart';
import '../diagnostics/app_info.dart';
import '../diagnostics/crash_log.dart';
import 'update_checker.dart';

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

/// 检查更新的状态与设置：手动检查、启动后的自动检查（24 小时节流）、忽略某个版本。
class UpdateController extends ChangeNotifier {
  UpdateController({
    required LibraryStore store,
    UpdateChecker? checker,
    DateTime Function()? clock,
    String currentVersion = appVersion,
  }) : _store = store,
       _checker = checker ?? UpdateChecker(currentVersion: currentVersion),
       _clock = clock ?? DateTime.now,
       currentVersion = normalizeVersion(currentVersion);

  final LibraryStore _store;
  final UpdateChecker _checker;
  final DateTime Function() _clock;

  /// 当前版本号（不带构建号），如 `1.5.2`。
  final String currentVersion;

  UpdatePreferences _preferences = const UpdatePreferences();
  Future<void>? _loading;
  Future<ReleaseInfo>? _fetching;
  Timer? _autoTimer;
  bool _checking = false;
  bool _disposed = false;

  UpdatePreferences get preferences => _preferences;
  bool get autoCheck => _preferences.autoCheck;
  bool get checking => _checking;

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

  /// 自动检查：开关关闭、距上次检查不足 24 小时、已是最新、版本被忽略或检查失败时
  /// 都返回 null。失败只写日志，不打扰用户。
  Future<ReleaseInfo?> runAutoCheck() async {
    await load();
    if (_disposed || !autoCheckDue(_preferences, _clock())) return null;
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
      _preferences = _preferences.copyWith(
        lastCheckedAt: _clock().millisecondsSinceEpoch,
      );
      await _save();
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
      // 写不进去只影响下次启动是否重复检查，不影响本次
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _autoTimer?.cancel();
    super.dispose();
  }
}
