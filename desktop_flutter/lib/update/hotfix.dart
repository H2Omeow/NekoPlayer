import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../diagnostics/crash_log.dart';
import 'hotfix_state.dart';
import 'update_checker.dart';
import 'update_task.dart';

/// 发布流程为每个 `-fix` 版本生成的说明：哪些平台、从哪些版本可以热更新。
const hotfixManifestName = 'hotfix.json';

/// 补丁文件名，如 `NekoPlayer-v3.0.0-fix-linux-x64.patch`。
String hotfixPatchName(String tag, String target) => 'NekoPlayer-$tag-$target.patch';

/// 主版本号相同的 `-fix` 版本才可能热更新：3.0.0 → 3.0.0-fix.2。
bool isHotfixOf(String version, String installed) {
  final fix = RegExp(r'^(\d+(?:\.\d+)*)-fix(?:\.\d+)?$').firstMatch(version);
  return fix != null &&
      installed.split('-').first == fix.group(1) &&
      isNewerVersion(version, installed);
}

/// `hotfix.json` 里本机要用的那一项。
class HotfixEntry {
  const HotfixEntry({required this.size, required this.sha256});
  final int size;

  /// 只用来早点发现发布出了错，不能单独作数。
  final String sha256;

  /// 这个版本不能从 [installed] 热更新，或者内容不对时返回 null。
  static HotfixEntry? find(
    String text, {
    required ReleaseInfo release,
    required String installed,
    required String target,
  }) {
    final Object? json;
    try {
      json = jsonDecode(text);
    } on FormatException {
      return null;
    }
    if (json is! Map || json['version'] != release.version) return null;
    final entry = json[target];
    if (entry is! Map || entry['name'] != hotfixPatchName(release.tagName, target)) return null;
    final from = entry['from'];
    final size = entry['size'];
    final sum = entry['sha256'];
    if (from is! List || !from.contains(installed)) return null;
    if (size is! int || size <= 0 || size > HotfixController.maxPatchSize) return null;
    if (sum is! String || !RegExp(r'^[0-9a-fA-F]{64}$').hasMatch(sum)) return null;
    return HotfixEntry(size: size, sha256: sum.toLowerCase());
  }
}

class _Refused implements Exception {
  const _Refused(this.message);
  final String message;
  @override
  String toString() => message;
}

/// 下载并放好补丁，下次启动时由启动器用上。任何一步不成都返回 false，改走完整更新。
class HotfixController {
  HotfixController({
    required this.runtime,
    required UpdateChecker checker,
    required List<UpdateSource> Function() sources,
    required this.currentVersion,
    UpdateDownloadTransport? transport,
    this.stallTimeout = const Duration(seconds: 20),
    this.maxLibrarySize = 160 * 1024 * 1024,
  }) : _checker = checker,
       _sources = sources,
       _transport = transport ?? openUpdateDownload;

  static const maxPatchSize = 64 * 1024 * 1024;
  static const _maxManifestSize = 64 * 1024;

  final HotfixRuntime runtime;
  final UpdateChecker _checker;
  final List<UpdateSource> Function() _sources;
  final UpdateDownloadTransport _transport;
  final String currentVersion;
  final Duration stallTimeout;

  /// 解压以后最多这么大。
  final int maxLibrarySize;

  ({String tag, Future<bool> done})? _running;

  /// 自动检查和手动检查碰到一起时只下载一次。
  Future<bool> prepare(ReleaseInfo release) async {
    while (true) {
      final running = _running;
      if (running == null) break;
      if (running.tag == release.tagName) return running.done;
      await running.done;
    }
    final done = _prepare(release);
    _running = (tag: release.tagName, done: done);
    try {
      return await done;
    } finally {
      _running = null;
    }
  }

  Future<bool> _prepare(ReleaseInfo release) async {
    final version = release.version;
    if (!isSafeTag(release.tagName) || !isSafeHotfixVersion(version)) return false;
    if (!isHotfixOf(version, runtime.installed)) return false;
    final part = File(p.join(runtime.folder.directory.path, '$version.patch.part'));
    final unpacked = File(p.join(runtime.folder.directory.path, '$version.so.part'));
    try {
      final before = runtime.state();
      if (before['bad'] == version) return false;
      if (before['patch'] == version && _sizeOf(runtime.folder.library(version)) == before['size']) return true;

      final sources = [release.source, ..._sources().where((item) => item != release.source)];
      final entry = await _entry(release, sources);
      final name = hotfixPatchName(release.tagName, runtime.target);
      final checksum = await _checksum(release, name, sources, size: entry.size);
      if (checksum != entry.sha256) throw const _Refused('the manifest does not match the published checksum');
      await part.parent.create(recursive: true);
      await _download(release, name, checksum, sources, entry.size, part);
      final size = await _unpack(part, unpacked);
      await unpacked.rename(runtime.folder.library(version).path);
      final state = runtime.state();
      runtime.folder.write({
        for (final key in ['bad', 'told'])
          key: ?state[key],
        'installed': runtime.installed,
        'target': runtime.target,
        'patch': version,
        'size': '$size',
        'tries': '0',
      });
      CrashLog.info('hotfix', '$version is ready');
      return true;
    } catch (failure) {
      CrashLog.info('hotfix', '$version cannot be applied: $failure');
      return false;
    } finally {
      for (final file in [part, unpacked]) {
        try {
          if (file.existsSync()) file.deleteSync();
        } on FileSystemException {
          // 下次启动再清
        }
      }
    }
  }

  static String? _sizeOf(File file) => file.existsSync() ? '${file.lengthSync()}' : null;

  /// 说明也要核对：假的 `from` 会让人装上和自己的版本不配的补丁。
  Future<HotfixEntry> _entry(ReleaseInfo release, List<UpdateSource> sources) async {
    final checksum = await _checksum(release, hotfixManifestName, sources);
    final bytes = BytesBuilder(copy: false);
    await _fetch(release, hotfixManifestName, checksum, sources, _maxManifestSize, onStart: bytes.clear, onData: bytes.add);
    final entry = HotfixEntry.find(
      utf8.decode(bytes.takeBytes(), allowMalformed: true),
      release: release,
      installed: runtime.installed,
      target: runtime.target,
    );
    if (entry == null) throw _Refused('no patch from ${runtime.installed} for ${runtime.target}');
    return entry;
  }

  /// 补丁等于换掉程序代码：没有可信的校验值就不用。
  Future<String> _checksum(ReleaseInfo release, String name, List<UpdateSource> sources, {int size = 0}) async {
    final asset =
        release.assets.where((asset) => asset.name == name).firstOrNull ?? ReleaseAsset(name: name, size: size);
    final checksum = await _checker.trustedChecksum(release, asset, sources);
    if (checksum == null) throw _Refused('no trusted checksum for $name');
    return checksum;
  }

  Future<void> _download(
    ReleaseInfo release,
    String name,
    String checksum,
    List<UpdateSource> sources,
    int size,
    File part,
  ) async {
    final output = await part.open(mode: FileMode.write);
    try {
      await _fetch(
        release,
        name,
        checksum,
        sources,
        size,
        onStart: () {
          output
            ..truncateSync(0)
            ..setPositionSync(0);
        },
        onData: output.writeFromSync,
      );
      await output.flush();
    } finally {
      await output.close();
    }
  }

  /// 依次从各个来源下载，内容和 [checksum] 一致才算数。
  Future<void> _fetch(
    ReleaseInfo release,
    String name,
    String checksum,
    List<UpdateSource> sources,
    int limit, {
    required void Function() onStart,
    required void Function(List<int> chunk) onData,
  }) async {
    for (final source in sources) {
      onStart();
      try {
        final actual = await _fetchFrom(source.wrap(releaseAssetUrl(release.tagName, name)), limit, onData);
        if (actual == checksum) return;
        CrashLog.info('hotfix', 'checksum mismatch for $name via ${source.id}');
      } on FileSystemException {
        rethrow;
      } catch (failure) {
        CrashLog.info('hotfix', 'download of $name via ${source.id} failed: $failure');
      }
    }
    throw _Refused('cannot download $name');
  }

  Future<String> _fetchFrom(Uri uri, int limit, void Function(List<int> chunk) onData) async {
    final opening = _transport(uri, {
      'Accept': '*/*',
      'Accept-Encoding': 'identity',
      'User-Agent': 'NekoPlayer/$currentVersion',
    });
    final UpdateDownload response;
    try {
      response = await opening.timeout(stallTimeout);
    } on TimeoutException {
      // 等不及先放弃了，连接晚到也要关掉
      unawaited(opening.then((late) => late.close?.call(), onError: (_) {}));
      rethrow;
    }
    try {
      if (response.statusCode != 200) throw HttpException('HTTP ${response.statusCode}');
      late Digest digest;
      final hasher = sha256.startChunkedConversion(
        ChunkedConversionSink<Digest>.withCallback((digests) => digest = digests.single),
      );
      var received = 0;
      await for (final chunk in response.body.timeout(stallTimeout)) {
        received += chunk.length;
        if (received > limit) throw const HttpException('response too large');
        hasher.add(chunk);
        onData(chunk);
      }
      hasher.close();
      return '$digest';
    } finally {
      response.close?.call();
    }
  }

  Future<int> _unpack(File packed, File target) async {
    final output = await target.open(mode: FileMode.write);
    try {
      var size = 0;
      final head = <int>[];
      await for (final chunk in gzip.decoder.bind(packed.openRead())) {
        size += chunk.length;
        if (size > maxLibrarySize) throw const _Refused('the library is too large');
        if (head.length < 4) head.addAll(chunk.take(4 - head.length));
        await output.writeFrom(chunk);
      }
      if (head.length < 4 || head[0] != 0x7f || head[1] != 0x45 || head[2] != 0x4c || head[3] != 0x46) {
        throw const _Refused('not a library');
      }
      await output.flush();
      return size;
    } finally {
      await output.close();
    }
  }
}
