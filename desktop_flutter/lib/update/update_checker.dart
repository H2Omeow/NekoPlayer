import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../diagnostics/app_info.dart';
import '../domain/cpu_architecture.dart';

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

/// 发布流程为每个版本生成的安装包校验清单。
const checksumsName = 'SHA256SUMS';

/// tag 会拼进下载地址和本地文件名，只接受正常的版本号写法。
bool isSafeTag(String tag) =>
    RegExp(r'^[vV]?\d[0-9A-Za-z.\-]{0,40}$').hasMatch(tag);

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

  /// 背后是谁在运营。gh-proxy.org 会跳到 gh-proxy.com，两个域名给出同样的校验值
  /// 不能算互相印证。走明文 http 的镜像谁都能改，返回空串表示不作数。
  String get operator {
    if (direct) return id;
    final uri = Uri.parse(prefix);
    if (uri.scheme != 'https') return '';
    final host = uri.host.toLowerCase();
    return host == 'gh-proxy.org' || host.endsWith('.gh-proxy.org')
        ? 'gh-proxy.com'
        : host;
  }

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

/// 发布页上的一个附件（安装包）。下载地址不取接口里给的，而是按 tag 和文件名自己拼，
/// 镜像就没法把它换成别处的文件。
class ReleaseAsset {
  const ReleaseAsset({required this.name, this.size = 0, this.sha256 = ''});

  final String name;
  final int size;

  /// 接口给出的 SHA-256（小写十六进制），没有时为空。可信程度取决于是从哪个源查到的。
  final String sha256;

  static ReleaseAsset? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final name = raw['name'];
    final url = raw['browser_download_url'];
    if (name is! String || url is! String || name.isEmpty || url.isEmpty) {
      return null;
    }
    final size = raw['size'];
    final digest = raw['digest'];
    final match = digest is String
        ? RegExp(r'^sha256:([0-9a-fA-F]{64})$').firstMatch(digest.trim())
        : null;
    return ReleaseAsset(
      name: name,
      size: size is num ? size.toInt() : 0,
      sha256: match?.group(1)!.toLowerCase() ?? '',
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
      for (final kind in UpdatePackageKind.values)
        for (final architecture in CpuArchitecture.values)
          if (kind.supports(architecture))
            ReleaseAsset(name: kind.fileName(tag, architecture)),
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

/// 安装包的种类，对应当前这份软件的安装方式。
enum UpdatePackageKind {
  windowsSetup('windows', '-setup.exe'),
  windowsPortable('windows', '-portable.zip'),
  deb('linux', '.deb'),
  rpm('linux', '.rpm'),
  pacman('linux', '.pkg.tar.zst'),
  appImage('linux', '.AppImage'),
  tarball('linux', '.tar.gz');

  const UpdatePackageKind(this.platform, this.suffix);
  final String platform;
  final String suffix;

  /// 发布流程的命名规则，如 `NekoPlayer-v1.6.0-linux-x64.deb`。
  String fileName(String tag, CpuArchitecture architecture) =>
      'NekoPlayer-$tag-$platform-${architecture.name}$suffix';

  /// 安装程序本身是 x86 的，在 32 位 ARM 的 Windows 上跑不起来，那边只发压缩包。
  bool supports(CpuArchitecture architecture) =>
      this != windowsSetup || architecture != CpuArchitecture.arm;
}

/// 这个版本里适合本机的安装包；没有时返回 null，改为打开发布页。
ReleaseAsset? packageAsset(
  ReleaseInfo release,
  UpdatePackageKind kind,
  CpuArchitecture architecture,
) {
  if (!isSafeTag(release.tagName)) return null;
  final name = kind.fileName(release.tagName, architecture);
  return release.assets.where((asset) => asset.name == name).firstOrNull;
}

/// 「打开发布页」的地址，经由 [via]（默认是检查成功的那个源）。
Uri releasePageUri(ReleaseInfo release, {UpdateSource? via}) =>
    (via ?? release.source).wrap(release.htmlUrl);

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

  /// 从一个源读 [tag] 的校验清单里 [name] 那一行；读不到返回 null。
  Future<String?> checksumFrom(
    UpdateSource source,
    String tag,
    String name,
  ) async {
    try {
      final response = await _send(
        source.wrap(releaseAssetUrl(tag, checksumsName)),
        _pageHeaders,
      );
      if (response.statusCode != 200) return null;
      for (final line in const LineSplitter().convert(response.body)) {
        final match = RegExp(
          r'^([0-9a-fA-F]{64})\s+\*?(\S+)\s*$',
        ).firstMatch(line);
        if (match != null && match.group(2) == name) {
          return match.group(1)!.toLowerCase();
        }
      }
    } on UpdateCheckException {
      // 这个源读不到，由调用方看其他源
    }
    return null;
  }

  /// [asset] 可以相信的 SHA-256；没法确认时返回 null。
  ///
  /// 提供安装包的镜像可以连校验值一起换掉，所以不能只听它自己的：GitHub 直连给出的值
  /// 直接采用；直连不通时，要两家互不相干的镜像给出同一个值。
  Future<String?> trustedChecksum(
    ReleaseInfo release,
    ReleaseAsset asset,
    List<UpdateSource> sources,
  ) async {
    final tag = release.tagName;
    if (!isSafeTag(tag)) return null;
    if (release.source.direct && asset.sha256.isNotEmpty) return asset.sha256;
    final mirrors = [
      for (final source in sources)
        if (source.operator.isNotEmpty && !source.direct) source,
    ];
    final claims = [
      for (final source in mirrors)
        checksumFrom(
          source,
          tag,
          asset.name,
        ).then((value) => (operator: source.operator, value: value)),
    ];
    final direct = await checksumFrom(UpdateSource.github, tag, asset.name);
    if (direct != null) return direct;
    final backers = <String, Set<String>>{};
    void count(String value, String operator) {
      if (value.isEmpty || operator.isEmpty) return;
      backers.putIfAbsent(value, () => {}).add(operator);
    }

    count(asset.sha256, release.source.operator);
    for (final claim in await Future.wait(claims)) {
      count(claim.value ?? '', claim.operator);
    }
    final agreed = [
      for (final entry in backers.entries)
        if (entry.value.length >= 2) entry.key,
    ];
    return agreed.length == 1 ? agreed.single : null;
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

// ==================== 设置 ====================

/// 持久化的更新设置。
class UpdatePreferences {
  const UpdatePreferences({
    this.autoCheck = true,
    this.ignoredVersion = '',
    this.source = updateSourceAuto,
    this.customMirror = '',
    this.hotfix,
  });

  final bool autoCheck;

  /// 用户选了「忽略此版本」的版本号（不带 v），自动检查不再为它弹窗。
  final String ignoredVersion;

  /// 「更新源」：[updateSourceChoices] 之一。
  final String source;

  /// 自定义镜像前缀（已规整，以 `/` 结尾）；未填写时为空。
  final String customMirror;

  /// 「热更新」开关；还没问过用户时为 null。
  final bool? hotfix;

  /// 按当前设置要尝试的源。
  List<UpdateSource> get sources => updateSourcesFor(source, customMirror);

  UpdatePreferences copyWith({
    bool? autoCheck,
    String? ignoredVersion,
    String? source,
    String? customMirror,
    bool? hotfix,
  }) => UpdatePreferences(
    autoCheck: autoCheck ?? this.autoCheck,
    ignoredVersion: ignoredVersion ?? this.ignoredVersion,
    source: source ?? this.source,
    customMirror: customMirror ?? this.customMirror,
    hotfix: hotfix ?? this.hotfix,
  );

  String encode() => jsonEncode({
    'autoCheck': autoCheck,
    'ignoredVersion': ignoredVersion,
    'source': source,
    'customMirror': customMirror,
    'hotfix': ?hotfix,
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
        ignoredVersion: json['ignoredVersion'] is String
            ? json['ignoredVersion'] as String
            : '',
        source: source is String && updateSourceChoices.contains(source)
            ? source
            : updateSourceAuto,
        customMirror: json['customMirror'] is String
            ? normalizeMirrorPrefix(json['customMirror'] as String) ?? ''
            : '',
        hotfix: json['hotfix'] is bool ? json['hotfix'] as bool : null,
      );
    } catch (_) {
      return const UpdatePreferences();
    }
  }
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
