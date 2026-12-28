import '../i18n/app_language.dart';
import '../i18n/tr.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../domain/online_music.dart';
import '../domain/social_community.dart';
import '../wallpaper/wallpaper.dart';
import 'account_store.dart';

class SiteRequest {
  const SiteRequest(this.uri, this.method, this.token, {this.body, this.picture});
  final Uri uri;
  final String method;
  final String token;
  final Map<String, dynamic>? body;

  /// 要传的图片（JPEG），原样放在请求体里；有它就没有 [body]。
  final Uint8List? picture;
}

/// 没连上本站：没网或者没等到回应，过一会儿再试可能就好了。
class SiteUnreachableException extends MusicSearchException {
  const SiteUnreachableException(super.message);
}

class SiteConflictException implements Exception {
  const SiteConflictException(this.meta);
  final Map<String, dynamic> meta;
}

typedef SiteTransport =
    Future<Map<String, dynamic>> Function(SiteRequest request);

class SiteClient {
  SiteClient({SiteTransport? transport}) : _transport = transport ?? _send;
  final SiteTransport _transport;

  Future<Map<String, dynamic>> _request(
    String path,
    String token, {
    String method = 'GET',
    Map<String, dynamic>? body,
    Uint8List? picture,
    Map<String, String>? query,
    int expectedCode = 0,
    bool allowAnonymous = false,
  }) async {
    if (!allowAnonymous || token.isNotEmpty) {
      AccountStore.validateSiteToken(token);
    }
    try {
      final response = await _transport(
        SiteRequest(
          Uri.https('player.nekoh2o.top', '/$path', query),
          method,
          token,
          body: body,
          picture: picture,
        ),
      );
      if (response['code'] == 409) {
        throw SiteConflictException(
          response['meta'] is Map<String, dynamic>
              ? response['meta'] as Map<String, dynamic>
              : const {},
        );
      }
      if (response['code'] != expectedCode) {
        throw       MusicSearchException(tr('本站未确认操作成功，请检查登录状态后重试。'));
      }
      return response;
    } on HandshakeException {
      throw       MusicSearchException(
        tr('本站 TLS 证书验证失败。请联系站点维护者检查证书；客户端不会忽略安全校验。'),
      );
    } on IOException {
      throw SiteUnreachableException(tr('无法连接本站，请检查网络。'));
    } on TimeoutException {
      throw SiteUnreachableException(tr('本站请求超时，请稍后重试。'));
    } on FormatException {
      throw       MusicSearchException(tr('本站响应格式异常，未修改本地数据。'));
    }
  }

  /// 领取一次性注册码，账户中心注册时要填。
  Future<({String code, int expiresIn})> registerCode() async {
    final Map<String, dynamic> response;
    try {
      response = await _transport(
        SiteRequest(Uri.https('account.nekoh2o.top', '/api/register-code'), 'POST', '', body: const {}),
      );
    } on MusicSearchException {
      rethrow;
    } catch (_) {
      throw MusicSearchException(tr('没能获取注册码，请检查网络后重试。'));
    }
    final data = response['data'];
    if (response['code'] != 0 || data is! Map || data['code'] is! String) {
      throw MusicSearchException(tr('没能获取注册码，请稍后再试。'));
    }
    return (code: data['code'] as String, expiresIn: (data['expiresIn'] as num?)?.toInt() ?? 600);
  }

  Future<Map<String, dynamic>> me(String token) async {
    final body = await _request('auth/sso/me', token);
    if (body['user'] is! Map<String, dynamic>) {
      throw       MusicSearchException(tr('登录令牌无效或已过期。'));
    }
    return body['user'] as Map<String, dynamic>;
  }

  Future<Map<String, dynamic>> pull(String token) async {
    final body = await _request('user/data', token);
    if (body['data'] == null) return {};
    if (body['data'] is! Map<String, dynamic>) {
      throw       MusicSearchException(tr('云端数据格式异常。'));
    }
    return body['data'] as Map<String, dynamic>;
  }

  /// 返回数据与每个分区的云端元数据（旧服务端没有 meta 时为空）。
  Future<({Map<String, dynamic> data, Map<String, dynamic> meta})> fetch(
    String token,
  ) async {
    final body = await _request('user/data', token);
    final data = body['data'] ?? {};
    if (data is! Map<String, dynamic>) {
      throw       MusicSearchException(tr('云端数据格式异常。'));
    }
    final meta = body['meta'] ?? data['meta'];
    return (
      data: data,
      meta: meta is Map<String, dynamic> ? meta : <String, dynamic>{},
    );
  }

  /// 只替换给出的分区；[expected] 为各分区期望的云端 updatedAt（乐观锁）。
  Future<Map<String, dynamic>> patchSections(
    String token, {
    required String device,
    required Map<String, Object?> sections,
    Map<String, int>? expected,
  }) async {
    final response = await _request(
      'user/data/sections',
      token,
      method: 'PATCH',
      body: {'device': device, 'sections': sections, 'expected': ?expected},
    );
    return response['meta'] is Map<String, dynamic>
        ? response['meta'] as Map<String, dynamic>
        : <String, dynamic>{};
  }

  Future<void> push(String token, Map<String, dynamic> data) async {
    await _request('user/data', token, method: 'PUT', body: data);
  }

  Future<void> logout(String token) async {
    await _request('auth/sso/logout', token, method: 'POST');
  }

  /// 本站提供的壁纸和分类，不用登录。
  Future<WallpaperCatalog> wallpapers() async {
    final body = await _request('cloud/wallpapers', '', allowAnonymous: true);
    final data = body['data'];
    if (data is! Map<String, dynamic>) throw MusicSearchException(tr('壁纸列表格式异常。'));
    try {
      return WallpaperCatalog.parse(data);
    } on FormatException {
      throw MusicSearchException(tr('壁纸列表格式异常。'));
    }
  }

  Future<Map<String, dynamic>> commentRequest(
    String path,
    String token, {
    String method = 'GET',
    Map<String, String>? query,
    Map<String, dynamic>? body,
  }) {
    if (!RegExp(r'^comments(?:/[A-Za-z0-9_-]+(?:/like)?)?$').hasMatch(path)) {
      throw       MusicSearchException(tr('评论地址无效。'));
    }
    return _request(
      path,
      token,
      method: method,
      query: query,
      body: body,
      expectedCode: 200,
      allowAnonymous: method == 'GET',
    );
  }

  /// 社区接口。公开分享在未登录时也可读取；写操作要求有效本站令牌。
  Future<Map<String, dynamic>> social(
    String path,
    String token, {
    String method = 'GET',
    Map<String, String>? query,
    Map<String, dynamic>? body,
    Uint8List? picture,
    bool allowAnonymous = false,
  }) {
    if (!path.startsWith('social/') || path.contains('..') || path.contains('\\')) {
      throw       MusicSearchException(tr('社区地址无效。'));
    }
    return _request(
      path,
      token,
      method: method,
      query: query,
      body: body,
      picture: picture,
      allowAnonymous: allowAnonymous,
    );
  }

  /// 服务器在失败的响应里写的原因，已经按界面语言翻译好。
  static Future<String?> _reason(HttpClientResponse response) async {
    try {
      final bytes = await response.take(16).expand((chunk) => chunk).take(4096).toList();
      final body = jsonDecode(utf8.decode(bytes));
      if (body is! Map<String, dynamic>) return null;
      final message = body['msg'];
      if (message is! String || message.isEmpty) return null;
      final mute = body['mute'];
      return mute is Map<String, dynamic> ? [message, ...muteDetails(mute['until'], mute['reason'])].join('\n') : message;
    } on Exception {
      return null;
    }
  }

  static Future<Map<String, dynamic>> _send(SiteRequest request) async {
    // 账户中心只用来领注册码，不带登录凭据
    final registering =
        request.uri.host == 'account.nekoh2o.top' &&
        request.uri.path == '/api/register-code' &&
        request.token.isEmpty;
    if (request.uri.scheme != 'https' ||
        (request.uri.host != 'player.nekoh2o.top' && !registering) ||
        request.uri.port != 443 ||
        request.uri.userInfo.isNotEmpty) {
      throw       MusicSearchException(tr('拒绝向非本站地址发送登录凭据。'));
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 15);
    try {
      return await (() async {
        final outgoing = await client.openUrl(request.method, request.uri);
        outgoing.followRedirects = false;
        outgoing.headers.set(
          HttpHeaders.acceptLanguageHeader,
          AppLanguage.currentTag,
        );
        if (request.token.isNotEmpty) {
          outgoing.headers.set(
            HttpHeaders.authorizationHeader,
            'Bearer ${request.token}',
          );
        }
        if (request.body != null) {
          outgoing.headers.contentType = ContentType.json;
          outgoing.write(jsonEncode(request.body));
        } else if (request.picture case final picture?) {
          outgoing.headers.contentType = ContentType('image', 'jpeg');
          outgoing.contentLength = picture.length;
          outgoing.add(picture);
        }
        final response = await outgoing.close();
        if (response.statusCode == 204 &&
            request.uri.path == '/auth/sso/logout') {
          return {'code': 0};
        }
        if (response.statusCode == 401) {
          throw       MusicSearchException(tr('本站登录已过期，请重新登录。'));
        }
        if (registering && response.statusCode != 200) {
          throw MusicSearchException(
            response.statusCode == 429
                ? tr('获取太频繁，请稍后再试。')
                : tr('没能获取注册码，请稍后再试。'),
          );
        }
        if (response.statusCode != 200 && response.statusCode != 409) {
          final social = request.uri.path.startsWith('/social/');
          // 503 是服务器自己说的「现在不能」，也带着原因
          final reason = social && (response.statusCode < 500 || response.statusCode == 503)
              ? await _reason(response)
              : null;
          if (reason != null) throw MusicSearchException(reason);
          // 内容不存在时服务器会说原因；没说原因的是整个接口都没有
          if (social && response.statusCode == 404) {
            throw MusicSearchException(tr('服务器还没更新，这个功能暂时用不了。'));
          }
          throw MusicSearchException(
            response.statusCode == 500
                ? tr('云端数据读取或写入失败（HTTP 500），请稍后重试。')
                : tr('本站请求失败（HTTP {status}），未发送至重定向地址。', {'status': response.statusCode}),
          );
        }
        final bytes = <int>[];
        await for (final chunk in response) {
          if (bytes.length + chunk.length > 8 * 1024 * 1024) {
            throw       MusicSearchException(tr('云端数据超过 8MB，已停止读取。'));
          }
          bytes.addAll(chunk);
        }
        final result = jsonDecode(utf8.decode(bytes));
        if (result is! Map<String, dynamic>) {
          throw const FormatException('Expected an object');
        }
        return result;
      })().timeout(Duration(seconds: request.picture == null ? 30 : 120));
    } finally {
      client.close(force: true);
    }
  }
}
