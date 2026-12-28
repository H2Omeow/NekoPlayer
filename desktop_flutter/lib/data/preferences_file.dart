import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:shared_preferences_platform_interface/types.dart';

import '../diagnostics/crash_log.dart';

/// 设置和数据都存在这一个文件里。
///
/// `shared_preferences` 的新旧两套接口在电脑上各缓存一整份内容，保存时又都把自己那份写回同一个文件，
/// 后写的会把另一边刚存的盖掉：登录、观看进度、歌单都可能变回旧的。这里让两套接口共用一份数据，
/// 文件还是原来那个，用到的地方也不用改。
///
/// 写文件在后台进行，先写好新的再换上去，中途断电或被杀掉时旧的还在。
class PreferencesFile {
  PreferencesFile._(this.file, this._values);

  final File file;
  final Map<String, Object> _values;

  static PreferencesFile? _installed;

  /// 在读任何设置之前调用一次。
  static Future<PreferencesFile> install({File? file}) async {
    final target = file ?? File('${(await getApplicationSupportDirectory()).path}/shared_preferences.json');
    final store = PreferencesFile._(target, await _read(target));
    SharedPreferencesStorePlatform.instance = _LegacyApi(store);
    SharedPreferencesAsyncPlatform.instance = _AsyncApi(store);
    return _installed = store;
  }

  /// 等改动都写进文件；退出软件前调用。
  static Future<void> flush() async {
    final store = _installed;
    if (store == null) return;
    for (var pending = store._next ?? store._running; pending != null; pending = store._next ?? store._running) {
      await pending;
    }
  }

  /// 正在写的一次，和排在它后面的一次；期间的改动都由后面那次一起带上。
  Future<bool>? _running;
  Future<bool>? _next;

  Future<bool> _change(void Function(Map<String, Object> values) edit) {
    edit(_values);
    return _next ??= _write();
  }

  Future<bool> _write() async {
    await _running;
    _next = null;
    return _running = _replace(file.path, Map.of(_values)).whenComplete(() => _running = null);
  }

  static Future<bool> _replace(String path, Map<String, Object> values) async {
    try {
      await Isolate.run(() => replaceFile(path, jsonEncode(values)));
      return true;
    } catch (failure, stack) {
      CrashLog.error('settings', 'Settings were not saved', error: failure, stack: stack);
      return false;
    }
  }

  static Future<Map<String, Object>> _read(File file) async {
    if (!await file.exists()) return {};
    try {
      final text = await file.readAsString();
      return {
        if (text.trim().isNotEmpty)
          for (final MapEntry(:key, :value) in (jsonDecode(text) as Map<String, dynamic>).entries)
            if (value is Object) key: value,
      };
    } catch (failure, stack) {
      CrashLog.error('settings', 'Settings file is damaged', error: failure, stack: stack);
      try {
        // 坏文件留着备查，挪开它才能继续保存新的
        await file.rename('${file.path}.damaged-${DateTime.now().millisecondsSinceEpoch}');
      } on FileSystemException {
        // 挪不开就在下次保存时盖掉
      }
      return {};
    }
  }
}

/// 先写好新的再换上去，写到一半断电时旧的还在。会卡住，放到后台的 isolate 里调用。
void replaceFile(String path, String text) {
  final target = FileSystemEntity.isLinkSync(path) ? File(path).resolveSymbolicLinksSync() : path;
  File(target).parent.createSync(recursive: true);
  final draft = File('$target.new')..writeAsStringSync(text, flush: true);
  // Windows 上别的程序（杀毒、备份）正开着文件时换不上去，等一会儿再试
  for (var attempt = 0; attempt < 5; attempt++) {
    try {
      draft.renameSync(target);
      return;
    } on FileSystemException {
      sleep(const Duration(milliseconds: 60));
    }
  }
  File(target).writeAsStringSync(text, flush: true);
  draft.deleteSync();
}

/// 旧接口 `SharedPreferences`，键带 `flutter.` 前缀。
class _LegacyApi extends SharedPreferencesStorePlatform {
  _LegacyApi(this.store);

  final PreferencesFile store;

  static bool _matches(PreferencesFilter filter, String key) =>
      key.startsWith(filter.prefix) && (filter.allowList?.contains(key) ?? true);

  static PreferencesFilter get _everything => PreferencesFilter(prefix: 'flutter.');

  @override
  Future<bool> clear() => clearWithParameters(ClearParameters(filter: _everything));

  @override
  Future<bool> clearWithParameters(ClearParameters parameters) =>
      store._change((values) => values.removeWhere((key, _) => _matches(parameters.filter, key)));

  @override
  Future<Map<String, Object>> getAll() => getAllWithParameters(GetAllParameters(filter: _everything));

  @override
  Future<Map<String, Object>> getAllWithParameters(GetAllParameters parameters) async => {
    for (final MapEntry(:key, :value) in store._values.entries)
      if (_matches(parameters.filter, key)) key: value,
  };

  @override
  Future<bool> remove(String key) => store._change((values) => values.remove(key));

  @override
  Future<bool> setValue(String valueType, String key, Object value) =>
      store._change((values) => values[key] = value);
}

/// 新接口 `SharedPreferencesAsync`，键就是写的那个。
final class _AsyncApi extends SharedPreferencesAsyncPlatform {
  _AsyncApi(this.store);

  final PreferencesFile store;

  Future<void> _set(String key, Object value) => store._change((values) => values[key] = value);

  Future<T?> _get<T extends Object>(String key) async => store._values[key] as T?;

  @override
  Future<void> setString(String key, String value, SharedPreferencesOptions options) => _set(key, value);

  @override
  Future<void> setBool(String key, bool value, SharedPreferencesOptions options) => _set(key, value);

  @override
  Future<void> setDouble(String key, double value, SharedPreferencesOptions options) => _set(key, value);

  @override
  Future<void> setInt(String key, int value, SharedPreferencesOptions options) => _set(key, value);

  @override
  Future<void> setStringList(String key, List<String> value, SharedPreferencesOptions options) =>
      _set(key, List.of(value));

  @override
  Future<String?> getString(String key, SharedPreferencesOptions options) => _get(key);

  @override
  Future<bool?> getBool(String key, SharedPreferencesOptions options) => _get(key);

  @override
  Future<double?> getDouble(String key, SharedPreferencesOptions options) => _get(key);

  @override
  Future<int?> getInt(String key, SharedPreferencesOptions options) => _get(key);

  @override
  Future<List<String>?> getStringList(String key, SharedPreferencesOptions options) async =>
      (await _get<List<Object?>>(key))?.cast<String>().toList();

  @override
  Future<void> clear(ClearPreferencesParameters parameters, SharedPreferencesOptions options) =>
      store._change((values) => values.removeWhere((key, _) => parameters.filter.allowList?.contains(key) ?? true));

  @override
  Future<Map<String, Object>> getPreferences(
    GetPreferencesParameters parameters,
    SharedPreferencesOptions options,
  ) async => {
    for (final MapEntry(:key, :value) in store._values.entries)
      if (parameters.filter.allowList?.contains(key) ?? true) key: value,
  };

  @override
  Future<Set<String>> getKeys(GetPreferencesParameters parameters, SharedPreferencesOptions options) async =>
      (await getPreferences(parameters, options)).keys.toSet();
}
