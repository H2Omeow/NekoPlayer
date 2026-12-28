import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';

/// 分享 / 私信 / 用户主页 / 社区通知深链。
class AppDeepLink {
  const AppDeepLink({this.shareToken, this.chatPeer, this.userId, this.cloudToken, this.notices = false});
  final String? shareToken;
  final String? chatPeer;
  final String? userId;

  /// 云存储文件分享。
  final String? cloudToken;

  /// 打开社区的通知。
  final bool notices;

  static AppDeepLink? parse(Uri uri) {
    if (uri.scheme == 'https' || uri.scheme == 'http') {
      if (uri.host != 'player.nekoh2o.top') return null;
      final segments = uri.pathSegments;
      if (segments.length >= 2 && segments[0] == 's') {
        final token = segments[1];
        if (RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(token)) {
          return AppDeepLink(shareToken: token);
        }
      }
      return null;
    }
    if (uri.scheme != 'nekoplayer') return null;
    switch (uri.host) {
      case 'cloud':
        final token = uri.pathSegments.firstOrNull ?? '';
        return RegExp(r'^[A-Za-z0-9_-]{8,64}$').hasMatch(token)
            ? AppDeepLink(cloudToken: token)
            : null;
      case 'share':
        final token = uri.queryParameters['token'] ?? '';
        if (RegExp(r'^[A-Za-z0-9_-]{16,64}$').hasMatch(token)) {
          return AppDeepLink(shareToken: token);
        }
        return null;
      case 'chat':
        final peer = (uri.queryParameters['peer'] ?? uri.queryParameters['id'] ?? '').trim();
        return peer.isEmpty ? null : AppDeepLink(chatPeer: peer);
      case 'notices':
        return const AppDeepLink(notices: true);
      case 'user':
        final id = (uri.queryParameters['id'] ?? '').trim();
        return id.isEmpty ? null : AppDeepLink(userId: id);
    }
    return null;
  }
}

/// 端口被占时，那一头是谁。
enum _Other { ours, silent, nobody }

/// 只开一个窗口：第一个进程占住回环端口，后来的进程把链接交给它、请它把窗口显示出来，然后退出。
/// 不依赖 GTK / Win32 单实例机制，Linux 和 Windows 行为一致。
class DeepLinkRouter extends ChangeNotifier {
  DeepLinkRouter._(this._server, {this.portTaken = false});

  static const defaultPort = 47653;
  static const _show = 'show';
  static const _reply = 'nekoplayer';

  final ServerSocket? _server;

  /// 端口上有东西但没按我们的约定回应：旧版本还开着，或者被别的程序占用了，没法替用户判断。
  final bool portTaken;

  /// 用户又启动了一次，或者点了链接：把窗口显示出来。
  VoidCallback? onShow;
  AppDeepLink? _link;
  bool _disposed = false;

  AppDeepLink? get link => _link;

  /// 返回 null 表示已经开着的那个窗口接手了（调用方应直接退出）。
  static Future<DeepLinkRouter?> start(List<String> arguments, {int port = defaultPort}) async {
    final link = arguments.where((value) => value.startsWith('nekoplayer://') || value.contains('/s/')).firstOrNull;
    ServerSocket? server;
    var other = _Other.nobody;
    try {
      server = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    } on SocketException {
      // 绑不上又没人应声：端口被系统留作他用（Windows 装了 Hyper-V 时常见），照常启动
      other = await _call(link, port);
      if (other == _Other.ours) return null;
    }
    final router = DeepLinkRouter._(server, portTaken: other == _Other.silent);
    server?.listen((socket) => unawaited(router._serve(socket)));
    if (link != null) router._consume(link);
    return router;
  }

  static Future<_Other> _call(String? link, int port) async {
    final Socket socket;
    try {
      socket = await Socket.connect(InternetAddress.loopbackIPv4, port, timeout: const Duration(seconds: 3));
    } catch (_) {
      return _Other.nobody;
    }
    try {
      socket.write([_show, ?link].join('\n'));
      await socket.flush();
      unawaited(socket.close().then((_) {}, onError: (_) {}));
      final reply = await utf8.decoder.bind(socket).join().timeout(const Duration(seconds: 3));
      return reply.trim() == _reply ? _Other.ours : _Other.silent;
    } catch (_) {
      return _Other.silent;
    } finally {
      socket.destroy();
    }
  }

  /// 第一行是 `show` 或者链接的才是自己人（旧版本只发一行链接）。网页也能往回环端口发请求，那种一概不理。
  Future<void> _serve(Socket socket) async {
    try {
      final bytes = BytesBuilder();
      await for (final chunk in socket.timeout(const Duration(seconds: 5))) {
        bytes.add(chunk);
        if (bytes.length > 4096) return;
      }
      final text = utf8.decode(bytes.takeBytes(), allowMalformed: true);
      final first = text.split('\n').first.trim();
      if (_disposed || (first != _show && _parse(first) == null)) return;
      onShow?.call();
      _consume(text);
      socket.write(_reply);
      await socket.flush();
    } catch (_) {
      // 对方提前走了：该做的已经做了
    } finally {
      socket.destroy();
    }
  }

  static AppDeepLink? _parse(String line) {
    final uri = Uri.tryParse(line);
    return uri == null ? null : AppDeepLink.parse(uri);
  }

  void _consume(String value) {
    final link = value.split('\n').map((line) => _parse(line.trim())).nonNulls.firstOrNull;
    if (link == null || _disposed) return;
    _link = link;
    notifyListeners();
  }

  void consume() {
    _link = null;
  }

  /// Injects a URL received outside the socket (e.g. native notification).
  void open(String value) => _consume(value);

  @override
  void dispose() {
    _disposed = true;
    unawaited(_server?.close());
    super.dispose();
  }
}
