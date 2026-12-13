import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import '../diagnostics/app_info.dart';

/// 检查更新：读 GitHub 上最新的正式版（不含预发布和草稿），与当前版本比较。
///
/// 国内直连 GitHub 经常不通，所以内置了几个前缀式镜像（镜像地址 = 前缀 + 完整的 GitHub 地址），
/// 也允许用户填自定义镜像。这个文件只有数据和逻辑，不依赖界面，便于单测。请求不带任何凭据。
const githubRepository = 'H2Omeow/NekoPlayer';
const latestReleaseApi =
    'https://api.github.com/repos/$githubRepository/releases/latest';
const latestReleasePage =
    'https://github.com/$githubRepository/releases/latest';

String releasePageUrl(String tag) =>
    'https://github.com/$githubRepository/releases/tag/$tag';

String releaseAssetUrl(String tag, String name) =>
    'https://github.com/$githubRepository/releases/download/$tag/$name';

/// 仓库里每个版本的更新说明（镜像不代理接口时，从这里拿说明）。
String releaseNotesUrl(String tag) =>
    'https://raw.githubusercontent.com/$githubRepository/$tag/docs/RELEASE_$tag.md';

// ==================== 更新源 ====================

/// 一个更新源：GitHub 直连（前缀为空）或前缀式镜像。
class UpdateSource {
  const UpdateSource(this.id, this.prefix);

  /// 用户可填的自定义镜像；[prefix] 应先经过 [normalizeMirrorPrefix]。
  const UpdateSource.custom(String prefix) : this(updateSourceCustom, prefix);

  static const github = UpdateSource('github', '');
  static const ghProxyCom = UpdateSource(
    'gh-proxy.com',
    'https://gh-proxy.com/',
  );
  static const ghfastTop = UpdateSource('ghfast.top', 'https://ghfast.top/');

  /// 会跳转到 gh-proxy.com，作为备用域名。
  static const ghProxyOrg = UpdateSource(
    'gh-proxy.org',
    'https://gh-proxy.org/',
  );

  /// 内置的源，也是「自动」模式的尝试顺序。
  static const builtins = [github, ghProxyCom, ghfastTop, ghProxyOrg];

  final String id;

  /// 镜像前缀（以 `/` 结尾）；GitHub 直连为空。
  final String prefix;

  bool get direct => prefix.isEmpty;
  bool get isCustom => id == updateSourceCustom;

  /// 把一个 GitHub 地址换成经由这个源的地址。
  Uri wrap(String githubUrl) => Uri.parse('$prefix$githubUrl');

  @override
  bool operator ==(Object other) =>
      other is UpdateSource && other.id == id && other.prefix == prefix;

  @override
  int get hashCode => Object.hash(id, prefix);

  @override
  String toString() => direct ? id : '$id($prefix)';
}

/// 「更新源」设置的取值：自动、自定义镜像，或某个内置源的 [UpdateSource.id]。
const updateSourceAuto = 'auto';
const updateSourceCustom = 'custom';

/// 设置里可选的更新源，按显示顺序。
const updateSourceChoices = [
  updateSourceAuto,
  'github',
  'gh-proxy.com',
  'ghfast.top',
  'gh-proxy.org',
  updateSourceCustom,
];

/// 校验并规整自定义镜像前缀：必须以 http:// 或 https:// 开头，自动补结尾的 `/`。
/// 不合法（含空白、空串、只有协议头）时返回 null。
String? normalizeMirrorPrefix(String input) {
  final value = input.trim();
  final match = RegExp(r'^(https?)://', caseSensitive: false).firstMatch(value);
  if (match == null || value.length == match.end) return null;
  if (value.contains(RegExp(r'\s'))) return null;
  final normalized =
      '${match.group(1)!.toLowerCase()}://${value.substring(match.end)}';
  if ((Uri.tryParse(normalized)?.host ?? '').isEmpty) return null;
  return normalized.endsWith('/') ? normalized : '$normalized/';
}

/// 按设置得到要尝试的源：选了单个源就只用它；「自动」依次尝试内置的源。
/// 选了自定义镜像但前缀无效时按「自动」处理。
List<UpdateSource> updateSourcesFor(String choice, String customPrefix) {
  if (choice == updateSourceCustom) {
    final prefix = normalizeMirrorPrefix(customPrefix);
    return prefix == null
        ? UpdateSource.builtins
        : [UpdateSource.custom(prefix)];
  }
  for (final source in UpdateSource.builtins) {
    if (source.id == choice) return [source];
  }
  return UpdateSource.builtins;
}

/// 「换个下载源」里列出的源：内置的源，加上已填写的自定义镜像。
List<UpdateSource> downloadSourcesFor(String customPrefix) {
  final prefix = normalizeMirrorPrefix(customPrefix);
  return [
    ...UpdateSource.builtins,
    if (prefix != null) UpdateSource.custom(prefix),
  ];
}

/// 从发布页地址（或镜像 302 的 Location，可能是 `/https://github.com/...` 这样的相对地址）
/// 里读出 tag。
String? tagFromReleaseUrl(String url) {
  final match = RegExp(r'/releases/tag/([^/?#]+)').firstMatch(url);
  if (match == null) return null;
  try {
    final tag = Uri.decodeComponent(match.group(1)!).trim();
    return tag.isEmpty ? null : tag;
  } catch (_) {
    return null;
  }
}

// ==================== 发布信息 ====================

/// 发布页上的一个附件（安装包）。
class ReleaseAsset {
  const ReleaseAsset({
    required this.name,
    required this.downloadUrl,
    this.size = 0,
  });

  final String name;

  /// GitHub 上的原始下载地址（不含镜像前缀）。
  final String downloadUrl;
  final int size;

  static ReleaseAsset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final url = raw['browser_download_url'];
    if (name is! String || url is! String || name.isEmpty || url.isEmpty) {
      return null;
    }
    final size = raw['size'];
    return ReleaseAsset(
      name: name,
      downloadUrl: url,
      size: size is num ? size.toInt() : 0,
    );
  }
}

/// 一个 GitHub Release。
class ReleaseInfo {
  const ReleaseInfo({
    required this.tagName,
    required this.htmlUrl,
    this.name = '',
    this.body = '',
    this.publishedAt,
    this.assets = const [],
    this.source = UpdateSource.github,
  });

  /// 形如 `v1.5.3`。
  final String tagName;
  final String name;

  /// Markdown 格式的更新说明。
  final String body;

  /// GitHub 上的发布页地址（不含镜像前缀）。
  final String htmlUrl;

  /// 发布时间；经镜像的备用方式取到时未知。
  final DateTime? publishedAt;
  final List<ReleaseAsset> assets;

  /// 检查成功时用的源，默认也从这里下载。
  final UpdateSource source;

  /// 去掉 `v` 前缀后的版本号，如 `1.5.3`。
  String get version => normalizeVersion(tagName);

  ReleaseInfo withSource(UpdateSource next) => ReleaseInfo(
    tagName: tagName,
    htmlUrl: htmlUrl,
    name: name,
    body: body,
    publishedAt: publishedAt,
    assets: assets,
    source: next,
  );

  /// 解析 `releases/latest` 的响应；缺少 tag 或发布页地址时抛出 [FormatException]。
  factory ReleaseInfo.fromJson(Object? raw) {
    if (raw is! Map) throw const FormatException('release is not an object');
    final tag = raw['tag_name'];
    final html = raw['html_url'];
    if (tag is! String || tag.trim().isEmpty) {
      throw const FormatException('release has no tag_name');
    }
    if (html is! String || html.isEmpty) {
      throw const FormatException('release has no html_url');
    }
    final published = raw['published_at'];
    final assets = raw['assets'];
    return ReleaseInfo(
      tagName: tag.trim(),
      name: raw['name'] is String ? raw['name'] as String : '',
      body: raw['body'] is String ? raw['body'] as String : '',
      htmlUrl: html,
      publishedAt: published is String ? DateTime.tryParse(published) : null,
      assets: assets is List
          ? assets
                .map(ReleaseAsset.fromJson)
                .whereType<ReleaseAsset>()
                .toList(growable: false)
          : const [],
    );
  }

  /// 只知道 tag 时（镜像不代理接口）：发布页和安装包地址按命名规则拼出来。
  factory ReleaseInfo.fromTag(
    String tag, {
    String body = '',
    UpdateSource source = UpdateSource.github,
  }) => ReleaseInfo(
    tagName: tag,
    htmlUrl: releasePageUrl(tag),
    body: body,
    source: source,
    assets: [
      for (final arch in const ['x64', 'arm64'])
        ReleaseAsset(
          name: 'NekoPlayer-$tag-windows-$arch-setup.exe',
          downloadUrl: releaseAssetUrl(
            tag,
            'NekoPlayer-$tag-windows-$arch-setup.exe',
          ),
        ),
    ],
  );
}

// ==================== 版本比较 ====================

/// 去掉 `v` 前缀和 `+构建号`：`v1.5.3` → `1.5.3`，`1.5.2+41` → `1.5.2`。
String normalizeVersion(String raw) {
  var value = raw.trim();
  if (value.startsWith('v') || value.startsWith('V')) {
    value = value.substring(1);
  }
  final plus = value.indexOf('+');
  return plus < 0 ? value : value.substring(0, plus);
}

/// 比较两个版本号：返回负数表示 [a] 更旧，0 表示相同，正数表示 [a] 更新。
///
/// 主体按数字逐段比较（`1.10.0` > `1.9.9`，缺的段按 0 算）。主体相同时再看 `-` 后的后缀：
/// 本项目的 `-fix`、`-fix.2` 是正式版之后的修复版（`1.4.9-fix` > `1.4.9`），
/// `-pre`/`-beta`/`-rc` 等是之前的预览版；同类后缀按末尾的序号比较（没有序号算 1）。
int compareVersions(String a, String b) {
  final left = _ParsedVersion(a);
  final right = _ParsedVersion(b);
  final length = left.core.length > right.core.length
      ? left.core.length
      : right.core.length;
  for (var i = 0; i < length; i++) {
    final x = i < left.core.length ? left.core[i] : 0;
    final y = i < right.core.length ? right.core[i] : 0;
    if (x != y) return x.compareTo(y);
  }
  if (left.rank != right.rank) return left.rank.compareTo(right.rank);
  return left.serial.compareTo(right.serial);
}

bool isNewerVersion(String candidate, String current) =>
    compareVersions(candidate, current) > 0;

class _ParsedVersion {
  factory _ParsedVersion(String raw) {
    final value = normalizeVersion(raw);
    final dash = value.indexOf('-');
    final coreText = dash < 0 ? value : value.substring(0, dash);
    final suffix = dash < 0 ? '' : value.substring(dash + 1).toLowerCase();
    final core = coreText
        .split('.')
        .map(
          (part) => int.tryParse(RegExp(r'^\d+').stringMatch(part) ?? '') ?? 0,
        )
        .toList();
    if (suffix.isEmpty) return _ParsedVersion._(core, 0, 0);
    final pre = RegExp(r'^(pre|alpha|beta|rc|dev|preview)').hasMatch(suffix);
    final serial =
        int.tryParse(RegExp(r'(\d+)$').stringMatch(suffix) ?? '') ?? 1;
    return _ParsedVersion._(core, pre ? -1 : 1, serial);
  }

  const _ParsedVersion._(this.core, this.rank, this.serial);

  final List<int> core;

  /// -1 预览版，0 正式版，1 修复版。
  final int rank;
  final int serial;
}

// ==================== 安装包选择 ====================

/// 更新包的目标平台。
enum UpdateTarget { windowsX64, windowsArm64, linux, other }

/// 当前进程对应的更新目标。按当前程序的架构选，不跟着系统变：
/// 在 ARM 版 Windows 上用 x64 模拟运行的安装，继续给它 x64 安装包。
UpdateTarget currentUpdateTarget() {
  if (Platform.isWindows) {
    return Abi.current() == Abi.windowsArm64
        ? UpdateTarget.windowsArm64
        : UpdateTarget.windowsX64;
  }
  if (Platform.isLinux) return UpdateTarget.linux;
  return UpdateTarget.other;
}

/// 当前平台应直接下载的安装包：Windows x64 / arm64 各用对应的 `-setup.exe`。
///
/// Linux 不直接下载（deb / rpm / tar.gz 由用户自己挑），其他平台也没有，返回 null。
ReleaseAsset? installerAsset(ReleaseInfo release, UpdateTarget target) {
  final suffix = switch (target) {
    UpdateTarget.windowsX64 => '-windows-x64-setup.exe',
    UpdateTarget.windowsArm64 => '-windows-arm64-setup.exe',
    UpdateTarget.linux || UpdateTarget.other => null,
  };
  if (suffix == null) return null;
  final exact = 'NekoPlayer-${release.tagName}$suffix'.toLowerCase();
  ReleaseAsset? fallback;
  for (final asset in release.assets) {
    final name = asset.name.toLowerCase();
    if (name == exact) return asset;
    if (fallback == null && name.endsWith(suffix)) fallback = asset;
  }
  return fallback;
}

/// 「下载更新」要打开的地址：有对应安装包就是它的下载地址，否则是发布页；
/// 都经由 [via]（默认是检查成功的那个源）。
Uri updateDownloadUri(
  ReleaseInfo release,
  UpdateTarget target, {
  UpdateSource? via,
}) => (via ?? release.source).wrap(
  installerAsset(release, target)?.downloadUrl ?? release.htmlUrl,
);

// ==================== 网络 ====================

class UpdateHttpResponse {
  const UpdateHttpResponse(
    this.statusCode,
    this.body, {
    this.headers = const {},
  });

  final int statusCode;
  final String body;

  /// 响应头，键名小写。
  final Map<String, String> headers;
}

/// 发一个 GET 请求（测试里换成假的）。[followRedirects] 为 false 时把 3xx 原样返回。
typedef UpdateTransport =
    Future<UpdateHttpResponse> Function(
      Uri uri,
      Map<String, String> headers, {
      bool followRedirects,
    });

/// 默认的网络实现：dart:io，整次请求 [timeout] 内完成，响应最多读 1 MB。
Future<UpdateHttpResponse> sendUpdateRequest(
  Uri uri,
  Map<String, String> headers, {
  bool followRedirects = true,
  Duration timeout = const Duration(seconds: 10),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    return await () async {
      final request = await client.getUrl(uri);
      request.followRedirects = followRedirects;
      headers.forEach(request.headers.set);
      final response = await request.close();
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > 1024 * 1024) {
          throw const FormatException('response too large');
        }
      }
      final responseHeaders = <String, String>{};
      response.headers.forEach(
        (name, values) =>
            responseHeaders[name.toLowerCase()] = values.join(','),
      );
      return UpdateHttpResponse(
        response.statusCode,
        utf8.decode(bytes, allowMalformed: true),
        headers: responseHeaders,
      );
    }().timeout(timeout);
  } finally {
    client.close(force: true);
  }
}

/// 检查失败的原因，界面据此给出提示。
enum UpdateFailure {
  /// 连不上（断网、DNS 失败、连接被拒、TLS 握手失败）。
  network,

  /// 超时。
  timeout,

  /// GitHub 限流（未登录的接口每小时 60 次/IP）或镜像限流。
  rateLimited,

  /// 还没有正式发布的版本。
  notFound,

  /// 其他 HTTP 错误。
  server,

  /// 返回的内容无法解析。
  invalidResponse,
}

class UpdateCheckException implements Exception {
  const UpdateCheckException(this.failure, {this.statusCode, this.detail = ''});

  final UpdateFailure failure;
  final int? statusCode;
  final String detail;

  @override
  String toString() =>
      'UpdateCheckException(${failure.name}'
      '${statusCode == null ? '' : ', HTTP $statusCode'}'
      '${detail.isEmpty ? '' : ', $detail'})';
}

/// 向 GitHub（或镜像）查询最新版本。
class UpdateChecker {
  UpdateChecker({UpdateTransport? transport, this.currentVersion = appVersion})
    : _transport = transport ?? sendUpdateRequest;

  final UpdateTransport _transport;
  final String currentVersion;

  String get _userAgent => 'NekoPlayer/${normalizeVersion(currentVersion)}';

  /// 接口请求头：不带任何凭据；GitHub 要求带 User-Agent。
  Map<String, String> get apiHeaders => {
    'Accept': 'application/vnd.github+json',
    'User-Agent': _userAgent,
  };

  Map<String, String> get _pageHeaders => {
    'Accept': '*/*',
    'User-Agent': _userAgent,
  };

  /// 按顺序尝试 [sources]，第一个成功的为准；都失败时抛出最后一个错误。
  Future<ReleaseInfo> fetchLatest({
    List<UpdateSource> sources = UpdateSource.builtins,
  }) async {
    UpdateCheckException? last;
    for (final source in sources) {
      try {
        return await fetchFrom(source);
      } on UpdateCheckException catch (failure) {
        last = failure;
      }
    }
    throw last ?? const UpdateCheckException(UpdateFailure.network);
  }

  /// 从一个源取最新版本：先请求「前缀 + 接口地址」；镜像不代理接口（或返回的不是合法 JSON）时，
  /// 改为从「前缀 + 发布页 /releases/latest」的跳转里读 tag，再取仓库里的更新说明。
  Future<ReleaseInfo> fetchFrom(UpdateSource source) async {
    try {
      final response = await _send(source.wrap(latestReleaseApi), apiHeaders);
      _checkStatus(response);
      try {
        return ReleaseInfo.fromJson(
          jsonDecode(response.body),
        ).withSource(source);
      } on FormatException catch (failure) {
        throw UpdateCheckException(
          UpdateFailure.invalidResponse,
          detail: failure.message,
        );
      }
    } on UpdateCheckException {
      if (source.direct) rethrow;
      return _fromReleasePage(source);
    }
  }

  Future<ReleaseInfo> _fromReleasePage(UpdateSource source) async {
    var uri = source.wrap(latestReleasePage);
    String? tag;
    // 不自动跟随跳转：tag 就在 302 的 Location 里。镜像之间的跳转（gh-proxy.org →
    // gh-proxy.com）这类 Location 里没有 tag 的，手动跟过去再看。
    for (var hop = 0; hop < 5 && tag == null; hop++) {
      final response = await _send(uri, _pageHeaders, followRedirects: false);
      final location = response.headers['location'] ?? '';
      if (response.statusCode >= 300 &&
          response.statusCode < 400 &&
          location.isNotEmpty) {
        tag = tagFromReleaseUrl(location);
        uri = uri.resolve(location);
        continue;
      }
      _checkStatus(response);
      tag = tagFromReleaseUrl(uri.toString());
      if (tag == null) {
        throw const UpdateCheckException(
          UpdateFailure.invalidResponse,
          detail: 'no tag in the release page redirect',
        );
      }
    }
    if (tag == null) {
      throw const UpdateCheckException(
        UpdateFailure.invalidResponse,
        detail: 'too many redirects',
      );
    }
    return ReleaseInfo.fromTag(
      tag,
      body: await _releaseNotes(source, tag),
      source: source,
    );
  }

  /// 仓库里的 `docs/RELEASE_<tag>.md`；取不到（404、网络错误、镜像返回了网页）时留空。
  Future<String> _releaseNotes(UpdateSource source, String tag) async {
    try {
      final response = await _send(
        source.wrap(releaseNotesUrl(tag)),
        _pageHeaders,
      );
      if (response.statusCode != 200) return '';
      final text = response.body.trim();
      if (text.startsWith('<')) return '';
      return text;
    } on UpdateCheckException {
      return '';
    }
  }

  Future<UpdateHttpResponse> _send(
    Uri uri,
    Map<String, String> headers, {
    bool followRedirects = true,
  }) async {
    try {
      return await _transport(uri, headers, followRedirects: followRedirects);
    } on TimeoutException {
      throw const UpdateCheckException(UpdateFailure.timeout);
    } on FormatException catch (failure) {
      throw UpdateCheckException(
        UpdateFailure.invalidResponse,
        detail: failure.message,
      );
    } catch (failure) {
      // SocketException（断网、DNS）、TlsException（握手失败）、HttpException 等
      throw UpdateCheckException(
        UpdateFailure.network,
        detail: failure is SocketException ? failure.message : '$failure',
      );
    }
  }

  void _checkStatus(UpdateHttpResponse response) {
    final status = response.statusCode;
    if (status == 200) return;
    if (status == 429 ||
        (status == 403 && response.headers['x-ratelimit-remaining'] == '0')) {
      throw UpdateCheckException(UpdateFailure.rateLimited, statusCode: status);
    }
    if (status == 404) {
      throw const UpdateCheckException(UpdateFailure.notFound, statusCode: 404);
    }
    throw UpdateCheckException(UpdateFailure.server, statusCode: status);
  }
}

// ==================== 设置与节流 ====================

/// 持久化的更新设置。
class UpdatePreferences {
  const UpdatePreferences({
    this.autoCheck = true,
    this.lastCheckedAt = 0,
    this.ignoredVersion = '',
    this.source = updateSourceAuto,
    this.customMirror = '',
  });

  final bool autoCheck;

  /// 上次成功检查的时间（毫秒时间戳），0 表示从未检查过。
  final int lastCheckedAt;

  /// 用户选了「忽略此版本」的版本号（不带 v），自动检查不再为它弹窗。
  final String ignoredVersion;

  /// 「更新源」：[updateSourceChoices] 之一。
  final String source;

  /// 自定义镜像前缀（已规整，以 `/` 结尾）；未填写时为空。
  final String customMirror;

  /// 按当前设置要尝试的源。
  List<UpdateSource> get sources => updateSourcesFor(source, customMirror);

  UpdatePreferences copyWith({
    bool? autoCheck,
    int? lastCheckedAt,
    String? ignoredVersion,
    String? source,
    String? customMirror,
  }) => UpdatePreferences(
    autoCheck: autoCheck ?? this.autoCheck,
    lastCheckedAt: lastCheckedAt ?? this.lastCheckedAt,
    ignoredVersion: ignoredVersion ?? this.ignoredVersion,
    source: source ?? this.source,
    customMirror: customMirror ?? this.customMirror,
  );

  String encode() => jsonEncode({
    'autoCheck': autoCheck,
    'lastCheckedAt': lastCheckedAt,
    'ignoredVersion': ignoredVersion,
    'source': source,
    'customMirror': customMirror,
  });

  /// 读不出来时按默认值（自动检查开启、更新源自动）处理。
  factory UpdatePreferences.decode(String? raw) {
    if (raw == null || raw.isEmpty) return const UpdatePreferences();
    try {
      final json = jsonDecode(raw);
      if (json is! Map) return const UpdatePreferences();
      final source = json['source'];
      return UpdatePreferences(
        autoCheck: json['autoCheck'] is bool ? json['autoCheck'] as bool : true,
        lastCheckedAt: json['lastCheckedAt'] is num
            ? (json['lastCheckedAt'] as num).toInt()
            : 0,
        ignoredVersion: json['ignoredVersion'] is String
            ? json['ignoredVersion'] as String
            : '',
        source: source is String && updateSourceChoices.contains(source)
            ? source
            : updateSourceAuto,
        customMirror: json['customMirror'] is String
            ? normalizeMirrorPrefix(json['customMirror'] as String) ?? ''
            : '',
      );
    } catch (_) {
      return const UpdatePreferences();
    }
  }
}

/// 自动检查的最短间隔。
const autoCheckInterval = Duration(hours: 24);

/// 现在是否该自动检查：开关打开，且距上次检查已满 [interval]。
/// 系统时间被往回调过（上次检查时间在未来）时也检查，避免一直卡住不查。
bool autoCheckDue(
  UpdatePreferences preferences,
  DateTime now, {
  Duration interval = autoCheckInterval,
}) {
  if (!preferences.autoCheck) return false;
  if (preferences.lastCheckedAt <= 0) return true;
  final elapsed = now.millisecondsSinceEpoch - preferences.lastCheckedAt;
  return elapsed < 0 || elapsed >= interval.inMilliseconds;
}

/// 是否要为 [release] 弹出更新提示：比当前版本新才提示；
/// 自动检查时跳过被忽略的版本，手动检查照样提示。
bool shouldOfferUpdate(
  ReleaseInfo release, {
  required String currentVersion,
  required String ignoredVersion,
  required bool manual,
}) {
  if (!isNewerVersion(release.version, currentVersion)) return false;
  if (manual) return true;
  return ignoredVersion.isEmpty ||
      compareVersions(release.version, ignoredVersion) != 0;
}
