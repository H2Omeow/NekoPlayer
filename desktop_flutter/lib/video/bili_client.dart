import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../i18n/tr.dart';
import 'bili_episodes.dart';
import 'bili_find.dart';
import 'bili_live.dart';
import 'bili_mine.dart';
import 'bili_player_api.dart';
import 'bili_replies.dart';
import 'bili_space.dart';
import 'bili_suggest.dart';

/// B 站视频模块的网络与数据层。
///
/// 桌面端直接走 B 站的公开 Web 接口，不依赖 JS 插件：
/// * 搜索 / 详情 / 相关推荐 / 热门走 `x/web-interface/*`；
/// * 取流走 `x/player/wbi/playurl`：优先要 DASH（`fnval=4048`，视频、音频分开的两路流，
///   1080P 及以上只有 DASH 才给），没有 DASH 时退回 `fnval=1` 的 mp4 单文件；
/// * 弹幕走 `x/v2/dm/web/seg.so`，返回 protobuf，这里手写解码（不引第三方）。
///
/// wbi 签名（`w_rid`）只在少数接口上强制，但带上更稳，所以统一加。

class BiliVideo {
  const BiliVideo({
    required this.bvid,
    required this.aid,
    required this.title,
    required this.cover,
    required this.upName,
    this.upFace = '',
    this.upMid = 0,
    this.durationSec = 0,
    this.views = 0,
    this.danmakuCount = 0,
    this.pubdate = 0,
  });

  final String bvid;
  final int aid;
  final String title;
  final String cover;
  final String upName;
  final String upFace;

  /// UP 主的 uid；数据源没给时是 0，界面上就不做成可点的。
  final int upMid;
  final int durationSec;
  final int views;
  final int danmakuCount;
  final int pubdate;

  BiliVideo copyWith({String? title, String? cover}) => BiliVideo(
    bvid: bvid,
    aid: aid,
    title: title ?? this.title,
    cover: cover ?? this.cover,
    upName: upName,
    upFace: upFace,
    upMid: upMid,
    durationSec: durationSec,
    views: views,
    danmakuCount: danmakuCount,
    pubdate: pubdate,
  );
}

class BiliDetail {
  const BiliDetail({
    required this.video,
    required this.cid,
    required this.desc,
    required this.tname,
    this.ownerMid = 0,
    this.ownerFace = '',
    this.views = 0,
    this.danmakuCount = 0,
    this.replyCount = 0,
    this.likeCount = 0,
    this.coinCount = 0,
    this.favCount = 0,
    this.shareCount = 0,
    this.reprint = false,
    this.noReprint = false,
    this.pages = const [],
    this.season,
    this.interactive = false,
  });

  final BiliVideo video;
  final int cid;
  final String desc;
  final String tname;
  final int ownerMid;
  final String ownerFace;
  final int views;
  final int danmakuCount;
  final int replyCount;
  final int likeCount;
  final int coinCount;
  final int favCount;
  final int shareCount;

  /// 投稿类型是「转载」（接口里 copyright 为 2；1 是自制）。
  final bool reprint;

  /// 自制且 UP 主声明了「未经授权，禁止转载」。
  final bool noReprint;

  /// 分 P；单 P 的视频也有一项。
  final List<BiliPart> pages;

  /// 所在的合集；不在合集里时为 null。
  final BiliSeason? season;

  /// 互动视频：剧情分支由播放器来选，不按分 P 播。
  final bool interactive;
}

/// UP 主名片里播放页用得到的部分。
class BiliUpCard {
  const BiliUpCard({required this.follower, required this.archiveCount});

  final int follower;
  final int archiveCount;
}

class BiliDanmaku {
  const BiliDanmaku({
    required this.progressMs,
    required this.mode,
    required this.fontSize,
    required this.color,
    required this.content,
    this.weight = 1,
    this.gradient = false,
  });

  final int progressMs;
  final int mode;
  final int fontSize;
  final int color;
  final String content;
  final int weight;

  /// 大会员渐变色。
  final bool gradient;
}

class BiliPlaySource {
  const BiliPlaySource({
    required this.url,
    required this.quality,
    required this.label,
    required this.acceptQuality,
    required this.acceptLabels,
    this.backupUrls = const [],
    this.audioUrl = '',
    this.audioBackupUrls = const [],
    this.dash = false,
    this.codecId = 0,
    this.audioId = 0,
    this.audioStreams = const [],
  });

  /// DASH 时是纯视频流；durl（mp4 单文件）时音视频在同一个文件里。
  final String url;
  final int quality;
  final String label;

  /// 清晰度菜单可选的档位（qn，从高到低），与 [acceptLabels] 按下标一一对应。
  final List<int> acceptQuality;
  final List<String> acceptLabels;

  /// 视频的备用 CDN 地址（`backup_url`），主地址失败时依次尝试。
  final List<String> backupUrls;

  /// 独立的音频流（只有 DASH 才有）；空字符串表示没有独立音频。
  final String audioUrl;
  final List<String> audioBackupUrls;

  /// 是否来自 DASH（视频和音频分开）。
  final bool dash;

  /// 视频编码：7=AVC/H.264，12=HEVC，13=AV1；durl 时为 0。
  final int codecId;

  /// 音频流 id：30216=64K，30232=132K，30280=192K；没有独立音频时为 0。
  final int audioId;

  /// 这个视频提供的全部音频流，含 Hi-Res（30251，来自 `dash.flac`）。当音乐播放时按音质挑。
  final List<BiliDashStream> audioStreams;

  /// 视频的主地址在前、备用地址在后（去重、去空）。
  List<String> get videoUrls => distinctUrls([url, ...backupUrls]);

  /// 音频的主地址在前、备用地址在后；没有独立音频时为空。
  List<String> get audioUrls =>
      audioUrl.isEmpty ? const [] : distinctUrls([audioUrl, ...audioBackupUrls]);

  /// 视频或音频是否还有备用地址可换。
  bool get hasBackups => videoUrls.length > 1 || audioUrls.length > 1;

  /// 清晰度菜单里某一档的名称：优先用接口给的 `accept_description`，取不到时用内置名称。
  String labelFor(int qn) {
    final index = acceptQuality.indexOf(qn);
    if (index >= 0 && index < acceptLabels.length && acceptLabels[index].isNotEmpty) {
      return acceptLabels[index];
    }
    return qualityLabel(qn);
  }
}

/// DASH 里的一路视频流或音频流。
class BiliDashStream {
  const BiliDashStream({
    required this.id,
    required this.url,
    this.backupUrls = const [],
    this.bandwidth = 0,
    this.codecId = 0,
    this.width = 0,
    this.height = 0,
    this.frameRate = '',
  });

  /// 视频流是清晰度 qn（80=1080P、112=1080P+…），音频流是音质 id（30280=192K…）。
  final int id;
  final String url;
  final List<String> backupUrls;
  final int bandwidth;

  /// 7=AVC/H.264，12=HEVC，13=AV1；音频流通常为 0。
  final int codecId;
  final int width;
  final int height;
  final String frameRate;

  /// 主地址在前、备用地址在后（去重、去空）。
  List<String> get urls => distinctUrls([url, ...backupUrls]);

  /// 解析 `dash.video[]` / `dash.audio[]` 的一项。
  ///
  /// 接口里同一个字段有下划线（`base_url`、`backup_url`）和驼峰（`baseUrl`、`backupUrl`）
  /// 两种写法，有时还同时出现，两种都认。没有任何可用地址时返回 null。
  static BiliDashStream? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final urls = distinctUrls([
      for (final key in const ['base_url', 'baseUrl'])
        if (raw[key] is String) normalizeUrl(raw[key] as String),
      for (final key in const ['backup_url', 'backupUrl'])
        if (raw[key] is List)
          for (final item in raw[key] as List)
            if (item is String) normalizeUrl(item),
    ]);
    if (urls.isEmpty) return null;
    return BiliDashStream(
      id: asInt(raw['id']),
      url: urls.first,
      backupUrls: urls.skip(1).toList(growable: false),
      bandwidth: asInt(raw['bandwidth']),
      codecId: asInt(raw['codecid'] ?? raw['codecId']),
      width: asInt(raw['width']),
      height: asInt(raw['height']),
      frameRate: '${raw['frame_rate'] ?? raw['frameRate'] ?? ''}',
    );
  }
}

class BiliAccount {
  const BiliAccount({
    this.mid = 0,
    this.name = '',
    this.face = '',
    this.isLogin = false,
    this.vip = false,
  });

  final int mid;
  final String name;
  final String face;
  final bool isLogin;

  /// 大会员；发动图、渐变色弹幕要用。
  final bool vip;

  static const guest = BiliAccount();
}

class BiliQrTicket {
  const BiliQrTicket(this.key, this.url);
  final String key;
  final String url;
}

/// 当前账号与某个视频的互动状态。
class BiliRelation {
  const BiliRelation({this.liked = false, this.coins = 0, this.favorited = false});
  final bool liked;
  final int coins;
  final bool favorited;

  static const none = BiliRelation();
}

/// 一键三连的结果：哪几样成功了，这次投了几个币。
typedef BiliTriple = ({bool liked, int coins, bool favorited});

enum BiliQrState { waiting, scanned, success, expired }

class BiliQrPoll {
  const BiliQrPoll(this.state, {this.message = ''});
  final BiliQrState state;
  final String message;
}

class BiliException implements Exception {
  const BiliException(this.message, [this.code = -1]);
  final String message;
  final int code;

  /// 本地错误码：已登录但 Cookie 里没有 bili_jct，写接口无法调用。
  static const noCsrf = -90001;

  /// 登录态缺失或失效（未登录 / csrf 校验失败）。
  bool get needsLogin => code == -101 || code == -111;

  /// 被 B 站风控拦下（-352、-412 或 HTTP 412）。
  bool get restricted => code == -352 || code == -412 || code == -799;

  @override
  String toString() => message;
}

const biliUserAgent = _userAgent;
const _userAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

/// 登录态：Cookie 存在 SharedPreferences 里（明文，仅本机）。
class BiliSession {
  BiliSession._();
  static final BiliSession instance = BiliSession._();

  static const _keyCookie = 'bili_cookie';
  static const _keyMid = 'bili_mid';
  static const _keyName = 'bili_name';
  static const _keyFace = 'bili_face';
  static const _keyVip = 'bili_vip';
  static const _keyDevice = 'bili_device_cookie';

  SharedPreferences? _prefs;
  BiliAccount account = BiliAccount.guest;
  final _changes = StreamController<BiliAccount>.broadcast();

  Stream<BiliAccount> get changes => _changes.stream;

  /// 音乐播放器取 B 站音频时，视频页可能还没打开过，登录信息要先读出来。
  Future<void> ensureLoaded() async {
    if (_prefs == null) await load();
  }

  Future<void> load() async {
    _prefs ??= await SharedPreferences.getInstance();
    account = BiliAccount(
      mid: _prefs!.getInt(_keyMid) ?? 0,
      name: _prefs!.getString(_keyName) ?? '',
      face: _prefs!.getString(_keyFace) ?? '',
      isLogin: (_prefs!.getString(_keyCookie) ?? '').isNotEmpty,
      vip: _prefs!.getBool(_keyVip) ?? false,
    );
    _changes.add(account);
  }

  String get cookieHeader => _prefs?.getString(_keyCookie) ?? '';

  String cookieValue(String key) {
    for (final part in cookieHeader.split(';')) {
      final trimmed = part.trim();
      final at = trimmed.indexOf('=');
      if (at <= 0) continue;
      if (trimmed.substring(0, at) == key) return trimmed.substring(at + 1);
    }
    return '';
  }

  String get csrf => cookieValue('bili_jct');

  /// 设备标识（buvid3/buvid4）。只随写操作发送：点赞、投币等接口缺少 buvid3 会被判为
  /// 「账号异常」，而把一个未激活的 buvid3 带到读接口上反而更容易触发风控。
  String get deviceCookie => _prefs?.getString(_keyDevice) ?? '';

  Future<void> saveDeviceCookie(String cookie) async {
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs!.setString(_keyDevice, cookie);
  }

  Future<void> saveAccount(BiliAccount next) async {
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs!.setInt(_keyMid, next.mid);
    await _prefs!.setString(_keyName, next.name);
    await _prefs!.setString(_keyFace, next.face);
    await _prefs!.setBool(_keyVip, next.vip);
    account = next;
    _changes.add(account);
  }

  /// 扫码成功后由 Set-Cookie 拼出来，或由用户手动粘贴。
  Future<void> mergeCookies(Map<String, String> cookies) async {
    _prefs ??= await SharedPreferences.getInstance();
    final merged = <String, String>{
      for (final part in cookieHeader.split(';'))
        if (part.trim().contains('='))
          part.trim().substring(0, part.trim().indexOf('=')): part
              .trim()
              .substring(part.trim().indexOf('=') + 1),
      ...cookies,
    };
    final header = merged.entries.map((e) => '${e.key}=${e.value}').join('; ');
    await _prefs!.setString(_keyCookie, header);
    account = BiliAccount(
      mid: int.tryParse(merged['DedeUserID'] ?? '') ?? account.mid,
      name: account.name,
      face: account.face,
      isLogin: header.isNotEmpty,
    );
    _changes.add(account);
  }

  Future<void> importCookie(String raw) async {
    _prefs ??= await SharedPreferences.getInstance();
    // 从开发者工具整行复制时常带着 "Cookie: " 前缀，不去掉会把它当成第一个键名的一部分
    final cleaned = raw
        .trim()
        .replaceFirst(RegExp(r'^cookie\s*:\s*', caseSensitive: false), '')
        .replaceAll('\n', ';')
        .split(';')
        .map((e) => e.trim())
        .where((e) => e.contains('='))
        .join('; ');
    await _prefs!.setString(_keyCookie, cleaned);
    account = BiliAccount(
      mid: int.tryParse(cookieValue('DedeUserID')) ?? 0,
      name: account.name,
      face: account.face,
      isLogin: cleaned.isNotEmpty,
    );
    _changes.add(account);
  }

  /// 新导入的 Cookie 不能用时，换回原来的登录。
  Future<void> restore(String cookie, BiliAccount previous) async {
    await importCookie(cookie);
    await saveAccount(previous);
  }

  Future<void> logout() async {
    _prefs ??= await SharedPreferences.getInstance();
    await _prefs!.remove(_keyCookie);
    await _prefs!.remove(_keyMid);
    await _prefs!.remove(_keyName);
    await _prefs!.remove(_keyFace);
    await _prefs!.remove(_keyVip);
    account = BiliAccount.guest;
    _changes.add(account);
  }
}

/// wbi 签名的固定置换表。
const _mixinKeyEncTab = <int>[
  46, 47, 18, 2, 53, 8, 23, 32, 15, 50, 10, 31, 58, 3, 45, 35, //
  27, 43, 5, 49, 33, 9, 42, 19, 29, 28, 14, 39, 12, 38, 41, 13,
  37, 48, 7, 16, 24, 55, 40, 61, 26, 17, 0, 1, 60, 51, 30, 4,
  22, 25, 54, 21, 56, 59, 6, 63, 57, 62, 11, 36, 20, 34, 44, 52,
];

class BiliClient {
  BiliClient({HttpClient? client, this.patience = const Duration(seconds: 20)})
    : _client = client ?? (HttpClient()..connectionTimeout = const Duration(seconds: 12));

  /// 连上以后多久没有动静就算了，否则页面会一直转圈。
  final Duration patience;

  final HttpClient _client;
  final BiliSession _session = BiliSession.instance;

  // 各组接口放在自己的文件里，共用这里的请求、签名和登录态
  BiliSession get session => _session;
  late final BiliReplyApi replies = BiliReplyApi(this);
  late final BiliPlayerApi player = BiliPlayerApi(this);
  late final BiliSpaceApi space = BiliSpaceApi(this);
  late final BiliMineApi mine = BiliMineApi(this);
  late final BiliSuggestApi suggest = BiliSuggestApi(this);
  late final BiliLiveApi live = BiliLiveApi(this);
  late final BiliFindApi find = BiliFindApi(this);

  String _mixinKey = '';
  String _followingOffset = '';
  DateTime _mixinFetched = DateTime.fromMillisecondsSinceEpoch(0);

  Map<String, String> get _baseHeaders => {
    'User-Agent': _userAgent,
    'Referer': 'https://www.bilibili.com/',
    'Origin': 'https://www.bilibili.com',
    'Accept': 'application/json, text/plain, */*',
    'Accept-Language': 'zh-CN,zh;q=0.9',
  };

  Map<String, String> get _cookieHeaders {
    final cookie = _session.cookieHeader;
    return cookie.isEmpty ? const {} : {'Cookie': cookie};
  }

  Future<void> refreshAccount() async {
    try {
      final nav = await getJson('https://api.bilibili.com/x/web-interface/nav', signed: false);
      final data = nav['data'];
      if (data is Map && data['isLogin'] != true && _session.cookieHeader.isNotEmpty) {
        // 服务端明确说未登录：本机保存的 Cookie 已失效。继续显示「已登录」只会让
        // 点赞、投币、发弹幕全部失败，所以如实退出。
        if ((nav['code'] as num?)?.toInt() == -101) await _session.logout();
        return;
      }
      if (data is Map) {
        await _session.saveAccount(
          BiliAccount(
            mid: (data['mid'] as num?)?.toInt() ?? 0,
            name: (data['uname'] as String?) ?? '',
            face: normalizeUrl((data['face'] as String?) ?? ''),
            isLogin: data['isLogin'] == true,
            vip: asInt(data['vipStatus']) == 1,
          ),
        );
      }
    } catch (_) {
      // 游客态拉 nav 失败不影响浏览
    }
  }

  Future<List<BiliVideo>> search(String keyword, {int page = 1, String order = 'totalrank', int duration = 0}) async {
    if (keyword.trim().isEmpty) return const [];
    final url =
        'https://api.bilibili.com/x/web-interface/wbi/search/type'
        '?search_type=video&keyword=${Uri.encodeQueryComponent(keyword)}'
        '&page=$page&order=$order${duration > 0 ? '&duration=$duration' : ''}';
    final body = await getJson(url, signed: true);
    final data = body['data'];
    if (data is! Map) throw const BiliException('搜索无结果');
    final result = data['result'];
    if (result is! List) {
      // 被风控时返回 code 0 + v_voucher、没有 result，不能当成「没有找到视频」
      if (data['v_voucher'] != null) throw const BiliException('搜索被 B 站风控拦截，请稍后重试', -352);
      return const [];
    }
    return result
        .whereType<Map>()
        .map(_videoFromSearch)
        .where((v) => v.bvid.isNotEmpty)
        .toList(growable: false);
  }

  Future<List<BiliVideo>> popular({int page = 1}) async {
    final uri = Uri.parse('https://api.bilibili.com/x/web-interface/popular?ps=20&pn=$page');
    final body = await getJson(uri.toString(), signed: false);
    final list = body['data']?['list'];
    if (list is! List) return const [];
    return list.whereType<Map>().map(_videoFromSearch).toList(growable: false);
  }

  Future<BiliDetail> detail(String bvid) async {
    final body = await getJson(
      'https://api.bilibili.com/x/web-interface/wbi/view?bvid=$bvid',
      signed: true,
    );
    final data = body['data'];
    if (data is! Map) throw const BiliException('视频信息获取失败');
    return parseDetail(data, bvid);
  }

  /// UP 主的粉丝数和投稿数，不登录也能取到。
  Future<BiliUpCard> upCard(int mid) async {
    final body = await getJson('https://api.bilibili.com/x/web-interface/card?mid=$mid', signed: false);
    return parseUpCard(body);
  }

  Future<List<BiliVideo>> related(String bvid) async {
    final body = await getJson(
      'https://api.bilibili.com/x/web-interface/archive/related?bvid=$bvid',
      signed: false,
    );
    final list = body['data'];
    if (list is! List) return const [];
    return list.whereType<Map>().map(_videoFromSearch).toList(growable: false);
  }

  Future<BiliPlaySource> playUrl(String bvid, int cid, {int qn = 80}) => resolvePlaySource(
    (fnval) => getJson(
      'https://api.bilibili.com/x/player/wbi/playurl'
      '?bvid=$bvid&cid=$cid&qn=$qn&fnval=$fnval&fnver=0&fourk=1',
      signed: true,
    ),
    qn: qn,
  );

  Future<List<BiliDanmaku>> danmaku(int cid, int aid, {int segment = 1}) async {
    final uri = Uri.parse(
      'https://api.bilibili.com/x/v2/dm/web/seg.so'
      '?type=1&oid=$cid&pid=$aid&segment_index=$segment',
    );
    final bytes = await _getBytes(uri.toString());
    return parseDanmaku(bytes);
  }

  /// 6 分钟一段，整片最多拉 60 段。
  Future<List<BiliDanmaku>> allDanmaku(int cid, int aid, int durationSec) async {
    final segments = ((durationSec + 359) ~/ 360).clamp(1, 60);
    final out = <BiliDanmaku>[];
    for (var i = 1; i <= segments; i++) {
      try {
        out.addAll(await danmaku(cid, aid, segment: i));
      } catch (_) {
        // 单段失败忽略，别让整片弹幕都消失
      }
    }
    out.sort((a, b) => a.progressMs.compareTo(b.progressMs));
    return out;
  }

  Future<BiliQrTicket> qrGenerate() async {
    final body = await getJson(
      'https://passport.bilibili.com/x/passport-login/web/qrcode/generate',
      signed: false,
    );
    final data = body['data'];
    if (data is! Map) throw const BiliException('二维码生成失败');
    return BiliQrTicket(
      (data['qrcode_key'] as String?) ?? '',
      (data['url'] as String?) ?? '',
    );
  }

  Future<BiliQrPoll> qrPoll(String key) async {
    final uri = Uri.parse(
      'https://passport.bilibili.com/x/passport-login/web/qrcode/poll'
      '?qrcode_key=$key&source=main-fe-header',
    );
    final response = await _send(uri, signed: false);
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final data = body['data'] as Map?;
    final code = (data?['code'] as num?)?.toInt() ?? -1;
    switch (code) {
      case 0:
        final cookies = <String, String>{};
        for (final cookie in response.cookies) {
          cookies[cookie.name] = cookie.value;
        }
        if (cookies.isNotEmpty) {
          await _session.mergeCookies(cookies);
          await refreshAccount();
        }
        return const BiliQrPoll(BiliQrState.success);
      case 86101:
        return const BiliQrPoll(BiliQrState.waiting, message: '等待扫码');
      case 86090:
        return const BiliQrPoll(BiliQrState.scanned, message: '已扫码，请在手机上确认');
      case 86038:
        return const BiliQrPoll(BiliQrState.expired, message: '二维码已失效');
      default:
        return BiliQrPoll(BiliQrState.expired, message: '登录失败（$code）');
    }
  }

  /// 当前账号是否已点赞/投币/收藏该视频；未登录时返回全空状态。
  Future<BiliRelation> relation(int aid) async {
    if (!_session.account.isLogin) return BiliRelation.none;
    final body = await getJson('https://api.bilibili.com/x/web-interface/archive/relation?aid=$aid', signed: false);
    final data = body['data'];
    if (data is! Map) return BiliRelation.none;
    return BiliRelation(
      liked: data['like'] == true,
      coins: (data['coin'] as num?)?.toInt() ?? 0,
      favorited: data['favorite'] == true,
    );
  }

  /// 点赞 / 取消点赞（取消是 like=2）。「已经赞过」「本来就没赞」按成功处理。
  Future<void> like(int aid, {required bool liked}) => postAction(
        'https://api.bilibili.com/x/web-interface/archive/like',
        {'aid': '$aid', 'like': liked ? '1' : '2'},
        alsoOk: liked ? const {65006} : const {65004},
      );

  Future<void> coin(int aid, int count) => postAction(
        'https://api.bilibili.com/x/web-interface/coin/add',
        {'aid': '$aid', 'multiply': '$count', 'select_like': '0'},
      );

  /// 一键三连：点赞、投 2 个币（不够就少投）、收藏到默认收藏夹。
  Future<BiliTriple> triple(int aid) async {
    final data = await postAction('https://api.bilibili.com/x/web-interface/archive/like/triple', {'aid': '$aid'});
    return (
      liked: data['like'] == true,
      coins: data['coin'] == true ? (data['multiply'] as num?)?.toInt() ?? 0 : 0,
      favorited: data['fav'] == true,
    );
  }

  /// 收藏 / 取消收藏。接口要的是真实的收藏夹 id：收藏时放进默认收藏夹，
  /// 取消时从所有包含该视频的收藏夹里移除。
  Future<void> favorite(int aid, {required bool fav}) async {
    _requireCsrf();
    var mid = int.tryParse(_session.cookieValue('DedeUserID')) ?? _session.account.mid;
    if (mid <= 0) {
      await refreshAccount();
      mid = _session.account.mid;
    }
    if (mid <= 0) throw const BiliException('请先登录 B 站账号', -101);
    final body = await getJson(
      'https://api.bilibili.com/x/v3/fav/folder/created/list-all?up_mid=$mid&rid=$aid&type=2',
      signed: false,
    );
    if ((body['code'] as num?)?.toInt() == -101) throw const BiliException('请先登录 B 站账号', -101);
    final list = body['data'] is Map ? (body['data'] as Map)['list'] : null;
    final folders = list is List ? list.whereType<Map>().toList() : const <Map>[];
    final ids = <int>[];
    if (fav) {
      // attr 第 1 位为 0 表示「默认收藏夹」
      final target = folders.where((f) => (((f['attr'] as num?)?.toInt() ?? 0) >> 1) & 1 == 0).firstOrNull ??
          folders.firstOrNull;
      final id = (target?['id'] as num?)?.toInt() ?? 0;
      if (id > 0) ids.add(id);
    } else {
      for (final folder in folders) {
        final id = (folder['id'] as num?)?.toInt() ?? 0;
        if (id > 0 && folder['fav_state'] == 1) ids.add(id);
      }
    }
    if (ids.isEmpty) {
      if (!fav) return;
      throw const BiliException('没有可用的收藏夹，请先在 B 站创建一个', -404);
    }
    await postAction('https://api.bilibili.com/x/v3/fav/resource/deal', {
      'rid': '$aid',
      'type': '2',
      if (fav) 'add_media_ids': ids.join(',') else 'del_media_ids': ids.join(','),
      'platform': 'web',
    });
  }

  Future<bool> isFollowing(int mid) async {
    if (mid == 0) return false;
    try {
      final body = await getJson('https://api.bilibili.com/x/relation?fid=$mid', signed: false);
      final data = body['data'] as Map?;
      final attribute = (data?['attribute'] as num?)?.toInt() ?? 0;
      return attribute == 2 || attribute == 6;
    } catch (_) {
      return false;
    }
  }

  Future<void> follow(int mid, {required bool follow}) => postAction(
        'https://api.bilibili.com/x/relation/modify',
        {'fid': '$mid', 'act': follow ? '1' : '2', 're_src': '11'},
      );

  Future<List<String>> hotSearchWords() async {
    try {
      final body = await getJson('https://api.bilibili.com/x/web-interface/search/square?limit=10', signed: false);
      final data = body['data'] as Map?;
      final trending = data?['trending'] as Map?;
      final list = trending?['list'];
      if (list is! List) return const [];
      return list.whereType<Map>().map((e) => (e['show_name'] as String?) ?? (e['keyword'] as String?) ?? '').where((e) => e.isNotEmpty).toList();
    } catch (_) {
      return const [];
    }
  }

  /// 关注动态：只保留视频投稿。
  Future<List<BiliVideo>> followingVideos({int page = 1}) async {
    // 这个接口按上一页返回的 offset 翻页，只传 page 的话每页都是同一批内容
    if (page <= 1) _followingOffset = '';
    final offset = _followingOffset.isEmpty ? '' : '&offset=${Uri.encodeQueryComponent(_followingOffset)}';
    final body = await getJson(
      'https://api.bilibili.com/x/polymer/web-dynamic/v1/feed/all?type=video&page=$page$offset',
      signed: false,
    );
    if ((body['code'] as num?)?.toInt() == -101) throw const BiliException('登录后可查看关注动态', -101);
    final data = body['data'] as Map?;
    _followingOffset = '${data?['offset'] ?? ''}';
    final items = data?['items'];
    if (items is! List) return const [];
    if (data?['has_more'] == false && page > 1 && items.isEmpty) return const [];
    final out = <BiliVideo>[];
    for (final item in items.whereType<Map>()) {
      final modules = item['modules'] as Map?;
      final major = modules?['module_dynamic']?['major'] as Map?;
      final archive = major?['archive'] as Map?;
      if (archive == null) continue;
      out.add(BiliVideo(
        bvid: (archive['bvid'] as String?) ?? '',
        // 动态接口里的 aid 是字符串，直接当 num 用会在每一条上抛类型错误
        aid: int.tryParse('${archive['aid']}') ?? 0,
        title: (archive['title'] as String?) ?? '',
        cover: normalizeUrl((archive['cover'] as String?) ?? ''),
        upName: ((modules?['module_author'] as Map?)?['name'] as String?) ?? '',
        upFace: normalizeUrl((((modules?['module_author'] as Map?)?['face'] as String?) ?? '')),
        upMid: ((modules?['module_author'] as Map?)?['mid'] as num?)?.toInt() ?? 0,
        durationSec: parseDuration(((archive['duration_text'] as String?) ?? '')),
        views: 0,
        danmakuCount: 0,
        pubdate: (archive['pubdate'] as num?)?.toInt() ?? 0,
      ));
    }
    return out;
  }

  /// 写接口必带的 csrf（bili_jct）。只导入了 SESSDATA 的登录态能看不能互动，要单独说清楚。
  String _requireCsrf() {
    final csrf = _session.csrf;
    if (csrf.isNotEmpty) return csrf;
    if (_session.cookieHeader.isNotEmpty) {
      throw const BiliException('当前登录信息缺少 bili_jct，无法进行互动。请改用扫码登录，或重新导入完整 Cookie', BiliException.noCsrf);
    }
    throw const BiliException('请先登录 B 站账号', -101);
  }

  /// 写操作：失败时抛出带服务端 code/message 的 [BiliException]，由界面如实展示，
  /// 而不是把限流、参数错误、网络错误一律说成「请先登录」。
  ///
  /// 返回响应里的 `data`（没有就是空表）。
  Future<Map<String, dynamic>> postAction(String url, Map<String, String> data, {Set<int> alsoOk = const {}}) async =>
      _dataOf(await _post(Uri.parse(url), form: {...data, 'csrf': _requireCsrf()}, alsoOk: alsoOk));

  /// 有的接口把结果写在 message 里（直播弹幕被拦下来时）。
  Future<String> postForMessage(String url, Map<String, String> data) async {
    final body = await _post(Uri.parse(url), form: {...data, 'csrf': _requireCsrf()});
    return asText(body['message']).isEmpty ? asText(body['msg']) : asText(body['message']);
  }

  /// 正文是 JSON 的写操作，csrf 放在地址里。
  Future<Map<String, dynamic>> postJson(String url, Map<String, Object?> data) async => _dataOf(
    await _post(Uri.parse(url).replace(queryParameters: {'csrf': _requireCsrf()}), json: jsonEncode(data)),
  );

  static Map<String, dynamic> _dataOf(Map<Object?, Object?> body) {
    final result = body['data'];
    return result is Map ? Map<String, dynamic>.from(result) : const {};
  }

  Future<Map<Object?, Object?>> _post(
    Uri uri, {
    Map<String, String>? form,
    String? json,
    Set<int> alsoOk = const {},
  }) async {
    await _ensureDeviceCookie();
    final response = await _send(uri, signed: false, method: 'POST', form: form, json: json, withDevice: true);
    return _accept(response, alsoOk);
  }

  /// 带一个文件的写操作；[cancel] 能中途断开。
  Future<Map<String, dynamic>> postFile(
    String url,
    Map<String, String> data, {
    required BiliFile file,
    BiliCancel? cancel,
  }) async {
    final csrf = _requireCsrf();
    await _ensureDeviceCookie();
    final response = await _send(
      Uri.parse(url),
      signed: false,
      method: 'POST',
      form: {...data, 'csrf': csrf},
      file: file,
      cancel: cancel,
      withDevice: true,
    );
    return _dataOf(_accept(response, const {}));
  }

  /// 给地址加上签名；签名拿不到时原样返回，服务器要是不收会说明原因。
  Future<String> signUrl(String url) async => (await _signed(Uri.parse(url))).toString();

  /// 业务码不对时抛 [BiliException]，对的时候返回整个响应。
  static Map<Object?, Object?> _accept(_BiliResponse response, Set<int> alsoOk) {
    Object? decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      decoded = null;
    }
    if (decoded is! Map) throw const BiliException('B 站返回了无法识别的内容');
    final code = (decoded['code'] as num?)?.toInt() ?? -1;
    if (code == 0 || alsoOk.contains(code)) return decoded;
    final message = (decoded['message'] as String?) ?? '';
    throw BiliException(message.isEmpty ? '操作失败（$code）' : message, code);
  }

  /// 写操作前确保有 buvid3；拿不到也不拦着，让服务端自己决定。
  Future<void> _ensureDeviceCookie() async {
    if (_session.cookieValue('buvid3').isNotEmpty || _session.deviceCookie.isNotEmpty) return;
    try {
      final body = await getJson('https://api.bilibili.com/x/frontend/finger/spi', signed: false);
      final data = body['data'];
      if (data is! Map) return;
      final b3 = (data['b_3'] as String?) ?? '';
      final b4 = (data['b_4'] as String?) ?? '';
      if (b3.isNotEmpty) {
        await _session.saveDeviceCookie(b4.isNotEmpty ? 'buvid3=$b3; buvid4=$b4' : 'buvid3=$b3');
      }
    } catch (_) {
      // 设备标识只是降低被风控的概率，取不到不影响请求本身
    }
  }

  // ==================== 内部 ====================

  BiliVideo _videoFromSearch(Map raw) {
    final aid = (raw['aid'] as num?)?.toInt() ??
        (raw['id'] as num?)?.toInt() ??
        0;
    final duration = raw['duration'];
    return BiliVideo(
      bvid: (raw['bvid'] as String?) ?? '',
      aid: aid,
      title: cleanTitle((raw['title'] as String?) ?? ''),
      cover: normalizeUrl((raw['pic'] as String?) ?? ''),
      upName: (raw['author'] as String?) ?? (raw['owner']?['name'] as String?) ?? '',
      upFace: normalizeUrl((raw['upic'] as String?) ?? (raw['owner']?['face'] as String?) ?? ''),
      upMid: (raw['mid'] as num?)?.toInt() ?? (raw['owner']?['mid'] as num?)?.toInt() ?? 0,
      durationSec: duration is num ? duration.toInt() : parseDuration(duration?.toString() ?? ''),
      // 搜索结果用 play / video_review，热门与相关推荐用 stat.view / stat.danmaku
      views: (raw['play'] as num?)?.toInt() ?? (raw['stat']?['view'] as num?)?.toInt() ?? 0,
      danmakuCount: (raw['video_review'] as num?)?.toInt() ?? (raw['stat']?['danmaku'] as num?)?.toInt() ?? 0,
      pubdate: (raw['pubdate'] as num?)?.toInt() ?? 0,
    );
  }

  /// GET 一个 JSON 接口。业务码非 0 时抛 [BiliException]；-101（未登录）原样返回，由调用方决定怎么说。
  /// [withLogin] 为假时不带登录信息，给文件服务器上的公开内容用。
  Future<Map<String, dynamic>> getJson(String url, {bool signed = false, bool withLogin = true}) async {
    final uri = Uri.parse(url);
    final finalUri = signed ? await _signed(uri) : uri;
    final response = await _send(finalUri, signed: false, withLogin: withLogin);
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    final code = (body['code'] as num?)?.toInt() ?? 0;
    if (code != 0 && code != -101) {
      throw BiliException((body['message'] as String?) ?? '请求失败（$code）', code);
    }
    return body;
  }

  Future<List<int>> _getBytes(String url) async {
    final response = await _send(Uri.parse(url), signed: false, binary: true);
    return response.bytes;
  }

  static BiliException get _tooSlow => BiliException(tr('B 站没有及时响应，请稍后再试'));

  Future<_BiliResponse> _send(
    Uri uri, {
    required bool signed,
    String method = 'GET',
    Map<String, String>? form,
    String? json,
    bool binary = false,
    bool withDevice = false,
    bool withLogin = true,
    BiliFile? file,
    BiliCancel? cancel,
  }) async {
    final request = await _client.openUrl(method, uri).timeout(patience, onTimeout: () => throw _tooSlow);
    cancel?.attach(request.abort);
    request.followRedirects = false;
    _baseHeaders.forEach(request.headers.set);
    if (withLogin) _cookieHeaders.forEach(request.headers.set);
    final device = _session.deviceCookie;
    if (withDevice && device.isNotEmpty && _session.cookieValue('buvid3').isEmpty) {
      final login = _session.cookieHeader;
      request.headers.set('Cookie', login.isEmpty ? device : '$login; $device');
    }
    if (file != null) {
      final (type, body) = file.encode(form ?? const {});
      request.headers.contentType = type;
      request.contentLength = body.length;
      request.add(body);
    } else if (form != null) {
      final payload = form.entries
          .map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
          .join('&');
      request.headers.contentType = ContentType('application', 'x-www-form-urlencoded');
      request.write(payload);
    } else if (json != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(json));
    }
    // 大图在慢的网络上要传很久
    final wait = file == null ? patience : patience * 6;
    final response = await request.close().timeout(wait, onTimeout: () {
      request.abort();
      throw _tooSlow;
    });
    final bytes = <int>[];
    final body = response.timeout(patience, onTimeout: (sink) => sink
      ..addError(_tooSlow)
      ..close());
    await for (final chunk in body) {
      bytes.addAll(chunk);
      if (bytes.length > 8 * 1024 * 1024) throw const BiliException('响应过大');
    }
    if (response.statusCode != 200 && !binary) {
      throw BiliException('HTTP ${response.statusCode}', response.statusCode == 412 ? -412 : -1);
    }
    return _BiliResponse(
      body: binary ? '' : utf8.decode(bytes, allowMalformed: true),
      bytes: bytes,
      cookies: response.cookies,
    );
  }

  Future<Uri> _signed(Uri uri) async {
    final key = await _ensureMixinKey();
    if (key.isEmpty) return uri;
    final params = <String, String>{
      for (final entry in uri.queryParameters.entries) entry.key: entry.value,
    };
    params['wts'] = (DateTime.now().millisecondsSinceEpoch ~/ 1000).toString();
    final query = wbiQuery(params);
    final rid = md5.convert(utf8.encode('$query$key')).toString();
    return uri.replace(query: '$query&w_rid=$rid');
  }

  Future<String> _ensureMixinKey() async {
    if (_mixinKey.isNotEmpty &&
        DateTime.now().difference(_mixinFetched) < const Duration(hours: 6)) {
      return _mixinKey;
    }
    try {
      final body = await getJson('https://api.bilibili.com/x/web-interface/nav', signed: false);
      final wbi = body['data']?['wbi_img'];
      if (wbi is! Map) return _mixinKey;
      final img = keyFromUrl((wbi['img_url'] as String?) ?? '');
      final sub = keyFromUrl((wbi['sub_url'] as String?) ?? '');
      final raw = '$img$sub';
      if (raw.length < 64) return _mixinKey;
      final buffer = StringBuffer();
      for (var i = 0; i < 32; i++) {
        buffer.write(raw[_mixinKeyEncTab[i]]);
      }
      _mixinKey = buffer.toString();
      _mixinFetched = DateTime.now();
      return _mixinKey;
    } catch (_) {
      return _mixinKey;
    }
  }
}

/// 随表单一起传的文件。
class BiliFile {
  const BiliFile({required this.field, required this.name, required this.mime, required this.bytes});

  final String field;
  final String name;
  final String mime;
  final List<int> bytes;

  (ContentType, List<int>) encode(Map<String, String> fields) {
    final boundary = '----NekoPlayer${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';
    final head = StringBuffer();
    for (final entry in fields.entries) {
      head.write('--$boundary\r\nContent-Disposition: form-data; name="${entry.key}"\r\n\r\n${entry.value}\r\n');
    }
    head.write('--$boundary\r\nContent-Disposition: form-data; name="$field"; filename="$name"\r\nContent-Type: $mime\r\n\r\n');
    return (
      ContentType('multipart', 'form-data', parameters: {'boundary': boundary}),
      [...utf8.encode('$head'), ...bytes, ...utf8.encode('\r\n--$boundary--\r\n')],
    );
  }
}

/// 取消正在进行的上传。
class BiliCancel {
  bool _cancelled = false;
  void Function()? _abort;

  bool get cancelled => _cancelled;

  void attach(void Function() abort) {
    _abort = abort;
    if (_cancelled) abort();
  }

  void cancel() {
    _cancelled = true;
    _abort?.call();
  }
}

class _BiliResponse {
  const _BiliResponse({required this.body, required this.bytes, required this.cookies});
  final String body;
  final List<int> bytes;
  final List<Cookie> cookies;
}

/// wbi 签名用的 query：键名升序，值按 RFC 3986 编码（空格是 %20 而不是 +），
/// 并去掉 `!'()*`。编码不一致时服务端算出的 w_rid 对不上，搜索会被当成风控请求。
String wbiQuery(Map<String, String> params) {
  final strip = RegExp(r"[!'()*]");
  final sorted = params.keys.toList()..sort();
  return sorted.map((k) => '${Uri.encodeComponent(k)}=${Uri.encodeComponent(params[k]!.replaceAll(strip, ''))}').join('&');
}

// ==================== 取流（DASH / durl） ====================

/// DASH 取流参数：16(DASH) | 64(HDR) | 128(4K) | 256(杜比音频) | 512(杜比视界) | 1024(8K) | 2048(AV1)。
const biliDashFnval = 4048;

/// 不支持 DASH 时的旧参数：mp4 单文件（最高只给 720P/1080P）。
const biliDurlFnval = 1;

/// 不提供的档位：125=HDR、126=杜比视界、127=8K（需要专门的解码和显示链路）。安卓端同一套规则。
const biliExcludedQualities = {125, 126, 127};

/// 同一档清晰度内的编码优先级：AVC 兼容性最好（几乎所有显卡都能硬解），其次 HEVC，最后 AV1。
int _codecRank(int codecId) => switch (codecId) {
  7 => 0,
  12 => 1,
  13 => 2,
  _ => 3,
};

/// 取流：先要 DASH；响应里没有 `dash`（或过滤后没有视频流）时，用 `fnval=1` 再请求一次走 durl。
///
/// [fetch] 按给定的 fnval 请求 playurl 并返回整个响应体（测试里换成假数据）。
Future<BiliPlaySource> resolvePlaySource(
  Future<Map<String, dynamic>> Function(int fnval) fetch, {
  required int qn,
}) async {
  final body = await fetch(biliDashFnval);
  final data = body['data'];
  if (data is Map) {
    final dash = parseDashPlaySource(data, qn: qn);
    if (dash != null) return dash;
  }
  // 少数视频（老视频、部分付费或试看内容）不给 DASH，按旧方式要 mp4 单文件
  final legacy = await fetch(biliDurlFnval);
  final legacyData = legacy['data'];
  if (legacyData is! Map) throw const BiliException('取播放地址失败（可能需要登录或视频受限）');
  return parseDurlPlaySource(legacyData, qn: qn);
}

/// 按 qn 分组，每组按编码优先级 AVC > HEVC > AV1 只留一路，去掉 125/126/127；结果按 qn 从高到低。
List<BiliDashStream> pickDashVideos(Iterable<BiliDashStream> videos) {
  final best = <int, BiliDashStream>{};
  for (final video in videos) {
    if (video.id <= 0 || biliExcludedQualities.contains(video.id)) continue;
    final current = best[video.id];
    if (current == null || _codecRank(video.codecId) < _codecRank(current.codecId)) {
      best[video.id] = video;
    }
  }
  return best.values.toList()..sort((a, b) => b.id.compareTo(a.id));
}

/// 目标清晰度：有请求的档位就用它；否则用不超过请求档位的最高档；再没有就用最低档。
int? pickTargetQuality(Iterable<int> available, int requested) {
  final list = available.toList();
  if (list.isEmpty) return null;
  if (list.contains(requested)) return requested;
  final lower = list.where((qn) => qn <= requested).toList();
  if (lower.isNotEmpty) return lower.reduce((a, b) => a > b ? a : b);
  return list.reduce((a, b) => a < b ? a : b);
}

/// 音频取 bandwidth 最高的一路（不看 `dash.dolby` / `dash.flac`）。
BiliDashStream? pickDashAudio(Iterable<BiliDashStream> audios) {
  BiliDashStream? best;
  for (final audio in audios) {
    if (best == null || audio.bandwidth > best.bandwidth) best = audio;
  }
  return best;
}

/// `accept_quality` 与 `accept_description` 按下标对应成 qn → 名称；对不上的下标跳过。
Map<int, String> acceptLabelMap(Map data) {
  final qualities = data['accept_quality'];
  final labels = data['accept_description'];
  if (qualities is! List || labels is! List) return const {};
  return {
    for (var i = 0; i < qualities.length && i < labels.length; i++)
      if (asInt(qualities[i]) > 0 && '${labels[i]}'.isNotEmpty) asInt(qualities[i]): '${labels[i]}',
  };
}

List<BiliDashStream> _dashStreams(Object? raw) => raw is List
    ? raw.map(BiliDashStream.fromJson).whereType<BiliDashStream>().toList(growable: false)
    : const [];

/// 解析 `data.dash`。没有 dash 或过滤后没有视频流时返回 null（调用方回退 durl）。
///
/// 清晰度菜单只列 `dash.video` 里真正有流的档位（从高到低）。
BiliPlaySource? parseDashPlaySource(Map data, {required int qn}) {
  final dash = data['dash'];
  if (dash is! Map) return null;
  final videos = pickDashVideos(_dashStreams(dash['video']));
  if (videos.isEmpty) return null;
  final qualities = [for (final video in videos) video.id];
  final target = pickTargetQuality(qualities, qn)!;
  final video = videos.firstWhere((item) => item.id == target);
  final audios = _dashStreams(dash['audio']);
  final audio = pickDashAudio(audios);
  final flac = dash['flac'] is Map ? BiliDashStream.fromJson((dash['flac'] as Map)['audio']) : null;
  final labels = acceptLabelMap(data);
  return BiliPlaySource(
    url: video.url,
    backupUrls: video.backupUrls,
    audioUrl: audio?.url ?? '',
    audioBackupUrls: audio?.backupUrls ?? const [],
    quality: target,
    label: qualityLabel(target),
    acceptQuality: qualities,
    acceptLabels: [for (final item in qualities) labels[item] ?? qualityLabel(item)],
    dash: true,
    codecId: video.codecId,
    audioId: audio?.id ?? 0,
    audioStreams: [?flac, ...audios],
  );
}

/// 解析旧的 `data.durl`（mp4 单文件，音视频在一起）。没有地址时抛出 [BiliException]。
BiliPlaySource parseDurlPlaySource(Map data, {required int qn}) {
  final durl = data['durl'];
  final first = durl is List && durl.isNotEmpty && durl.first is Map ? durl.first as Map : const {};
  final urls = distinctUrls([
    if (first['url'] is String) normalizeUrl(first['url'] as String),
    for (final key in const ['backup_url', 'backupUrl'])
      if (first[key] is List)
        for (final item in first[key] as List)
          if (item is String) normalizeUrl(item),
  ]);
  if (urls.isEmpty) throw const BiliException('该视频暂无可用直链');
  final quality = data['quality'] is num ? asInt(data['quality']) : qn;
  final labels = acceptLabelMap(data);
  final accepts = [
    if (data['accept_quality'] is List)
      for (final item in data['accept_quality'] as List)
        if (asInt(item) > 0 && !biliExcludedQualities.contains(asInt(item))) asInt(item),
  ];
  return BiliPlaySource(
    url: urls.first,
    backupUrls: urls.skip(1).toList(growable: false),
    quality: quality,
    label: qualityLabel(quality),
    acceptQuality: accepts,
    acceptLabels: [for (final item in accepts) labels[item] ?? qualityLabel(item)],
  );
}

/// 解析 `x/web-interface/wbi/view` 的 data。
BiliDetail parseDetail(Map data, String bvid) {
  final owner = data['owner'] as Map?;
  final stat = data['stat'] as Map?;
  final video = BiliVideo(
    bvid: (data['bvid'] as String?) ?? bvid,
    aid: (data['aid'] as num?)?.toInt() ?? 0,
    title: cleanTitle((data['title'] as String?) ?? ''),
    cover: normalizeUrl((data['pic'] as String?) ?? ''),
    upName: (owner?['name'] as String?) ?? '',
    upFace: normalizeUrl((owner?['face'] as String?) ?? ''),
    upMid: (owner?['mid'] as num?)?.toInt() ?? 0,
    durationSec: (data['duration'] as num?)?.toInt() ?? 0,
    views: (stat?['view'] as num?)?.toInt() ?? 0,
    danmakuCount: (stat?['danmaku'] as num?)?.toInt() ?? 0,
    pubdate: (data['pubdate'] as num?)?.toInt() ?? 0,
  );
  return BiliDetail(
    video: video,
    cid: (data['cid'] as num?)?.toInt() ?? 0,
    desc: (data['desc'] as String?) ?? '',
    tname: (data['tname'] as String?) ?? '',
    ownerMid: (owner?['mid'] as num?)?.toInt() ?? 0,
    ownerFace: normalizeUrl((owner?['face'] as String?) ?? ''),
    views: (stat?['view'] as num?)?.toInt() ?? 0,
    danmakuCount: (stat?['danmaku'] as num?)?.toInt() ?? 0,
    replyCount: (stat?['reply'] as num?)?.toInt() ?? 0,
    likeCount: (stat?['like'] as num?)?.toInt() ?? 0,
    coinCount: (stat?['coin'] as num?)?.toInt() ?? 0,
    favCount: (stat?['favorite'] as num?)?.toInt() ?? 0,
    shareCount: (stat?['share'] as num?)?.toInt() ?? 0,
    reprint: (data['copyright'] as num?)?.toInt() == 2,
    noReprint: ((data['rights'] as Map?)?['no_reprint'] as num?)?.toInt() == 1,
    pages: parseParts(data['pages']),
    season: parseSeason(data['ugc_season']),
    interactive: ((data['rights'] as Map?)?['is_stein_gate'] as num?)?.toInt() == 1,
  );
}

/// 去掉空串和重复项。`mcdn` 是别的用户分享带宽的节点，常常连不上，排到最后；其余保持原顺序。
List<String> distinctUrls(Iterable<String> urls) {
  final seen = <String>{};
  final steady = <String>[], shared = <String>[];
  for (final url in urls) {
    if (url.isEmpty || !seen.add(url)) continue;
    ((Uri.tryParse(url)?.host ?? '').contains('.mcdn.bilivideo.') ? shared : steady).add(url);
  }
  return [...steady, ...shared];
}

/// 接口里的数字有时是字符串，缺失时当 0。
int asInt(Object? value) => switch (value) {
  num() => value.toInt(),
  String() => int.tryParse(value.trim()) ?? 0,
  _ => 0,
};

String asText(Object? value) => value is String ? value : '';

String keyFromUrl(String url) {
  final file = url.split('/').last;
  final dot = file.indexOf('.');
  return dot < 0 ? file : file.substring(0, dot);
}

String normalizeUrl(String raw) {
  if (raw.isEmpty) return raw;
  if (raw.startsWith('//')) return 'https:$raw';
  // 图片和封面有时给的是 http 地址，同一个地址换成 https 一样能取
  if (raw.startsWith('http://') && raw.contains('.hdslb.com/')) return raw.replaceFirst('http://', 'https://');
  return raw;
}

/// 搜索结果的标题里带 `<em class="keyword">` 高亮标签，去掉。
String cleanTitle(String raw) => raw
    .replaceAll(RegExp(r'<[^>]+>'), '')
    .replaceAll('&amp;', '&')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>');

/// 名片接口的返回值；缺字段时当作取不到，由调用方决定不显示，而不是显示成 0。
BiliUpCard parseUpCard(Map<String, dynamic> body) {
  final data = body['data'];
  final follower = data is Map ? data['follower'] : null;
  final archives = data is Map ? data['archive_count'] : null;
  if (follower is! num || archives is! num) throw const BiliException('UP 主信息获取失败');
  return BiliUpCard(follower: follower.toInt(), archiveCount: archives.toInt());
}

int parseDuration(String raw) {
  if (raw.isEmpty) return 0;
  final parts = raw.split(':').map((e) => int.tryParse(e.trim()) ?? 0).toList();
  return switch (parts.length) {
    3 => parts[0] * 3600 + parts[1] * 60 + parts[2],
    2 => parts[0] * 60 + parts[1],
    1 => parts[0],
    _ => 0,
  };
}

String formatDuration(int seconds) {
  if (seconds <= 0) return '00:00';
  final h = seconds ~/ 3600;
  final m = (seconds % 3600) ~/ 60;
  final s = seconds % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}

/// 发布时间（秒级时间戳，按本机时区）。[full] 为 false 时只要日期，今年的省略年份。
String formatPubdate(int seconds, {bool full = true, DateTime? now}) {
  if (seconds <= 0) return '';
  final time = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  String two(int v) => v.toString().padLeft(2, '0');
  final day = '${two(time.month)}-${two(time.day)}';
  if (!full) return time.year == (now ?? DateTime.now()).year ? day : '${time.year}-$day';
  return '${time.year}-$day ${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
}

String qualityLabel(int qn) => switch (qn) {
  127 => '8K',
  126 => '杜比视界',
  125 => 'HDR',
  120 => '4K',
  116 => '1080P60',
  112 => '1080P+',
  80 => '1080P',
  74 => '720P60',
  64 => '720P',
  32 => '480P',
  16 => '360P',
  _ => '${qn}P',
};

String formatCount(int value) {
  if (value >= 100000000) return '${(value / 100000000).toStringAsFixed(1)}亿';
  if (value >= 10000) return '${(value / 10000).toStringAsFixed(1)}万';
  return '$value';
}

// ==================== 弹幕 protobuf 解码 ====================

List<BiliDanmaku> parseDanmaku(List<int> bytes) {
  final out = <BiliDanmaku>[];
  final reader = _ProtoReader(bytes);
  while (!reader.done) {
    final tag = reader.varint();
    final field = tag >> 3;
    final wire = tag & 7;
    if (field == 1 && wire == 2) {
      final parsed = _parseDanmakuElem(reader.lengthDelimited());
      if (parsed != null && parsed.content.isNotEmpty) out.add(parsed);
    } else {
      reader.skip(wire);
    }
  }
  return out;
}

BiliDanmaku? _parseDanmakuElem(List<int> bytes) {
  var progress = 0;
  var mode = 1;
  var fontSize = 25;
  var color = 0xFFFFFF;
  var weight = 1;
  var content = '';
  var colorful = 0;
  final reader = _ProtoReader(bytes);
  while (!reader.done) {
    final tag = reader.varint();
    final field = tag >> 3;
    final wire = tag & 7;
    switch (field) {
      case 2:
        progress = reader.varint();
      case 3:
        mode = reader.varint();
      case 4:
        fontSize = reader.varint();
      case 5:
        color = reader.varint();
      case 7:
        content = utf8.decode(reader.lengthDelimited(), allowMalformed: true);
      case 9:
        weight = reader.varint();
      case 24 when wire == 0:
        colorful = reader.varint();
      default:
        reader.skip(wire);
    }
  }
  if (mode == 8 || mode == 9) return null; // 代码弹幕是一段程序，不支持
  return BiliDanmaku(
    progressMs: progress,
    mode: mode,
    fontSize: fontSize,
    color: color,
    content: content,
    weight: weight,
    gradient: colorful == 60001,
  );
}

class _ProtoReader {
  _ProtoReader(this.bytes);

  final List<int> bytes;
  int offset = 0;

  bool get done => offset >= bytes.length;

  int varint() {
    var result = 0;
    var shift = 0;
    while (true) {
      if (offset >= bytes.length) throw const FormatException('truncated varint');
      final byte = bytes[offset++];
      result |= (byte & 0x7F) << shift;
      if (byte & 0x80 == 0) return result;
      shift += 7;
      if (shift > 63) throw const FormatException('varint too long');
    }
  }

  /// 读一个 length-delimited 字段的载荷（先读长度，再切片）。
  List<int> lengthDelimited() {
    final length = varint();
    final start = offset;
    offset += length;
    if (offset > bytes.length) throw const FormatException('truncated bytes');
    return bytes.sublist(start, offset);
  }

  void skip(int wire) {
    switch (wire) {
      case 0:
        varint();
      case 1:
        offset += 8;
      case 2:
        final length = varint();
        offset += length;
      case 5:
        offset += 4;
      default:
        throw FormatException('unsupported wire type $wire');
    }
    if (offset > bytes.length) throw const FormatException('truncated');
  }
}
