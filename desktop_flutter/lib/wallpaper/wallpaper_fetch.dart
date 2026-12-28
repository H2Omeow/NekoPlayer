import 'dart:async';
import 'dart:io';

import '../cloud/cloud_files_client.dart';
import '../domain/online_music.dart';
import '../i18n/tr.dart';
import 'wallpaper.dart';

const maxWallpaperImage = 16 * 1024 * 1024;
const maxWallpaperVideo = 200 * 1024 * 1024;
const _maxThumb = 1024 * 1024;

/// 用户又选了别的，这次下载不要了。
class WallpaperCancelled implements Exception {
  const WallpaperCancelled();
}

/// 把壁纸下到 [target]。每收到一些就用 [onBytes] 报一次已经下了多少；[cancelled] 变成真就停。
typedef WallpaperFetch =
    Future<void> Function(
      Wallpaper wallpaper,
      File target, {
      required void Function(int bytes) onBytes,
      required bool Function() cancelled,
    });

/// 从本站下一个文件。只连本站，不跟着跳转走。
Future<void> fetchSiteFile(
  String path,
  File target, {
  int limit = _maxThumb,
  void Function(int bytes)? onBytes,
  bool Function()? cancelled,
}) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final request = await client.getUrl(Uri.parse('https://$cloudHost$path'));
    request.followRedirects = false;
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != HttpStatus.ok ||
        response.contentLength > limit ||
        !(response.headers.contentType?.mimeType.startsWith('image/') ?? false)) {
      throw MusicSearchException(tr('壁纸服务返回的内容无效。'));
    }
    var received = 0;
    await _save(target, response, (bytes) {
      if (cancelled?.call() ?? false) throw const WallpaperCancelled();
      received += bytes;
      if (received > limit) throw MusicSearchException(tr('壁纸超过 16MB，已停止加载。'));
      onBytes?.call(received);
    });
    // 中途断开时，有的连接不报错
    if (response.contentLength > 0 && received != response.contentLength) throw const HttpException('short read');
  } finally {
    client.close(force: true);
  }
}

Future<void> _save(File target, Stream<List<int>> bytes, void Function(int count) onChunk, {FileMode mode = FileMode.write}) async {
  final out = await target.open(mode: mode);
  try {
    await for (final chunk in bytes.timeout(const Duration(seconds: 30))) {
      onChunk(chunk.length);
      await out.writeFrom(chunk);
    }
    await out.flush();
  } finally {
    await out.close();
  }
}

/// 本站的图直接下；云端的一段一段要许可再下，用自己的下载额度。
WallpaperFetch wallpaperFetcher(CloudFilesClient Function() cloud) =>
    (wallpaper, target, {required onBytes, required cancelled}) async {
      if (!wallpaper.inCloud) {
        return fetchSiteFile(wallpaper.url, target, limit: maxWallpaperImage, onBytes: onBytes, cancelled: cancelled);
      }
      final limit = wallpaper.video ? maxWallpaperVideo : maxWallpaperImage;
      final http = HttpClient()..connectionTimeout = const Duration(seconds: 15);
      try {
        // 上次没下完的接着下
        var offset = await target.exists() ? await target.length() : 0;
        if (wallpaper.size > 0 && offset >= wallpaper.size) offset = 0;
        if (offset == 0 && await target.exists()) await target.delete();
        while (true) {
          final chunk = await cloud().chunk(wallpaperId: wallpaper.cloudId, offset: offset);
          if (chunk.size > limit) throw MusicSearchException(tr('文件太大了，当不了壁纸。'));
          final request = await http.getUrl(Uri.parse(chunk.url));
          request.headers.set(HttpHeaders.rangeHeader, chunk.range);
          final response = await request.close().timeout(const Duration(seconds: 30));
          if (response.statusCode != HttpStatus.partialContent) throw HttpException('HTTP ${response.statusCode}');
          final end = chunk.end + 1;
          await _save(target, response, (bytes) {
            if (cancelled()) throw const WallpaperCancelled();
            offset += bytes;
            if (offset > end) throw const HttpException('long read');
            onBytes(offset);
          }, mode: FileMode.append);
          if (offset != end) throw const HttpException('short read');
          if (offset >= chunk.size) return;
        }
      } finally {
        http.close(force: true);
      }
    };
