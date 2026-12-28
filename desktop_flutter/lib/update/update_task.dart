import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import '../diagnostics/crash_log.dart';
import 'update_checker.dart';
import 'update_installer.dart';

/// 一次文件下载的响应。[close] 中断连接。
class UpdateDownload {
  const UpdateDownload(
    this.statusCode,
    this.body, {
    this.length = -1,
    this.range,
    this.close,
  });
  final int statusCode;
  final Stream<List<int>> body;

  /// 响应声明的长度，未知时为 -1。
  final int length;

  /// 响应写明的位置（Content-Range），没写是 null。
  final String? range;
  final void Function()? close;
}

typedef UpdateDownloadTransport =
    Future<UpdateDownload> Function(Uri uri, Map<String, String> headers);

Future<UpdateDownload> openUpdateDownload(
  Uri uri,
  Map<String, String> headers,
) async {
  final client = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    // 安装包本身就是压缩过的；不解压，长度才对得上
    ..autoUncompress = false;
  try {
    final request = await client.getUrl(uri);
    headers.forEach(request.headers.set);
    final response = await request.close();
    return UpdateDownload(
      response.statusCode,
      response,
      length: response.contentLength,
      range: response.headers.value(HttpHeaders.contentRangeHeader),
      close: () => client.close(force: true),
    );
  } catch (_) {
    client.close(force: true);
    rethrow;
  }
}

enum UpdateStage {
  idle,
  downloading,
  verifying,

  /// 安装包已下载并核对过，可以安装。
  ready,
  installing,

  /// 已交给系统的安装程序。
  handedOff,
  failed,
}

enum UpdateTaskFailure {
  /// 所有来源都下载失败。
  download,

  /// 下载的文件和官方校验值不符，已删除。
  mismatch,

  /// 没有可信的校验值，不自动安装。
  unverified,

  /// 写不进磁盘。
  storage,
  install,
}

class _Cancelled implements Exception {
  const _Cancelled();
}

/// 软件内更新：下载 → 核对 → 安装。状态独立于弹窗，弹窗收起后继续在后台进行。
class UpdateTask extends ChangeNotifier {
  UpdateTask({
    required UpdateChecker checker,
    required List<UpdateSource> Function() sources,
    required Future<Directory> Function() directory,
    required Future<void> Function() quit,
    required this.currentVersion,
    UpdateInstaller? installer,
    UpdateDownloadTransport? transport,
    this.stallTimeout = const Duration(seconds: 20),
  }) : _checker = checker,
       _sources = sources,
       _directory = directory,
       _quit = quit,
       _transport = transport ?? openUpdateDownload,
       _installer = installer;

  static const _maxSize = 512 * 1024 * 1024;

  final UpdateChecker _checker;
  final List<UpdateSource> Function() _sources;
  final Future<Directory> Function() _directory;
  final Future<void> Function() _quit;
  final UpdateDownloadTransport _transport;
  final String currentVersion;

  /// 这么久没收到数据就换下一个来源。
  final Duration stallTimeout;

  UpdateInstaller? _installer;
  UpdateInstaller get installer => _installer ??= createUpdateInstaller();

  /// 在后台下载完成时调用，由界面再次提示用户安装。
  void Function(ReleaseInfo release)? onReady;

  UpdateStage _stage = UpdateStage.idle;
  UpdateTaskFailure? _failure;
  ReleaseInfo? _release;
  UpdateSource? _source;
  File? _package;
  UpdatePackageKind? _kind;

  /// 正在下载或已经下载好的是哪种包。
  UpdatePackageKind? get kind => _kind;
  int _received = 0;
  int _total = 0;
  bool _background = false;
  bool _disposed = false;
  int _run = 0;
  void Function()? _closeDownload;
  Completer<void>? _cancelled;
  DateTime _notifiedAt = DateTime.fromMillisecondsSinceEpoch(0);

  UpdateStage get stage => _stage;
  UpdateTaskFailure? get failure => _failure;

  /// 正在处理（或已下好）的版本。
  ReleaseInfo? get release => _release;

  /// 正在使用的下载来源。
  UpdateSource? get source => _source;
  int get received => _received;

  /// 安装包大小，未知时为 0。
  int get total => _total;

  bool get busy =>
      _stage == UpdateStage.downloading ||
      _stage == UpdateStage.verifying ||
      _stage == UpdateStage.installing;

  void _set(UpdateStage stage, [UpdateTaskFailure? failure]) {
    _stage = stage;
    _failure = failure;
    _notify();
  }

  void _notify() {
    if (_disposed) return;
    _notifiedAt = DateTime.now();
    notifyListeners();
  }

  /// 本机能不能在软件里装 [release]；顺便认出上次已经下好的安装包。
  /// 弹窗打开时调用，所以正在后台下载的同一版本会转回前台。
  Future<bool> prepare(ReleaseInfo release) async {
    if (busy) {
      if (_release?.tagName == release.tagName) _background = false;
      return true;
    }
    final asset = await _assetFor(release);
    if (asset == null) return false;
    if (busy || _disposed) return true;
    if (_stage == UpdateStage.ready && _release?.tagName == release.tagName) {
      return true;
    }
    final run = ++_run;
    final package = await _reusable(release, asset);
    if (run != _run || _disposed) return true;
    _release = release;
    _package = package;
    _set(package == null ? UpdateStage.idle : UpdateStage.ready);
    return true;
  }

  Future<ReleaseAsset?> _assetFor(ReleaseInfo release) async {
    try {
      final kind = _kind = await installer.detect();
      if (kind == null) return null;
      return packageAsset(release, kind, installer.architecture);
    } catch (failure) {
      CrashLog.info(
        'update',
        'cannot tell how the app was installed: $failure',
      );
      return null;
    }
  }

  /// 下载并核对 [release]，[via] 排在最前；没有转到后台时接着安装。
  Future<void> start(ReleaseInfo release, {UpdateSource? via}) async {
    if (busy) return;
    final run = ++_run;
    final cancelled = _cancelled = Completer<void>();
    _release = release;
    _source = null;
    _received = 0;
    _background = false;
    _set(UpdateStage.downloading);
    try {
      final asset = await _assetFor(release);
      if (asset == null) throw const UpdateInstallException('no package');
      _total = asset.size;
      var package = await _reusable(release, asset);
      if (package == null) {
        final first = via ?? release.source;
        final sources = [first, ..._sources().where((item) => item != first)];
        // 没有可信的校验值就不用白下几十兆
        final checksum = await Future.any([
          _checker.trustedChecksum(release, asset, sources),
          cancelled.future.then((_) => throw const _Cancelled()),
        ]);
        if (checksum == null) {
          _set(_failed, UpdateTaskFailure.unverified);
          return;
        }
        package = await _download(release, asset, checksum, sources);
        if (package == null) return;
      }
      if (run != _run || _disposed) return;
      _package = package;
      _set(UpdateStage.ready);
      if (_background) {
        onReady?.call(release);
      } else {
        await install();
      }
    } on _Cancelled {
      _set(UpdateStage.idle);
    } on FileSystemException catch (failure) {
      CrashLog.info('update', 'cannot store the package: $failure');
      _set(_failed, UpdateTaskFailure.storage);
    } catch (failure) {
      CrashLog.info('update', 'update failed: $failure');
      _set(_failed, UpdateTaskFailure.download);
    }
  }

  static const _failed = UpdateStage.failed;

  /// 弹窗收起：继续下载，下好后再提示，不直接安装。
  void moveToBackground() {
    if (busy) _background = true;
  }

  void cancel() {
    if (_stage != UpdateStage.downloading && _stage != UpdateStage.verifying) {
      return;
    }
    if (_cancelled case final pending? when !pending.isCompleted) {
      pending.complete();
    }
    _closeDownload?.call();
  }

  Future<void> install() async {
    final package = _package;
    final kind = _kind;
    final release = _release;
    if (_stage != UpdateStage.ready ||
        package == null ||
        kind == null ||
        release == null) {
      return;
    }
    _set(UpdateStage.installing);
    try {
      final outcome = await installer.install(
        package,
        kind,
        version: release.version,
      );
      switch (outcome) {
        case InstallOutcome.quit:
          await _quit();
        case InstallOutcome.handedOff:
          _set(UpdateStage.handedOff);
        case InstallOutcome.cancelled:
          _set(UpdateStage.ready);
      }
    } catch (failure) {
      CrashLog.info('update', 'install failed: $failure');
      _set(_failed, UpdateTaskFailure.install);
    }
  }

  // ==================== 下载 ====================

  Future<Directory> _folder() async =>
      (await _directory()).create(recursive: true);

  File _record(File package) => File('${package.path}.sha256');

  Future<File?> _download(
    ReleaseInfo release,
    ReleaseAsset asset,
    String checksum,
    List<UpdateSource> sources,
  ) async {
    final target = File(p.join((await _folder()).path, asset.name));
    final part = File('${target.path}.part');
    for (final source in sources) {
      _source = source;
      _received = 0;
      _set(UpdateStage.downloading);
      final String actual;
      try {
        actual = await _fetch(source, release, asset, part);
      } on _Cancelled {
        await _remove(part);
        rethrow;
      } on FileSystemException {
        await _remove(part);
        rethrow;
      } catch (failure) {
        await _remove(part);
        CrashLog.info('update', 'download via ${source.id} failed: $failure');
        continue;
      }
      _set(UpdateStage.verifying);
      if (actual != checksum) {
        await _remove(part);
        CrashLog.info('update', 'checksum mismatch via ${source.id}');
        _set(_failed, UpdateTaskFailure.mismatch);
        return null;
      }
      await _remove(target);
      await part.rename(target.path);
      await _record(target).writeAsString(checksum, flush: true);
      return target;
    }
    _set(_failed, UpdateTaskFailure.download);
    return null;
  }

  /// 边下边写边算，返回实际内容的 SHA-256。
  Future<String> _fetch(
    UpdateSource source,
    ReleaseInfo release,
    ReleaseAsset asset,
    File part,
  ) async {
    void check() {
      if (_cancelled?.isCompleted ?? false) throw const _Cancelled();
    }

    check();
    final opening = _transport(
      source.wrap(releaseAssetUrl(release.tagName, asset.name)),
      {'Accept': '*/*', 'User-Agent': 'NekoPlayer/$currentVersion'},
    );
    final UpdateDownload response;
    try {
      response = await Future.any([
        opening.timeout(stallTimeout),
        _cancelled!.future.then<UpdateDownload>(
          (_) => throw const _Cancelled(),
        ),
      ]);
    } catch (_) {
      // 等不及先放弃了，连接晚到也要关掉
      unawaited(opening.then((late) => late.close?.call(), onError: (_) {}));
      rethrow;
    }
    _closeDownload = response.close;
    RandomAccessFile? output;
    try {
      check();
      if (response.statusCode != 200) {
        throw HttpException('HTTP ${response.statusCode}');
      }
      if (asset.size > 0 &&
          response.length >= 0 &&
          response.length != asset.size) {
        throw HttpException('unexpected length ${response.length}');
      }
      if (asset.size == 0) _total = response.length < 0 ? 0 : response.length;
      output = await part.open(mode: FileMode.write);
      final digest = _DigestSink();
      final hasher = sha256.startChunkedConversion(digest);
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
        await output.writeFrom(chunk);
        hasher.add(chunk);
        _received += chunk.length;
        if (_received > (asset.size > 0 ? asset.size : _maxSize)) {
          throw const HttpException('response too large');
        }
        // 第一段数据马上显示，之后每 0.1 秒最多刷新一次
        if (_received == chunk.length ||
            DateTime.now().difference(_notifiedAt).inMilliseconds >= 100) {
          _notify();
        }
      }
      check();
      hasher.close();
      final expected = asset.size > 0 ? asset.size : response.length;
      if (expected >= 0 && _received != expected) {
        throw const HttpException('connection closed early');
      }
      await output.flush();
      return digest.value.toString();
    } catch (_) {
      // 取消会直接掐断连接，读到的错误不是来源的问题
      check();
      rethrow;
    } finally {
      _closeDownload = null;
      await output?.close();
      response.close?.call();
    }
  }

  // ==================== 已下载的安装包 ====================

  /// 上次下好并核对过的安装包：内容仍和当时记下的校验值一致才用。
  Future<File?> _reusable(ReleaseInfo release, ReleaseAsset asset) async {
    try {
      final file = File(p.join((await _folder()).path, asset.name));
      final record = _record(file);
      if (!await file.exists() || !await record.exists()) return null;
      final expected = (await record.readAsString()).trim();
      final official = release.source.direct ? asset.sha256 : '';
      final actual = '${await sha256.bind(file.openRead()).first}';
      if (actual == expected && (official.isEmpty || official == actual)) {
        return file;
      }
      await _remove(file);
      await _remove(record);
    } catch (_) {
      // 读不了就当没有，重新下载
    }
    return null;
  }

  static final _packageName = RegExp(
    r'^NekoPlayer-(v?\d[0-9A-Za-z.\-]*?)-(?:windows|linux)-(?:x64|arm64|x86|arm)'
    r'(?:-setup\.exe|\.deb|\.rpm|\.tar\.gz)(\.part|\.sha256)?$',
  );

  /// 清掉已经装上（或更旧）的安装包和没下完的文件。
  Future<void> cleanUp() async {
    if (busy) return;
    try {
      final folder = await _directory();
      if (!await folder.exists()) return;
      await for (final entity in folder.list(followLinks: false)) {
        final match = _packageName.firstMatch(p.basename(entity.path));
        if (entity is! File || match == null) continue;
        if (match.group(2) == '.part' ||
            compareVersions(match.group(1)!, currentVersion) <= 0) {
          await _remove(entity);
        }
      }
    } catch (failure) {
      CrashLog.info('update', 'cleanup failed: $failure');
    }
  }

  static Future<void> _remove(File file) async {
    try {
      await file.delete();
    } on FileSystemException {
      // 本来就没有，或安装程序还占着，下次启动再清
    }
  }

  @override
  void dispose() {
    cancel();
    _disposed = true;
    super.dispose();
  }
}

class _DigestSink implements Sink<Digest> {
  late Digest value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
