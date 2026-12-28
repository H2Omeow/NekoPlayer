import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as paths;
import 'package:path_provider/path_provider.dart';

import 'cloud_files_client.dart';

/// 存在本机的缩略图。换了图地址会跟着换，所以存下来的一直能用。
class CloudThumbCache {
  CloudThumbCache({Future<Directory> Function()? root, Future<Uint8List> Function(String path)? load})
    : _root = root ?? getApplicationCacheDirectory,
      _load = load ?? _fetch;

  static CloudThumbCache shared = CloudThumbCache();
  static const folder = 'nekoplayer-thumbs';

  final Future<Directory> Function() _root;
  final Future<Uint8List> Function(String path) _load;
  final _waiting = <String, Future<File?>>{};
  static const _maxFiles = 3000;
  static const _limit = 1024 * 1024;

  /// 列表一次要很多张，一次最多连 6 个。
  static final _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 15)
    ..maxConnectionsPerHost = 6;

  /// 只收本站缩略图的路径，别的地址一律不要。
  static String sitePath(Object? value) =>
      value is String && RegExp(r'^/cloud/thumb/[A-Za-z0-9_-]{16,40}$').hasMatch(value) ? value : '';

  /// 拿不到时返回 null，下次再看到会重试。
  Future<File?> get(String path) => _waiting[path] ??= () async {
    try {
      final directory = Directory(paths.join((await _root()).path, folder));
      final file = File(paths.join(directory.path, paths.basename(path)));
      if (await file.exists()) return file;
      final bytes = await _load(path);
      await directory.create(recursive: true);
      final part = File('${file.path}.part');
      await part.writeAsBytes(bytes);
      return await part.rename(file.path);
    } on Object {
      return null;
    } finally {
      unawaited(_waiting.remove(path));
    }
  }();

  /// 太多了就删掉最早的。
  Future<void> trim() async {
    try {
      final directory = Directory(paths.join((await _root()).path, folder));
      if (!await directory.exists()) return;
      final files = [
        await for (final entry in directory.list())
          if (entry is File) (file: entry, time: (await entry.stat()).modified),
      ]..sort((a, b) => a.time.compareTo(b.time));
      for (final old in files.take(files.length > _maxFiles ? files.length - _maxFiles : 0)) {
        await old.file.delete();
      }
    } on Object {
      // 清不掉就下次再说
    }
  }

  static Future<Uint8List> _fetch(String path) async {
    final request = await _http.getUrl(Uri.parse('https://$cloudHost$path'));
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != HttpStatus.ok || response.contentLength > _limit) {
      await response.drain<void>().timeout(const Duration(seconds: 5));
      throw HttpException('HTTP ${response.statusCode}');
    }
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.timeout(const Duration(seconds: 30))) {
      bytes.add(chunk);
      if (bytes.length > _limit) throw const HttpException('too large');
    }
    return bytes.takeBytes();
  }
}
