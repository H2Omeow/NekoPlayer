import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../diagnostics/app_info.dart';
import '../diagnostics/crash_log.dart';
import '../update/update_checker.dart';
import '../update/update_task.dart' show UpdateDownload, UpdateDownloadTransport, openUpdateDownload;
import 'extension_catalog.dart';

enum ExtensionStage {
  /// 这台电脑用不了。
  unsupported,
  absent,
  downloading,

  /// 下到一半停着，可以接着下。
  paused,
  verifying,
  installed,
  failed,
}

enum ExtensionFailure {
  /// 几个来源都没下成。
  network,

  /// 下来的内容和记着的校验值不一样，已经删掉。
  mismatch,

  /// 写不进磁盘。
  storage,
}

class _Stopped implements Exception {
  const _Stopped();
}

/// 一个可以按需下载的扩展：下载（能接着上次的下）、核对、删除。离开页面照样下载。
class AppExtension extends ChangeNotifier {
  AppExtension({
    required this.spec,
    required Future<Directory> Function() root,
    List<UpdateSource> Function()? sources,
    UpdateDownloadTransport? transport,
    this.stallTimeout = const Duration(seconds: 20),
    this.retryDelay = const Duration(seconds: 1),
  }) : _root = root,
       _sources = sources ?? (() => UpdateSource.builtins),
       _transport = transport ?? openUpdateDownload {
    if (spec == null) _stage = ExtensionStage.unsupported;
  }

  /// null 是这台电脑用不了。
  final ExtensionSpec? spec;
  final Future<Directory> Function() _root;
  final List<UpdateSource> Function() _sources;
  final UpdateDownloadTransport _transport;

  /// 这么久没收到数据就算断了。
  final Duration stallTimeout;
  final Duration retryDelay;

  ExtensionStage _stage = ExtensionStage.absent;
  ExtensionFailure? _failure;
  Directory? _directory;
  final _done = <String>{};
  int _part = 0;
  Completer<void>? _stop;
  void Function()? _close;
  Future<void>? _running;
  Future<void>? _loading;
  bool _disposed = false;
  DateTime _notifiedAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 删除前要先停下正在用它的事。
  Future<void> Function()? onRemove;

  ExtensionStage get stage => _stage;
  ExtensionFailure? get failure => _failure;
  bool get supported => spec != null;
  bool get installed => _stage == ExtensionStage.installed;
  bool get busy => _stage == ExtensionStage.downloading || _stage == ExtensionStage.verifying;
  int get total => spec?.size ?? 0;

  /// 已经下了多少字节，按解开以后的大小算。
  int get received => [
    for (final file in spec?.files ?? const <ExtensionFile>[])
      if (_done.contains(file.name)) file.size,
  ].fold(_part, (sum, size) => sum + size).clamp(0, total);

  double get progress => total == 0 ? 0 : received / total;

  /// 装好以后文件在哪。
  Directory get directory => _directory!;
  File file(String name) => File(p.join(directory.path, name));

  void _set(ExtensionStage stage, [ExtensionFailure? failure]) {
    _stage = stage;
    _failure = failure;
    _notify();
  }

  void _notify() {
    if (_disposed) return;
    _notifiedAt = DateTime.now();
    notifyListeners();
  }

  /// 看看以前下过没有。
  Future<void> load() => _loading ??= _load();

  Future<void> _load() async {
    final spec = this.spec;
    if (spec == null) return;
    try {
      final directory = _directory = Directory(p.join((await _root()).path, spec.id));
      await _sweep();
      if (!await directory.exists()) return;
      final record = await _readRecord();
      for (final file in spec.files) {
        final saved = this.file(file.name);
        // 内容在下好时核对过，这里只看大小：每次启动都读两百多兆太慢
        if (record[file.name] == file.sha256 && await saved.exists() && await saved.length() == file.size) {
          _done.add(file.name);
        } else {
          _part = [_part, await _length(_raw(file)), await _unpackedLength(file)].reduce((a, b) => a > b ? a : b);
        }
      }
      if (_done.length == spec.files.length) {
        _set(ExtensionStage.installed);
      } else if (received > 0) {
        _set(ExtensionStage.paused);
      }
    } on FileSystemException catch (failure) {
      CrashLog.info('extension', 'cannot read ${spec.id}: $failure');
    }
  }

  File get _record => file('installed.json');
  File _raw(ExtensionFile file) => this.file('${file.name}.part');
  File _packed(ExtensionFile file) => this.file('${file.name}.gz.part');

  Future<int> _unpackedLength(ExtensionFile file) async => await _length(_packed(file)) * file.size ~/ file.packedSize;

  static Future<int> _length(File file) async => await file.exists() ? await file.length() : 0;

  Future<Map<String, Object?>> _readRecord() async {
    try {
      final saved = jsonDecode(await _record.readAsString());
      return saved is Map<String, Object?> ? saved : const {};
    } catch (_) {
      return const {};
    }
  }

  /// 开始下载，或者接着上次的下。下完、暂停或失败时返回，不抛错误。
  Future<void> download() async {
    await load();
    if (spec == null || installed || _disposed) return;
    await (_running ??= _download().whenComplete(() => _running = null));
  }

  Future<void> _download() async {
    final spec = this.spec!;
    final stop = _stop = Completer<void>();
    _set(ExtensionStage.downloading);
    try {
      await directory.create(recursive: true);
      for (final file in spec.files) {
        if (_done.contains(file.name)) continue;
        _part = 0;
        final failure = await _obtain(file, stop);
        if (failure != null) {
          _set(ExtensionStage.failed, failure);
          return;
        }
        _done.add(file.name);
        _part = 0;
        await _record.writeAsString(
          jsonEncode({
            for (final file in spec.files)
              if (_done.contains(file.name)) file.name: file.sha256,
          }),
          flush: true,
        );
        _set(ExtensionStage.downloading);
      }
      _set(ExtensionStage.installed);
    } on _Stopped {
      _set(received > 0 ? ExtensionStage.paused : ExtensionStage.absent);
    } on FileSystemException catch (failure) {
      CrashLog.info('extension', 'cannot store ${spec.id}: $failure');
      _set(ExtensionStage.failed, ExtensionFailure.storage);
    } catch (failure) {
      CrashLog.info('extension', '${spec.id} failed: $failure');
      _set(ExtensionStage.failed, ExtensionFailure.network);
    }
  }

  /// 依次试各个来源，下好并核对过时返回 null。
  Future<ExtensionFailure?> _obtain(ExtensionFile file, Completer<void> stop) async {
    var failure = ExtensionFailure.network;
    await this.file(file.name).parent.create(recursive: true);
    final routes = <({Uri uri, bool packed, String name})>[
      if (file.url case final url?) (uri: Uri.parse(url), packed: false, name: 'modelscope'),
      for (final source in _sources())
        (uri: source.wrap(releaseAssetUrl('ext-${spec!.release}', file.asset)), packed: true, name: source.id),
    ];
    for (final route in routes) {
      final part = route.packed ? _packed(file) : _raw(file);
      final size = route.packed ? file.packedSize : file.size;
      // 大文件路上断几次很正常：只要还在往前走就接着下
      for (var idle = 0; idle < 2;) {
        final before = await _length(part);
        try {
          await _fetch(route.uri, part, size, file.size, stop);
          break;
        } on _Stopped {
          rethrow;
        } on FileSystemException {
          rethrow;
        } catch (error) {
          CrashLog.info('extension', '${file.name} via ${route.name}: $error');
          idle = await _length(part) > before ? 0 : idle + 1;
          if (error is _Refused) break;
          if (idle < 2) await Future.any([Future<void>.delayed(retryDelay), stop.future]);
        }
      }
      if (await _length(part) != size) continue;
      _set(ExtensionStage.verifying);
      final target = this.file(file.name);
      final expected = file.sha256;
      final paths = (part.path, target.path, route.packed);
      if (await Isolate.run(() => finishExtensionFile(paths, expected))) {
        // 换过来源时，另一种的半截文件也不要了
        await _remove(_raw(file));
        await _remove(_packed(file));
        return null;
      }
      CrashLog.info('extension', '${file.name} via ${route.name}: checksum mismatch');
      failure = ExtensionFailure.mismatch;
      _part = 0;
      _set(ExtensionStage.downloading);
    }
    return failure;
  }

  Future<void> _fetch(Uri uri, File part, int size, int unpacked, Completer<void> stop) async {
    void check() {
      if (stop.isCompleted) throw const _Stopped();
    }

    check();
    var at = await _length(part);
    if (at > size) {
      await _remove(part);
      at = 0;
    }
    void count() => _part = at * unpacked ~/ size;
    count();
    if (at == size) return;
    final opening = _transport(uri, {
      'Accept': '*/*',
      'User-Agent': 'NekoPlayer/${normalizeVersion(appVersion)}',
      if (at > 0) 'Range': 'bytes=$at-',
    });
    final UpdateDownload response;
    try {
      response = await Future.any([
        opening.timeout(stallTimeout),
        stop.future.then<UpdateDownload>((_) => throw const _Stopped()),
      ]);
    } catch (_) {
      unawaited(opening.then((late) => late.close?.call(), onError: (_) {}));
      rethrow;
    }
    _close = response.close;
    RandomAccessFile? output;
    // 从头给又不写长度的，没给完就说不准是不是这个文件（镜像出错时给的可能是一张网页），
    // 留着会让后面的来源接错
    var doubtful = response.statusCode == 200 && response.length < 0;
    try {
      check();
      if (response.statusCode != 200 && response.statusCode != 206) throw _Refused('HTTP ${response.statusCode}');
      // 不认接着下的来源会从头给。魔搭对小文件会接着给，也写明了位置，状态码却是 200
      final resumed = at > 0 && (response.range?.startsWith('bytes $at-') ?? false);
      if (response.statusCode == 200 && !resumed) at = 0;
      if (response.length >= 0 && at + response.length != size) throw _Refused('unexpected length ${response.length}');
      output = await part.open(mode: at == 0 ? FileMode.write : FileMode.append);
      final body = response.body.timeout(
        stallTimeout,
        onTimeout: (sink) {
          response.close?.call();
          sink
            ..addError(TimeoutException('no data', stallTimeout))
            ..close();
        },
      );
      await for (final chunk in body) {
        check();
        if (at + chunk.length > size) {
          doubtful = true;
          throw const _Refused('response too large');
        }
        await output.writeFrom(chunk);
        at += chunk.length;
        count();
        if (DateTime.now().difference(_notifiedAt).inMilliseconds >= 200) _notify();
      }
      check();
      if (at != size) throw doubtful ? _Refused('only $at of $size') : const HttpException('connection closed early');
      await output.flush();
    } catch (_) {
      // 暂停会直接掐断连接，读到的错误不是来源的问题
      check();
      rethrow;
    } finally {
      _close = null;
      await output?.close();
      response.close?.call();
      if (doubtful && at < size) {
        await _remove(part);
        _part = 0;
      }
    }
  }

  /// 停下来，已经下的留着。
  Future<void> pause() async {
    if (_stop case final stop? when !stop.isCompleted) stop.complete();
    _close?.call();
    await _running;
  }

  /// 删掉全部文件。
  Future<void> remove() async {
    if (spec == null) return;
    await load();
    await pause();
    await onRemove?.call();
    _done.clear();
    _part = 0;
    try {
      await _sweep(all: true);
      _set(ExtensionStage.absent);
    } on FileSystemException catch (failure) {
      CrashLog.info('extension', 'cannot remove ${spec!.id}: $failure');
      _set(ExtensionStage.failed, ExtensionFailure.storage);
    }
  }

  static const _trash = '.trash';

  /// Windows 上加载过的库要等软件退出才能删：先挪到一边，下次启动再清。
  Future<void> _sweep({bool all = false}) async {
    final trash = Directory('${directory.path}$_trash');
    if (all && await directory.exists()) {
      try {
        await directory.delete(recursive: true);
      } on FileSystemException {
        await trash.create(recursive: true);
        await for (final left in directory.list(followLinks: false)) {
          await left.rename(p.join(trash.path, '${DateTime.now().microsecondsSinceEpoch}-${p.basename(left.path)}'));
        }
        await directory.delete(recursive: true);
      }
    }
    try {
      if (await trash.exists()) await trash.delete(recursive: true);
    } on FileSystemException {
      // 还占着，留到下次
    }
  }

  static Future<void> _remove(File file) async {
    if (await file.exists()) await file.delete();
  }

  @override
  void dispose() {
    unawaited(pause());
    _disposed = true;
    super.dispose();
  }
}

/// 来源明确不给，或者给的不是这个文件：不用再问它。
class _Refused implements Exception {
  const _Refused(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 解开（[paths] 第三项为真时）并核对，对的话换成正式的名字；不对就删掉，返回 false。
Future<bool> finishExtensionFile((String, String, bool) paths, String expected) async {
  final (source, target, packed) = paths;
  final part = File(source);
  final ready = packed ? File('$target.new') : part;
  Future<void> drop(File file) async {
    if (await file.exists()) await file.delete();
  }

  try {
    if (packed) {
      final output = await ready.open(mode: FileMode.write);
      try {
        await for (final chunk in part.openRead().transform(gzip.decoder)) {
          await output.writeFrom(chunk);
        }
      } finally {
        await output.close();
      }
    }
    if ('${await sha256.bind(ready.openRead()).first}' == expected) {
      await drop(File(target));
      await ready.rename(target);
      return true;
    }
  } on FormatException {
    // 不是压缩文件，或者坏了；dart:io 的解压报的就是它
  }
  await drop(ready);
  await drop(part);
  return false;
}
