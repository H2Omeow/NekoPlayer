import 'dart:async';
import 'dart:io';

import 'package:media_kit/media_kit.dart';

/// 访问 B 站 CDN（视频流、音频流）的请求头。缺 Referer 时 CDN 会返回 403。
///
/// 不能写死 `Range: bytes=0-`：FFmpeg 会原样重发它，拖动进度条或续播时请求的
/// 仍是文件开头，表现为跳转失败或从头播放。不写的话 FFmpeg 会自己带上正确偏移的 Range。
/// CDN 地址本身带签名，不需要 Cookie（Cookie 只发给 api.bilibili.com）。
const biliCdnHeaders = <String, String>{
  'Referer': 'https://www.bilibili.com/',
  'Origin': 'https://www.bilibili.com',
  'Accept': '*/*',
  'User-Agent':
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36',
};

/// 把一个值转成 mpv「路径列表」选项（如 `audio-files`）里的单个元素。
///
/// 路径列表在 Windows 上用 `;` 分隔，其他系统用 `:` 分隔；网址里的 `https:` 和端口号
/// 会被拆开，所以要在分隔符前加反斜杠转义。
String mpvPathListItem(String value, {bool? windows}) {
  final separator = (windows ?? Platform.isWindows) ? ';' : ':';
  return value.replaceAll(separator, '\\$separator');
}

/// 按顺序探测候选地址，返回第一个能正常响应的；都不通时返回 null。
Future<String?> firstReachableUrl(
  List<String> candidates,
  Future<bool> Function(String url) probe,
) async {
  for (final url in candidates) {
    if (await probe(url)) return url;
  }
  return null;
}

/// 探测一个 CDN 地址能否取到数据：带上和播放器相同的请求头，只要 1 个字节。
///
/// 只看状态码，不读正文（服务端忽略 Range 时会回整个文件）。
Future<bool> probeBiliStream(
  String url, {
  Duration timeout = const Duration(seconds: 6),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    return await () async {
      final request = await client.getUrl(Uri.parse(url));
      biliCdnHeaders.forEach(request.headers.set);
      request.headers.set(HttpHeaders.rangeHeader, 'bytes=0-0');
      final response = await request.close();
      return response.statusCode == HttpStatus.ok ||
          response.statusCode == HttpStatus.partialContent;
    }().timeout(timeout);
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

/// 把一路视频（以及可能的独立音频）交给播放器。
///
/// DASH 的音频是独立的一路流，这里通过 mpv 的 `audio-files` 选项作为外挂音轨，
/// 让它和视频在同一次加载里打开：
/// * 不用 `audio-add` / `AudioTrack.uri`：它们要等视频加载完成才能执行，期间会先出画面
///   后出声音，起播位置（续播、切清晰度）也要另外对齐；
/// * media_kit 在 mpv 的 on_load 钩子里按 [Media.httpHeaders] 设置 `http-header-fields`，
///   外挂音轨在钩子之后打开，所以同样带着 Referer / Origin / UA；
/// * 每次都重设 `audio-files`，上一个源的音频不会带到下一个源（durl 的 mp4 自带音频）。
Future<void> openBiliStreams(
  Player player, {
  required String videoUrl,
  String audioUrl = '',
  Duration? start,
  required bool play,
}) async {
  final native = player.platform;
  if (native is NativePlayer) {
    await native.setProperty(
      'audio-files',
      audioUrl.isEmpty ? '' : mpvPathListItem(audioUrl),
    );
  }
  await player.open(
    Media(videoUrl, httpHeaders: biliCdnHeaders, start: start),
    play: play,
  );
}
