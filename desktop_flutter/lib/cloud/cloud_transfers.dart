import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as paths;
import 'package:shared_preferences/shared_preferences.dart';

import '../data/account_store.dart';
import '../data/library_store.dart';
import '../diagnostics/crash_log.dart';
import '../i18n/tr.dart';
import 'cloud_files_client.dart';
import 'cloud_thumbs.dart';

enum TransferPhase {
  queued,
  running,
  paused,

  /// 下载额度用完，等用户预支、用重置卡或到点后自己点继续。
  quota,
  failed,
  done,
}

class CloudTransfer {
  CloudTransfer._({
    required this.id,
    required this.name,
    required this.size,
    required this.upload,
    required this.path,
    this.fileId,
    this.shareToken,
    this.publicId,
    this.phase = TransferPhase.queued,
  });

  final String id;
  final String name;
  final int size;
  final bool upload;

  /// 上传时是源文件，下载时是保存位置。
  final String path;

  /// 云存储里的文件编号；上传的要传完才有。
  String? fileId;
  final String? shareToken;

  /// 从公开文件库下载时的编号。
  final String? publicId;

  /// 传完后拿文件编号接着做的事，做完才算传完。
  Future<void> Function(String fileId)? _then;

  /// 文件已经传好，只剩 [_then] 没做完；重试时不用再传一遍。
  String? _uploaded;
  TransferPhase phase;
  int transferred = 0;
  double speed = 0;
  String? error;
  int resetAt = 0;

  String? _session;
  int _partSize = 0;
  int _partCount = 0;
  final List<String> _etags = [];

  String get partialPath => '$path.part';
  bool get active => phase == TransferPhase.running || phase == TransferPhase.queued;
  double get progress => size <= 0 ? 0 : (transferred / size).clamp(0.0, 1.0);

  Map<String, dynamic> _toJson() => {
    'id': id,
    'name': name,
    'size': size,
    'path': path,
    'fileId': fileId,
    'shareToken': shareToken,
    'publicId': publicId,
    'done': phase == TransferPhase.done,
  };

  static CloudTransfer _fromJson(Map<String, dynamic> json) => CloudTransfer._(
    id: json['id'] as String,
    name: json['name'] as String,
    size: json['size'] as int,
    upload: false,
    path: json['path'] as String,
    fileId: json['fileId'] as String?,
    shareToken: json['shareToken'] as String?,
    publicId: json['publicId'] as String?,
    phase: json['done'] == true ? TransferPhase.done : TransferPhase.paused,
  );
}

class _Stopped implements Exception {
  const _Stopped();
}

/// 云存储的上传下载队列。离开页面后继续传，下载记录重启后还在。
class CloudTransfers extends ChangeNotifier {
  CloudTransfers({required this.client, required this.store, Future<bool> Function(CloudTransfer task)? after})
    : _after = after;

  static final _shared = Expando<CloudTransfers>();

  /// 同一个账号仓库共用一个队列，从哪个入口打开云存储都能看到同样的任务。
  static CloudTransfers of(AccountStore accounts) =>
      _shared[accounts] ??= () {
        final client = CloudFilesClient(token: () => accounts.siteToken);
        return CloudTransfers(
          client: client,
          store: _PreferencesTransferStore(),
          after: (task) => sendCloudThumb(client, task.path, task.name, task.fileId!),
        );
      }();

  /// 上传完以后顺手做的事，比如交缩略图；做成了返回 true。成不成都不影响上传。
  final Future<bool> Function(CloudTransfer task)? _after;
  final CloudFilesClient client;
  final LibraryStore store;
  final List<CloudTransfer> _tasks = [];
  List<CloudTransfer> get tasks => List.unmodifiable(_tasks);
  int get activeCount => _tasks.where((task) => task.phase != TransferPhase.done).length;

  /// 每传完一个加一，页面据此刷新文件列表和额度。
  int completed = 0;
  final Set<bool> _running = {};
  int _serial = 0;
  Future<void>? _loading;
  Future<void> _writes = Future.value();

  Future<void> load() => _loading ??= () async {
    try {
      final text = await store.read();
      if (text == null) return;
      for (final item in jsonDecode(text) as List) {
        final task = CloudTransfer._fromJson(item as Map<String, dynamic>);
        if (_tasks.any((other) => other.id == task.id)) continue;
        if (task.phase == TransferPhase.done) {
          if (!File(task.path).existsSync()) continue;
          task.transferred = task.size;
        } else {
          final partial = File(task.partialPath);
          task.transferred = partial.existsSync() ? partial.lengthSync() : 0;
        }
        _tasks.add(task);
      }
    } catch (_) {
      // 记录损坏只影响任务列表，已下载的文件还在
    }
    notifyListeners();
  }();

  void _save() {
    final text = jsonEncode([
      for (final task in _tasks)
        if (!task.upload) task._toJson(),
    ]);
    _writes = _writes.then((_) => store.write(text)).catchError((_) {});
  }

  String _nextId() => '${DateTime.now().microsecondsSinceEpoch}-${_serial++}';

  CloudTransfer? downloaded(String fileId) => _tasks
      .where((task) => !task.upload && task.fileId == fileId && task.phase == TransferPhase.done)
      .firstOrNull;

  CloudTransfer download({
    required String name,
    required int size,
    required String directory,
    String? fileId,
    String? shareToken,
    String? publicId,
  }) {
    final existing = _tasks
        .where(
          (task) =>
              !task.upload &&
              task.phase != TransferPhase.done &&
              task.fileId == fileId &&
              task.shareToken == shareToken &&
              task.publicId == publicId,
        )
        .firstOrNull;
    if (existing != null) {
      resume(existing);
      return existing;
    }
    final task = CloudTransfer._(
      id: _nextId(),
      name: name,
      size: size,
      upload: false,
      path: _freePath(directory, safeFileName(name)),
      fileId: fileId,
      shareToken: shareToken,
      publicId: publicId,
    );
    _add(task);
    _save();
    return task;
  }

  Future<CloudTransfer> upload(String path, String name, {Future<void> Function(String fileId)? then}) async {
    final task = CloudTransfer._(
      id: _nextId(),
      name: name,
      size: await File(path).length(),
      upload: true,
      path: path,
    ).._then = then;
    _add(task);
    return task;
  }

  void _add(CloudTransfer task) {
    _tasks.insert(0, task);
    notifyListeners();
    unawaited(_drain(task.upload));
  }

  /// 不覆盖已有文件，也避开别的任务正在用的名字。
  String _freePath(String directory, String name) {
    final stem = paths.basenameWithoutExtension(name);
    final ext = paths.extension(name);
    var path = paths.join(directory, name);
    for (var n = 1; ; n++) {
      final taken =
          File(path).existsSync() ||
          File('$path.part').existsSync() ||
          _tasks.any((task) => !task.upload && task.path == path);
      if (!taken) return path;
      path = paths.join(directory, '$stem ($n)$ext');
    }
  }

  void pause(CloudTransfer task) {
    if (!task.active) return;
    task.phase = TransferPhase.paused;
    task.speed = 0;
    notifyListeners();
  }

  void resume(CloudTransfer task) {
    if (task.active || task.phase == TransferPhase.done) return;
    task.phase = TransferPhase.queued;
    task.error = null;
    notifyListeners();
    unawaited(_drain(task.upload));
  }

  /// 预支或用卡之后，把因为额度停下的任务一起接着下。
  void resumeQuota() {
    for (final task in _tasks.where((task) => task.phase == TransferPhase.quota).toList()) {
      resume(task);
    }
  }

  /// 取消未完成的任务并删掉半成品；已完成的只移除记录，文件留着。
  Future<void> remove(CloudTransfer task) async {
    final done = task.phase == TransferPhase.done;
    _tasks.remove(task);
    if (!done) task.phase = TransferPhase.paused;
    notifyListeners();
    _save();
    if (done) return;
    if (task.upload) {
      if (task._session != null) await client.abortMultipart(task._session!);
    } else {
      await _deletePartial(task);
    }
  }

  Future<void> _deletePartial(CloudTransfer task) async {
    try {
      await File(task.partialPath).delete();
    } on FileSystemException {
      // 还没写过，或正被占用；占用时由下载循环退出后再删
    }
  }

  void clearDone() {
    _tasks.removeWhere((task) => task.phase == TransferPhase.done);
    notifyListeners();
    _save();
  }

  // 上传和下载各排一队，同一队一次传一个
  Future<void> _drain(bool upload) async {
    if (!_running.add(upload)) return;
    try {
      while (true) {
        final task = _tasks.reversed
            .where((task) => task.upload == upload && task.phase == TransferPhase.queued)
            .firstOrNull;
        if (task == null) break;
        await _run(task);
      }
    } finally {
      _running.remove(upload);
    }
  }

  Future<void> _run(CloudTransfer task) async {
    task.phase = TransferPhase.running;
    task.error = null;
    notifyListeners();
    try {
      await (task.upload ? _upload(task) : _download(task));
      task.phase = TransferPhase.done;
      task.transferred = task.size;
      completed++;
      if (task.upload && task.fileId != null) unawaited(_finish(task));
    } on _Stopped {
      if (!task.upload && !_tasks.contains(task)) await _deletePartial(task);
    } on CloudException catch (error) {
      if (task.phase == TransferPhase.running) {
        task.phase = error.quotaReason == null ? TransferPhase.failed : TransferPhase.quota;
        task.error = tr(error.message);
        task.resetAt = error.resetAt;
      }
    } on FileSystemException {
      if (task.phase == TransferPhase.running) {
        task.phase = TransferPhase.failed;
        task.error = task.upload
            ? tr('无法读取文件，它可能被移动或删除了')
            : tr('无法写入文件，请检查保存位置和剩余空间');
      }
    } catch (_) {
      if (task.phase == TransferPhase.running) {
        task.phase = TransferPhase.failed;
        task.error = tr('连接中断，请重试');
      }
    }
    task.speed = 0;
    _save();
    notifyListeners();
  }

  /// 不占着上传的队伍，下一个文件照常传。
  Future<void> _finish(CloudTransfer task) async {
    try {
      if (!(await _after?.call(task) ?? false)) return;
      completed++;
      notifyListeners();
    } on Object catch (failure) {
      CrashLog.warn('cloud', 'After upload: ${failure.runtimeType}');
    }
  }

  void _check(CloudTransfer task) {
    if (task.phase != TransferPhase.running) throw const _Stopped();
  }

  DateTime _lastTick = DateTime(0);
  int _lastBytes = 0;

  void _moved(CloudTransfer task, int bytes) {
    task.transferred = bytes;
    final now = DateTime.now();
    final elapsed = now.difference(_lastTick).inMilliseconds;
    if (elapsed < 250) return;
    if (elapsed < 5000 && bytes > _lastBytes) {
      final current = (bytes - _lastBytes) * 1000 / elapsed;
      task.speed = task.speed == 0 ? current : task.speed * 0.7 + current * 0.3;
    }
    _lastTick = now;
    _lastBytes = bytes;
    notifyListeners();
  }

  Future<void> _download(CloudTransfer task) async {
    final partial = File(task.partialPath);
    await partial.parent.create(recursive: true);
    var offset = await partial.exists() ? await partial.length() : 0;
    if (offset > task.size) {
      await partial.delete();
      offset = 0;
    }
    final http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    final out = await partial.open(mode: FileMode.append);
    try {
      var failures = 0;
      while (offset < task.size) {
        _check(task);
        try {
          final chunk = await client.chunk(
            fileId: task.fileId,
            shareToken: task.shareToken,
            publicId: task.publicId,
            offset: offset,
          );
          _check(task);
          offset = await _fetch(http, task, chunk, out);
          failures = 0;
        } catch (error) {
          // 退回这一段的开头：服务器 10 分钟内重发同一段不会再扣额度
          await out.truncate(offset);
          await out.setPosition(offset);
          task.transferred = offset;
          final retry =
              error is IOException ||
              error is TimeoutException ||
              (error is CloudException && error.code == 0);
          if (!retry || ++failures >= 3) rethrow;
          await Future<void>.delayed(Duration(seconds: failures));
        }
      }
      await out.flush();
    } finally {
      await out.close();
      http.close(force: true);
    }
    _check(task);
    await partial.rename(task.path);
  }

  Future<int> _fetch(
    HttpClient http,
    CloudTransfer task,
    CloudChunk chunk,
    RandomAccessFile out,
  ) async {
    final request = await http.getUrl(Uri.parse(chunk.url));
    request.headers.set(HttpHeaders.rangeHeader, chunk.range);
    final response = await request.close().timeout(const Duration(seconds: 30));
    final length = chunk.end - chunk.start + 1;
    if (response.statusCode != HttpStatus.partialContent) {
      throw CloudException(response.statusCode, '下载失败（HTTP ${response.statusCode}）');
    }
    var received = 0;
    await for (final bytes in response.timeout(const Duration(seconds: 30))) {
      _check(task);
      received += bytes.length;
      if (received > length) throw const CloudException(500, '响应格式异常');
      await out.writeFrom(bytes);
      _moved(task, chunk.start + received);
    }
    if (received != length) throw const HttpException('short read');
    return chunk.end + 1;
  }

  Future<void> _upload(CloudTransfer task) async {
    if (task._uploaded case final id?) return task._then?.call(id);
    final category = cloudCategoryOf(task.name);
    if (task.size <= CloudFilesClient.partSize) {
      final target = await client.uploadUrl(task.name, task.size, category);
      _check(task);
      await client.putBytes(target.url, await File(task.path).readAsBytes());
      _check(task);
      final id = task.fileId = task._uploaded = await client.completeUpload(target.fileId);
      await task._then?.call(id);
      return;
    }
    if (task._session == null) {
      final created = await client.createMultipart(task.name, task.size, category);
      task
        .._session = created.fileId
        .._partSize = created.partSize
        .._partCount = created.partCount
        .._etags.clear();
    }
    final session = task._session!;
    final file = await File(task.path).open();
    try {
      while (task._etags.length < task._partCount) {
        _check(task);
        final index = task._etags.length;
        await file.setPosition(index * task._partSize);
        final Uint8List bytes = await file.read(task._partSize);
        task._etags.add(await _sendPart(task, session, index + 1, bytes));
        _moved(task, index * task._partSize + bytes.length);
      }
      _check(task);
      final id = task.fileId = task._uploaded = await client.completeMultipart(session, task._etags);
      await task._then?.call(id);
    } on CloudException catch (error) {
      // 会话在服务器上过期了，或文件被拒绝：下次从头传
      if (error.code == 404 || error.code == 400) task._session = null;
      rethrow;
    } finally {
      await file.close();
    }
  }

  Future<String> _sendPart(CloudTransfer task, String session, int number, Uint8List bytes) async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await client.putBytes(await client.partUrl(session, number), bytes);
      } on CloudException catch (error) {
        if ((error.code != 0 && error.code < 500) || attempt >= 3) rethrow;
        await Future<void>.delayed(Duration(seconds: attempt));
        _check(task);
      }
    }
  }
}

/// 去掉 Windows 不允许的字符和保留名。
String safeFileName(String name) {
  var value = name
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
      .replaceAll(RegExp(r'[. ]+$'), '');
  if (RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)', caseSensitive: false).hasMatch(value)) {
    value = '_$value';
  }
  return value.isEmpty ? 'file' : value;
}

class _PreferencesTransferStore implements LibraryStore {
  static const _key = 'nekoplayer.flutter.cloud-transfers.v1';

  @override
  Future<String?> read() => SharedPreferencesAsync().getString(_key);

  @override
  Future<void> write(String value) => SharedPreferencesAsync().setString(_key, value);
}
