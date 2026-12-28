import '../i18n/tr.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart';

import '../domain/cpu_architecture.dart';
import '../domain/online_music.dart';
import '../domain/music_plugin.dart';
import '../domain/library.dart' show LyricLine, encodeLyrics;
import '../domain/lyric_aligner.dart';
import '../domain/lyric_source.dart';
import '../domain/same_song.dart';
import '../cloud/cit_source.dart';
import 'account_store.dart';
import 'native_crypto.dart';
import 'netease_artwork.dart';
import 'catalog_transport.dart';
import 'builtin_music_plugin.dart';
import 'plugin_subscriptions.dart';
import 'plugins/script_music_catalog.dart';
import 'audio_cache.dart';
import 'generated_lyrics.dart';
import 'lyric_fix_store.dart';
import 'shared_lyrics.dart';
import '../video/bili_client.dart' show normalizeUrl;
import '../video/bili_lyrics.dart';
import '../video/bili_music.dart';
export 'catalog_transport.dart' show CatalogRequest, CatalogTransport;

/// 平台说了这首是纯音乐：照平台自己的写法显示，也就不会提议去生成歌词。
const pureMusicLyric = '[00:00.00]纯音乐，请欣赏';

class NativeMusicCatalog
    implements
        MusicCatalog,
        CitMusicCatalog,
        PluginMusicCatalog,
        SearchRecommendations,
        OnlineAudioSource,
        OnlineDownloadSource,
        LyricCorrections {
  NativeMusicCatalog({
    CatalogTransport? transport,
    int Function()? clock,
    AccountStore? accounts,
    this.initializeSessions = true,
    BuiltinMusicPlugin? musicPlugin,
    this.subscriptions,
    this.cache,
    BiliMusicSource? bili,
    LyricFixStore? lyricFixes,
    this.sharedLyrics,
    this.generated,
    this.cit,
  }) : lyricFixes = lyricFixes ?? LyricFixStore(),
       bili = bili ?? BiliMusicSource(),
       _transport = transport ?? sendCatalogRequest,
       accounts = accounts ?? AccountStore(),
       _clock = clock ?? (() => DateTime.now().millisecondsSinceEpoch) {
    plugin = musicPlugin ?? BuiltinMusicPlugin(transport: _transport);
  }

  final CatalogTransport _transport;
  final int Function() _clock;
  final AccountStore accounts;
  late final BuiltinMusicPlugin plugin;
  final PluginSubscriptions? subscriptions;

  /// B 站视频当音乐播放时的音频来源：直接走 B 站，不经过聚合音源。
  final BiliMusicSource bili;

  /// 本机的歌词调整和修正。
  final LyricFixStore lyricFixes;

  /// 本站的共享歌词；测试里不给就不联网。
  final SharedLyrics? sharedLyrics;

  /// 本机听声音生成的歌词。
  final GeneratedLyrics? generated;

  /// Cit 音源；测试里不给就没有这一组。
  final CitSource? cit;
  static const _neteaseMagic = r'3go8&$8*3*3h0k(2)2';
  ScriptMusicCatalog get scripts => ScriptMusicCatalog(subscriptions!.runtime);

  String _lxPlatform(MusicPluginSource source, OnlineSong song) {
    final platform =
        song.provider.gateway ??
        (song.provider == MusicProvider.netease ? 'wy' : 'kg');
    return platform == 'tx' && !source.lxSources.containsKey(platform)
        ? 'qq'
        : platform;
  }

  MusicPluginSource? _lxOverride(OnlineSong song) {
    if (song.pluginSource?.scripted == true || isBiliSong(song)) return null;
    if (song.pluginSource != null && !_isBuiltin(song)) _pluginSource(song);
    final platform =
        song.provider.gateway ??
        (song.provider == MusicProvider.netease ? 'wy' : 'kg');
    return subscriptions?.sources
        .where(
          (source) =>
              source.lx &&
              (source.lxSources.containsKey(platform) ||
                  platform == 'tx' && source.lxSources.containsKey('qq')),
        )
        .lastOrNull;
  }

  MusicPluginSource? _pluginSource(OnlineSong song) {
    final reference = song.pluginSource;
    if (subscriptions == null) return reference;
    final current = _activeSource(song);
    if (current == null) {
      throw MusicSearchException(
        _isBuiltin(song) ? tr('内置音源的服务已经停了，这首歌暂时放不了。可以换个来源搜一下。') : tr('该音源订阅已停用或删除，请先在订阅管理中启用。'),
      );
    }
    return current;
  }

  MusicPluginSource? _activeSource(OnlineSong song) {
    final id = song.pluginSource?.id ?? song.provider.sourceId;
    return subscriptions!.sources.where((source) => source.id == id).firstOrNull;
  }

  bool _isBuiltin(OnlineSong song) =>
      song.provider.gateway != null && (song.pluginSource?.id ?? song.provider.sourceId) == song.provider.sourceId;

  /// 内置音源关着时，它的网易、酷狗歌曲按平台官方的放：两边用的是同一套编号。
  /// 只在取音质、地址、歌词时换，歌自己记的来源不变，收藏、同步和评论都还认得它。
  OnlineSong _reachable(OnlineSong song) {
    if (subscriptions == null || !_isBuiltin(song) || _activeSource(song) != null) return song;
    final netease = song.provider == MusicProvider.gatewayNetease && RegExp(r'^\d+$').hasMatch(song.id);
    if (!netease && (song.provider != MusicProvider.gatewayKugou || !_kugouHash.hasMatch(song.id))) return song;
    return OnlineSong(
      provider: netease ? MusicProvider.netease : MusicProvider.kugou,
      id: song.id,
      title: song.title,
      artist: song.artist,
      album: song.album,
      hash: netease ? '' : song.id.toLowerCase(),
      albumAudioId: song.albumAudioId,
      artwork: song.artwork,
    );
  }

  static final _kugouHash = RegExp(r'^[a-fA-F0-9]{32}$');

  final bool initializeSessions;
  final AudioCache? cache;
  static const pageSize = 30;
  String get _mid {
    accounts.ensureDevice();
    return accounts.kugou()['KUGOU_API_MID']!;
  }

  static const levels = [
    'standard',
    'higher',
    'exhigh',
    'lossless',
    'hires',
    'jyeffect',
    'sky',
    'jymaster',
    'dolby',
  ];
  static const kgLevels = [
    '128',
    '320',
    'flac',
    'high',
    'viper_atmos',
    'viper_tape',
    'viper_clear',
    'super',
  ];
  final List<Future<void>?> _initializingKugou = [null, null];
  Future<void>? _initializingNetease;

  Future<void> initializeProvider(MusicProvider provider) async {
    if (provider == MusicProvider.netease) {
      if ((accounts.netease['MUSIC_U'] ?? accounts.netease['MUSIC_A'] ?? '')
          .isNotEmpty) {
        return;
      }
      await (_initializingNetease ??= _registerNetease());
    } else {
      final platform = accounts.platform;
      accounts.ensureDevice();
      if ((accounts.kugou()['dfid'] ?? '').isNotEmpty) return;
      await (_initializingKugou[platform] ??= _registerKugou());
      if (accounts.platform != platform) {
        throw MusicSearchException(tr('音乐平台已切换，请重新播放。'));
      }
    }
  }

  /// 访客登录用的名字。校验码必须是 URL 安全的写法（`-_`，不是 `+/`），
  /// 不然校验码里恰好有这两个字符的设备（约一半）会一直被拒绝。
  static String neteaseGuestName(String device) {
    const magic = _neteaseMagic;
    final xor = [
      for (var index = 0; index < device.length; index++)
        device.codeUnitAt(index) ^ magic.codeUnitAt(index % magic.length),
    ];
    return base64Encode(
      utf8.encode('$device ${base64UrlEncode(md5.convert(xor).bytes)}'),
    );
  }

  Future<void> _registerNetease() async {
    try {
      final result = await _request(
        _weapi('/api/register/anonimous', {
          'username': neteaseGuestName(accounts.neteaseDevice),
        }),
      );
      final cookies = _object(
        result['_cookies'],
      ).map((key, value) => MapEntry(key, _text(value)));
      if (_number(result['code']) != 200 ||
          (cookies['MUSIC_A'] ?? '').isEmpty) {
        throw MusicSearchException(tr('网易云访客会话初始化失败，请稍后重试或登录。'));
      }
      await accounts.update(netease: cookies);
    } finally {
      _initializingNetease = null;
    }
  }

  Future<void> _registerKugou() async {
    final platform = accounts.platform;
    try {
      accounts.ensureDevice();
      final session = accounts.kugou();
      final secret = NativeCrypto.randomText(6);
      final hash = md5.convert(utf8.encode(secret)).toString();
      final device = <String, dynamic>{
        'availableRamSize': 4983533568,
        'availableRomSize': 48114719,
        'availableSDSize': 48114717,
        'basebandVer': '',
        'batteryLevel': 100,
        'batteryStatus': 3,
        'brand': 'NekoPlayer',
        'buildSerial': 'unknown',
        'device': CpuArchitecture.current.machine,
        'imei': session['KUGOU_API_GUID'],
        'imsi': '',
        'manufacturer': 'Desktop',
        'uuid': session['KUGOU_API_GUID'],
        for (final sensor in [
          'accelerometer',
          'gravity',
          'gyroscope',
          'light',
          'magnetic',
          'orientation',
          'pressure',
          'step_counter',
          'temperature',
        ]) ...{sensor: false, '${sensor}Value': ''},
      };
      final request = _gateway(
        '/risk/v2/r_register_dev',
        {
          'part': '1',
          'platid': '1',
          'p': NativeCrypto.rsa(
            jsonEncode({
              'aes': secret,
              'uid': int.tryParse(session['userid'] ?? '') ?? 0,
              'token': session['token'] ?? '',
            }),
            platform == 1 ? NativeCrypto.kugouLiteRsa : NativeCrypto.kugouRsa,
            pkcs: true,
          ),
        },
        host: 'userservice.kugou.com',
        rawBody: NativeCrypto.encrypt(
          jsonEncode(device),
          hash.substring(0, 16),
          hash.substring(16),
        ).base64,
      );
      final response = await _request(
        CatalogRequest(
          request.uri,
          headers: request.headers,
          body: request.body,
          decodeResponse: (bytes) => NativeCrypto.decrypt(
            bytes,
            hash.substring(0, 16),
            hash.substring(16),
          ),
        ),
      );
      final dfid = _text(_object(response['data'])['dfid'] ?? response['dfid']);
      if (_number(response['status']) != 1 || dfid.isEmpty) {
        throw MusicSearchException(
          tr('酷狗设备初始化失败（{code}），请重试。', {
            'code':
                _number(response['error_code'] ?? response['errcode']) ??
                _number(response['status']) ??
                -1,
          }),
        );
      }
      await accounts.update(
        kugou: {'dfid': dfid},
        platform: platform,
        selectPlatform: false,
      );
    } finally {
      _initializingKugou[platform] = null;
    }
  }

  CatalogRequest _weapi(String path, Map<String, dynamic> data) {
    final request = neteaseRequest(path, data);
    return CatalogRequest(
      Uri.https('music.163.com', path.replaceFirst('/api/', '/weapi/')),
      headers: request.headers,
      captureCookies: true,
      body: NativeCrypto.weapi({
        ...data,
        'e_r': false,
        'csrf_token': accounts.netease['__csrf'] ?? '',
      }),
    );
  }

  Future<LoginQr> createLoginQr(MusicProvider provider) async {
    if (provider == MusicProvider.netease) {
      final result = await _request(
        neteaseRequest('/api/login/qrcode/unikey', {'type': 3}),
      );
      final key = _text(result['unikey'] ?? _object(result['data'])['unikey']);
      if (_number(result['code']) != 200 || key.isEmpty) {
        throw MusicSearchException(tr('网易云未返回登录二维码。'));
      }
      return LoginQr(
        provider,
        key,
        Uri.https('music.163.com', '/login', {'codekey': key}),
        0,
      );
    }
    final platform = accounts.platform;
    accounts.ensureDevice(platform);
    final result = await _request(
      _gateway(
        '/v2/qrcode',
        {
          'appid': '1001',
          'type': '1',
          'plat': '4',
          'srcappid': '2919',
          'qrcode_txt':
              'https://h5.kugou.com/apps/loginQRCode/html/index.html?appid=${platform == 1 ? 3116 : 1005}&',
        },
        host: 'login-user.kugou.com',
        web: true,
      ),
    );
    final data = _object(result['data']);
    final key = _text(data['qrcode'] ?? data['key'] ?? data['unikey']);
    if (_number(result['status']) != 1 || key.isEmpty) {
      throw MusicSearchException(tr('酷狗未返回登录二维码。'));
    }
    return LoginQr(
      provider,
      key,
      Uri.https('h5.kugou.com', '/apps/loginQRCode/html/index.html', {
        'qrcode': key,
      }),
      platform,
    );
  }

  Future<LoginProgress> checkLoginQr(
    LoginQr qr, {
    bool Function()? accept,
  }) async {
    if (qr.provider == MusicProvider.netease) {
      final request = neteaseRequest('/api/login/qrcode/client/login', {
        'key': qr.key,
        'type': 3,
      });
      final result = await _request(
        CatalogRequest(
          request.uri,
          headers: request.headers,
          body: request.body,
          captureCookies: true,
        ),
      );
      switch (_number(result['code'])) {
        case 800:
          return LoginProgress.expired;
        case 801:
          return LoginProgress.waiting;
        case 802:
          return LoginProgress.scanned;
        case 803:
          final cookies = _object(
            result['_cookies'],
          ).map((key, value) => MapEntry(key, _text(value)));
          if ((cookies['MUSIC_U'] ?? '').isEmpty) {
            throw MusicSearchException(tr('网易云未返回有效登录凭据。'));
          }
          if (accept?.call() ?? true) await accounts.update(netease: cookies);
          return LoginProgress.authorized;
        default:
          throw MusicSearchException(tr('网易云扫码登录失败，请刷新二维码。'));
      }
    }
    if (qr.platform != accounts.platform) {
      throw MusicSearchException(tr('登录平台已切换，请刷新二维码。'));
    }
    final result = await _request(
      _gateway(
        '/v2/get_userinfo_qrcode',
        {
          'plat': '4',
          'appid': qr.platform == 1 ? '3116' : '1005',
          'srcappid': '2919',
          'qrcode': qr.key,
          'dev': accounts.kugou(qr.platform)['KUGOU_API_DEV']!,
        },
        host: 'login-user.kugou.com',
        web: true,
      ),
    );
    final data = _object(result['data']);
    if (_number(result['status']) != 1) {
      throw MusicSearchException(tr('酷狗扫码检查失败，请重试。'));
    }
    switch (_number(data['status'])) {
      case 0:
        return LoginProgress.expired;
      case 1:
        return LoginProgress.waiting;
      case 2:
        return LoginProgress.scanned;
      case 4:
        final token = _text(data['token']);
        final uid = _number(data['userid']) ?? 0;
        if (token.isEmpty ||
            ['null', 'undefined'].contains(token) ||
            uid <= 0) {
          throw MusicSearchException(tr('酷狗未返回有效登录凭据。'));
        }
        if (accept?.call() ?? true) {
          final device = {
            for (final entry in accounts.kugou(qr.platform).entries)
              if (entry.key.startsWith('KUGOU_API_') || entry.key == 'dfid')
                entry.key: entry.value,
          };
          await accounts.update(
            kugou: {
              ...device,
              for (final key in [
                'token',
                'userid',
                'vip_type',
                'vip_token',
                't1',
                'dfid',
              ])
                if (_text(data[key]).isNotEmpty) key: _text(data[key]),
            },
            platform: qr.platform,
            selectPlatform: false,
            replace: true,
          );
        }
        return LoginProgress.authorized;
      default:
        throw MusicSearchException(tr('酷狗扫码授权失败，请刷新二维码。'));
    }
  }

  CatalogRequest _gateway(
    String path,
    Map<String, String> query, {
    String router = '',
    Map<String, dynamic>? body,
    String? rawBody,
    String host = 'gateway.kugou.com',
    bool web = false,
    bool clear = false,
    bool sign = true,
  }) {
    accounts.ensureDevice();
    final session = accounts.kugou();
    final lite = accounts.platform == 1;
    final parameters = <String, String>{
      if (!clear) ...{
        'dfid': session['dfid'] ?? '-',
        'mid': _mid,
        'uuid': '-',
        'appid': lite ? '3116' : '1005',
        'clientver': lite ? '11440' : '20489',
        'clienttime': '${_clock() ~/ 1000}',
        if ((session['token'] ?? '').isNotEmpty) 'token': session['token']!,
        if ((session['userid'] ?? '0') != '0') 'userid': session['userid']!,
      },
      ...query,
    };
    final encoded = rawBody ?? (body == null ? '' : jsonEncode(body));
    final keys = parameters.keys.toList()..sort();
    final salt = web
        ? 'NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt'
        : lite
        ? 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA'
        : 'OIlwieks28dk2k092lksi2UIkp';
    if (sign) {
      parameters['signature'] = md5
          .convert(
            utf8.encode(
              '$salt${keys.map((key) => '$key=${parameters[key]}').join()}${web ? '' : encoded}$salt',
            ),
          )
          .toString();
    }
    return CatalogRequest(
      Uri.https(host, path).replace(
        query: parameters.entries
            .map(
              (entry) =>
                  '${Uri.encodeQueryComponent(entry.key)}=${Uri.encodeQueryComponent(entry.value)}',
            )
            .join('&'),
      ),
      headers: {
        'User-Agent': 'Android15-1070-11083-46-0-DiscoveryDRADProtocol-wifi',
        'dfid': session['dfid'] ?? '-',
        'mid': _mid,
        'clienttime': '${_clock() ~/ 1000}',
        'kg-rc': '1',
        'kg-thash': '5d816a0',
        'kg-rec': '1',
        'kg-rf': 'B9EDA08A64250DEFFBCADDEE00F8F25F',
        if (router.isNotEmpty) 'x-router': router,
        if (body != null) 'Content-Type': 'application/json; charset=UTF-8',
        if (rawBody != null)
          'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: body == null && rawBody == null ? null : encoded,
    );
  }

  void _checkKugouAccount() {
    if (!accounts.kugouLoggedIn()) {
      throw MusicSearchException(tr('请先登录当前酷狗账号。'));
    }
  }

  String _kugouRsa(Map<String, dynamic> body) => NativeCrypto.rsa(
    jsonEncode(body),
    accounts.platform == 1 ? NativeCrypto.kugouLiteRsa : NativeCrypto.kugouRsa,
    padEnd: true,
  ).toUpperCase();

  void _checkMobile(String mobile) {
    if (!RegExp(r'^1[3-9][0-9]{9}$').hasMatch(mobile)) {
      throw MusicSearchException(tr('请输入有效的大陆手机号。'));
    }
  }

  Future<void> sendKugouCode(String mobile) async {
    _checkMobile(mobile);
    await initializeProvider(MusicProvider.kugou);
    final result = await _request(
      _gateway(
        '/v7/send_mobile_code',
        {},
        host: 'login-user.kugou.com',
        body: {'businessid': 5, 'mobile': mobile, 'plat': 3},
      ),
    );
    if (_number(result['status']) != 1 && _number(result['code']) != 200) {
      throw MusicSearchException(tr('酷狗未确认验证码发送成功，请稍后重试。'));
    }
  }

  Future<void> loginKugouMobile(
    String mobile,
    String code, {
    String? userId,
    bool Function()? accept,
  }) async {
    _checkMobile(mobile);
    if (!RegExp(r'^\d{4,8}$').hasMatch(code)) {
      throw MusicSearchException(tr('请输入 4–8 位短信验证码。'));
    }
    if (userId != null && (_number(userId) ?? 0) <= 0) {
      throw MusicSearchException(tr('所选账号 ID 无效。'));
    }
    await _loginKugou(
      mobile: mobile,
      code: code,
      userId: userId,
      accept: accept,
    );
  }

  Future<void> refreshKugouToken({bool Function()? accept}) async {
    _checkKugouAccount();
    await _loginKugou(accept: accept);
  }

  Future<void> _loginKugou({
    String? mobile,
    String? code,
    String? userId,
    bool Function()? accept,
  }) async {
    final platform = accounts.platform;
    final originalToken = accounts.kugou()['token'];
    await initializeProvider(MusicProvider.kugou);
    if (accounts.platform != platform) {
      throw MusicSearchException(tr('酷狗平台已切换，请重试。'));
    }
    final session = accounts.kugou();
    final lite = platform == 1;
    final now = _clock();
    final seconds = now ~/ 1000;
    final secret = NativeCrypto.randomText(16);
    final hash = md5.convert(utf8.encode(secret)).toString();
    String aes(String text, String key) =>
        NativeCrypto.encrypt(text, key, key.substring(key.length - 16)).base16;
    final body = <String, dynamic>{
      'plat': 1,
      'clienttime_ms': now,
      't1': lite
          ? aes(
              '${session['t1'] ?? ''}|$now',
              '5e4ef500e9597fe004bd09a46d8add98',
            )
          : 0,
      't2': lite
          ? aes(
              '${session['KUGOU_API_GUID']}|0f607264fc6318a92b9e13c65db7cd3c|${session['KUGOU_API_MAC']}|${session['KUGOU_API_DEV']}|$now',
              'fd14b35e3f81af3817a20ae7adae7020',
            )
          : 0,
      'pk': _kugouRsa({'clienttime_ms': now, 'key': secret}),
      'params': aes(
        jsonEncode(
          mobile == null
              ? <String, dynamic>{}
              : {'mobile': mobile, 'code': code},
        ),
        hash,
      ),
      if (lite) ...{
        'dfid': session['dfid'],
        'dev': session['KUGOU_API_DEV'],
        'gitversion': '5f0b7c4',
      } else
        't3': 'MCwwLDAsMCwwLDAsMCwwLDA=',
    };
    if (mobile != null) {
      final salt = lite
          ? 'LnT6xpN3khm36zse0QzvmgTZ3waWdRSA'
          : 'OIlwieks28dk2k092lksi2UIkp';
      body.addAll({
        'mobile':
            '${mobile.substring(0, 2)}*****${mobile.substring(mobile.length - 1)}',
        'support_multi': 1,
        'key': md5
            .convert(
              utf8.encode(
                '${lite ? 3116 : 1005}$salt${lite ? 11440 : 20489}$now',
              ),
            )
            .toString(),
        'userid': ?userId,
      });
    } else {
      final key = lite
          ? 'c24f74ca2820225badc01946dba4fdf7'
          : '90b8382a1bb4ccdcf063102053fd75b8';
      body.addAll({
        'p3': aes(
          jsonEncode({'clienttime': seconds, 'token': session['token']}),
          key,
        ),
        'userid': session['userid'],
        'dfid': session['dfid'],
      });
    }
    final request = _gateway(
      mobile == null ? '/v5/login_by_token' : '/v7/login_by_verifycode',
      {},
      host: mobile == null
          ? 'login-user.kugou.com'
          : 'loginserviceretry.kugou.com',
      body: body,
    );
    final result = await _request(
      CatalogRequest(
        request.uri,
        body: request.body,
        headers: {
          ...request.headers,
          if (mobile != null) ...{
            'support-calm': '1',
            'User-Agent': 'Android16-1070-11440-130-0-LOGIN-wifi',
          },
        },
      ),
    );
    if (_number(result['status']) != 1) {
      throw MusicSearchException(tr('酷狗未确认登录成功，请检查验证码、设备验证或登录凭据。'));
    }
    final data = <String, dynamic>{..._object(result['data'])};
    final secured = _text(data['secu_params']);
    if (secured.isNotEmpty) {
      if (secured.length > 32768 ||
          !RegExp(r'^(?:[a-fA-F0-9]{2})+$').hasMatch(secured)) {
        throw MusicSearchException(tr('酷狗登录响应格式异常。'));
      }
      final clear = NativeCrypto.decrypt(
        [
          for (var index = 0; index < secured.length; index += 2)
            int.parse(secured.substring(index, index + 2), radix: 16),
        ],
        hash,
        hash.substring(16),
      );
      try {
        data.addAll(_object(jsonDecode(clear)));
      } on FormatException {
        data['token'] = clear;
      }
    }
    if (_text(data['token']).isEmpty && mobile != null) {
      final choices = <String, KugouLoginChoice>{};
      for (final row
          in data.values
              .whereType<List>()
              .expand((rows) => rows)
              .whereType<Map<String, dynamic>>()) {
        final id = _text(row['userid']);
        if ((_number(id) ?? 0) > 0) {
          choices[id] = KugouLoginChoice(
            id,
            _text(row['nickname'] ?? row['username']),
          );
        }
      }
      if (choices.isNotEmpty) {
        throw KugouAccountSelection(choices.values.take(30).toList());
      }
    }
    if (_text(data['token']).isEmpty ||
        ['null', 'undefined'].contains(_text(data['token'])) ||
        (_number(data['userid']) ?? 0) <= 0) {
      throw MusicSearchException(tr('酷狗未返回有效登录凭据，原账号未修改。'));
    }
    if (accounts.platform != platform ||
        accounts.kugou()['token'] != originalToken ||
        !(accept?.call() ?? true)) {
      throw MusicSearchException(tr('登录操作已取消或账号已变化，未覆盖当前账号。'));
    }
    if (mobile == null && _text(data['userid']) != session['userid']) {
      throw MusicSearchException(tr('刷新结果的账号不匹配，未覆盖原凭据。'));
    }
    await accounts.update(
      kugou: {
        for (final entry in session.entries)
          if (entry.key.startsWith('KUGOU_API_') || entry.key == 'dfid')
            entry.key: entry.value,
        for (final key in ['token', 'userid', 'vip_type', 'vip_token', 't1'])
          if (_text(data[key]).isNotEmpty) key: _text(data[key]),
      },
      platform: platform,
      selectPlatform: false,
      replace: true,
    );
  }

  Future<Map<String, dynamic>> kugouAccountInfo({bool vip = false}) async {
    _checkKugouAccount();
    final seconds = _clock() ~/ 1000;
    final request = vip
        ? _gateway('/v1/get_union_vip', {
            'busi_type': 'concept',
          }, host: 'kugouvip.kugou.com')
        : _gateway(
            '/v3/get_my_info',
            {'plat': '1'},
            router: 'usercenter.kugou.com',
            body: {
              'visit_time': seconds,
              'usertype': 1,
              'p': _kugouRsa({
                'token': accounts.kugou()['token'],
                'clienttime': seconds,
              }),
              'userid': _number(accounts.kugou()['userid']),
            },
          );
    final result = await _request(request);
    if (_number(result['status']) != 1) {
      throw MusicSearchException(tr('酷狗账号信息读取失败，请检查登录状态。'));
    }
    final data = _object(result['data']);
    return _object(data[vip ? 'vip' : 'userinfo']).isEmpty
        ? data
        : _object(data[vip ? 'vip' : 'userinfo']);
  }

  Future<void> claimKugouDailyVip() async {
    _checkKugouAccount();
    if (accounts.platform != 1) {
      throw MusicSearchException(tr('每日听歌权益仅支持酷狗概念版账号。'));
    }
    final result = await _request(
      _gateway('/youth/v1/recharge/receive_vip_listen_song', {
        'source_id': '90139',
        'receive_day': '1',
      }, body: {}),
    );
    if (_number(result['status']) != 1 && _number(result['code']) != 200) {
      throw MusicSearchException(tr('平台未确认权益领取成功，请在官方客户端检查。'));
    }
  }

  Future<Map<String, dynamic>> _request(CatalogRequest request) async {
    try {
      return await _transport(request);
    } on TimeoutException {
      throw MusicSearchException(tr('音乐平台请求超时，请重试。'));
    } on IOException {
      throw MusicSearchException(tr('无法连接音乐平台，请检查网络。'));
    } on FormatException {
      throw MusicSearchException(tr('音乐平台响应格式异常。'));
    }
  }

  Future<Map<String, dynamic>> neteaseApi(
    String path,
    Map<String, dynamic> data, {
    bool weapi = false,
  }) => _request(weapi ? _weapi(path, data) : neteaseRequest(path, data));

  Future<Map<String, dynamic>> kugouApi(
    String path,
    Map<String, String> query, {
    String router = '',
    Map<String, dynamic>? body,
    String? rawBody,
    bool clear = false,
    bool sign = true,
    String host = 'gateway.kugou.com',
    Map<String, String> extraHeaders = const {},
  }) {
    final request = _gateway(
      path,
      query,
      router: router,
      body: body,
      rawBody: rawBody,
      clear: clear,
      sign: sign,
      host: host,
    );
    return _request(
      CatalogRequest(
        request.uri,
        body: request.body,
        headers: {...request.headers, ...extraHeaders},
      ),
    );
  }

  @override
  Future<ResolvedAudio> resolve(
    OnlineSong song, {
    String preferred = 'exhigh',
  }) async {
    final cached = await cache?.find(song, preferred);
    if (cached != null) return cached;
    try {
      final audio = await _resolve(song, preferred: preferred);
      cache?.remember(song, audio, preferred);
      return audio;
    } catch (_) {
      // 没网或平台不给地址：别的音质也比放不了好
      final other = await cache?.find(song, preferred, any: true);
      if (other == null) rethrow;
      return other;
    }
  }

  @override
  Future<ResolvedAudio> resolveDownload(OnlineSong song, String quality) =>
      _resolve(song, preferred: quality, download: true);

  Future<_NativeAudioChoices> _discoverNative(
    OnlineSong song, {
    required bool download,
    bool Function()? accept,
  }) async {
    if (initializeSessions) await initializeProvider(song.provider);
    if (accept?.call() == false) {
      throw MusicSearchException(tr('音质检查已取消。'));
    }
    final netease = song.provider == MusicProvider.netease;
    final platform = accounts.platform;
    final credential = netease
        ? accounts.netease['MUSIC_U'] ?? accounts.netease['MUSIC_A']
        : accounts.kugou()['token'];
    final userId = netease ? null : accounts.kugou()['userid'];
    void checkSession() {
      final active = netease
          ? accounts.netease['MUSIC_U'] ?? accounts.netease['MUSIC_A']
          : accounts.kugou()['token'];
      if ((!netease &&
              (accounts.platform != platform ||
                  accounts.kugou()['userid'] != userId)) ||
          active != credential) {
        throw MusicSearchException(tr('账号或平台已切换，请重新播放。'));
      }
    }

    final choices = <String, String>{};
    if (netease) {
      if (!RegExp(r'^\d+$').hasMatch(song.id)) {
        throw MusicSearchException(tr('歌曲编号无效，请重新搜索。'));
      }
      final detail = await _request(
        neteaseRequest('/api/song/music/detail/get', {'songId': song.id}),
      );
      if (_number(detail['code']) != 200) {
        throw MusicSearchException(tr('无法获取网易云音质信息。'));
      }
      final data = _object(detail['data']);
      const fields = ['l', 'm', 'h', 'sq', 'hr', 'je', 'sk', 'jm', 'db'];
      for (var index = 0; index < fields.length; index++) {
        if ((_number(_object(data[fields[index]])['size']) ?? 0) > 0) {
          choices[levels[index]] = '';
        }
      }
    } else {
      if (!_kugouHash.hasMatch(song.hash)) {
        throw MusicSearchException(tr('歌曲缺少有效 hash，请重新搜索。'));
      }
      final detail = await _request(
        _gateway(
          '/v2/get_res_privilege/lite',
          {},
          router: 'media.store.kugou.com',
          body: {
            'appid': accounts.platform == 1 ? 3116 : 1005,
            'area_code': 1,
            'behavior': download ? 'download' : 'play',
            'clientver': accounts.platform == 1 ? 11440 : 20489,
            'need_hash_offset': 1,
            'relate': 1,
            'support_verify': 1,
            'resource': [
              {
                'type': 'audio',
                'page_id': 0,
                'hash': song.hash,
                'album_id': song.albumId.isEmpty ? '0' : song.albumId,
              },
            ],
            'qualities': kgLevels,
          },
        ),
      );
      if (_number(detail['status']) != 1) {
        throw MusicSearchException(tr('无法获取酷狗音质信息，请稍后重试。'));
      }
      final track =
          _items(detail['data']).firstOrNull ?? const <String, dynamic>{};
      for (final item in [track, ..._items(track['relate_goods'])]) {
        final quality = _text(item['quality']);
        final hash = _text(item['hash']).toLowerCase();
        if (kgLevels.contains(quality) &&
            _number(item['is_publish'] ?? item['publish']) == 1 &&
            (_number(_object(item['info'])['filesize']) ?? 0) > 0 &&
            _kugouHash.hasMatch(hash)) {
          choices[quality] = hash;
        }
      }
    }
    checkSession();
    return _NativeAudioChoices(choices, checkSession);
  }

  Future<List<AudioQuality>> downloadable(
    OnlineSong song, {
    bool Function()? accept,
  }) async {
    void checkAccepted() {
      if (accept?.call() == false) {
        throw MusicSearchException(tr('音质检查已取消。'));
      }
    }

    checkAccepted();
    // 每问一种音质都算全站的次数，所以全列出来，真下载时才取一次
    if (cit?.handles(song) ?? false) return CitSource.qualities.reversed.toList();
    song = _reachable(song);
    final scriptSource = song.pluginSource?.scripted == true
        ? _pluginSource(song)
        : null;
    final lx = _lxOverride(song);
    final discovered = song.provider.gateway == null && lx == null
        ? await _discoverNative(song, download: true, accept: accept)
        : null;
    final result = <AudioQuality>[];
    final qualities = scriptSource == null
        ? lx == null
              ? AudioQuality.supported(song.provider)
              : scripts.lxQualities(lx, _lxPlatform(lx, song))
        : scripts.qualities(scriptSource, song);
    for (final quality in qualities) {
      checkAccepted();
      discovered?.checkSession();
      if (discovered != null && !discovered.choices.containsKey(quality.id)) {
        continue;
      }
      try {
        final audio = await _resolve(
          song,
          preferred: quality.id,
          download: true,
          discovered: discovered,
        );
        checkAccepted();
        discovered?.checkSession();
        if (audio.quality == quality.id) {
          result.add(
            AudioQuality(
              quality.id,
              quality.label,
              quality.rank,
              size: audio.size,
            ),
          );
        }
      } on AudioUnavailableException {
        checkAccepted();
        discovered?.checkSession();
      }
    }
    checkAccepted();
    result.sort((first, second) => second.rank.compareTo(first.rank));
    return result;
  }

  /// Cit 取不到时照官方的放，不会因为赞赏过期就放不了；只有次数用完时等一等再说。
  Future<ResolvedAudio> _resolveCit(CitSource cit, OnlineSong song, String preferred, bool download) async {
    final MusicSearchException reason;
    try {
      return await cit.resolve(song, preferred, exact: download);
    } on CitBusyException {
      rethrow;
    } on MusicSearchException catch (failure) {
      reason = failure;
    }
    try {
      final audio = await _resolve(
        song.withVia(''),
        preferred: CitSource.officialQuality(preferred),
        download: download,
      );
      cit.fellBack(reason.message);
      return audio;
    } catch (_) {
      // 两边都不行，说 Cit 的原因：歌是从那里点的
      throw reason;
    }
  }

  Future<ResolvedAudio> _resolve(
    OnlineSong song, {
    required String preferred,
    bool download = false,
    _NativeAudioChoices? discovered,
  }) async {
    if (cit case final cit? when cit.handles(song)) {
      return _resolveCit(cit, song, preferred, download);
    }
    if (song.pluginSource?.scripted == true) {
      final source = _pluginSource(song);
      if (source == null || subscriptions == null) {
        throw MusicSearchException(tr('请先重新安装该音源插件。'));
      }
      return scripts.resolve(source, song, preferred, exact: download);
    }
    if (isBiliSong(song)) return bili.resolve(song, preferred, exact: download);
    song = _reachable(song);
    final lx = _lxOverride(song);
    if (lx != null) {
      final result = await scripts.resolveLx(
        lx,
        _lxPlatform(lx, song),
        song,
        preferred,
        exact: download,
      );
      return ResolvedAudio(
        result.uri,
        download ? preferred : result.quality,
        size: result.size,
        format: result.format,
        headers: result.headers,
      );
    }
    if (song.provider.gateway != null) {
      return _resolvePlugin(song, preferred, download);
    }
    final available =
        discovered ?? await _discoverNative(song, download: download);
    final choices = available.choices;
    final checkSession = available.checkSession;
    checkSession();
    final netease = song.provider == MusicProvider.netease;
    if (!netease) {
      preferred =
          const {
            'standard': '128',
            'higher': '320',
            'exhigh': '320',
            'lossless': 'flac',
            'hires': 'high',
            'jyeffect': 'viper_clear',
            'sky': 'viper_atmos',
            'jymaster': 'super',
            'dolby': 'viper_atmos',
          }[preferred] ??
          preferred;
    }
    final ranks = netease ? levels : kgLevels;
    final ordered = choices.keys.toList()
      ..sort((first, second) {
        if (first == preferred) return -1;
        if (second == preferred) return 1;
        return ranks.indexOf(second).compareTo(ranks.indexOf(first));
      });
    if (download) ordered.removeWhere((quality) => quality != preferred);
    ResolvedAudio? fallback;
    for (final quality in ordered) {
      checkSession();
      Map<String, dynamic> data;
      if (netease) {
        final body = await _request(
          neteaseRequest(
            download
                ? '/api/song/enhance/download/url/v1'
                : '/api/song/enhance/player/url/v1',
            {
              if (download) 'id': song.id else 'ids': '[${song.id}]',
              'level': quality,
              'encodeType': 'flac',
              if (download || quality == 'sky') 'immerseType': 'c51',
            },
          ),
        );
        if ([401, 403, 429].contains(_number(body['code']))) {
          throw MusicSearchException(tr('音乐平台拒绝请求，请检查账号或稍后重试。'));
        }
        if (_number(body['code']) != 200) continue;
        data = body['data'] is Map<String, dynamic>
            ? _object(body['data'])
            : _items(body['data']).firstOrNull ?? const {};
        if ((data['code'] != null && _number(data['code']) != 200) ||
            data['freeTrialInfo'] != null) {
          continue;
        }
      } else {
        final hash = choices[quality]!;
        final body = await _request(
          _gateway('/v5/url', {
            'album_id': song.albumId.isEmpty ? '0' : song.albumId,
            'area_code': '1',
            'hash': hash,
            'ssa_flag': 'is_fromtrack',
            'version': '11430',
            'page_id': accounts.platform == 1 ? '967177915' : '151369488',
            'quality': quality,
            'album_audio_id': song.albumAudioId.isEmpty
                ? '0'
                : song.albumAudioId,
            'behavior': download ? 'download' : 'play',
            'pid': accounts.platform == 1 ? '411' : '2',
            'cmd': '26',
            'pidversion': '3001',
            'IsFreePart': '0',
            'ppage_id': accounts.platform == 1
                ? '356753938,823673182,967485191'
                : '463467626,350369493,788954147',
            'cdnBackup': '1',
            'module': '',
            'clientver': '11430',
            'key': _kugouKey(hash),
          }, router: 'trackercdn.kugou.com'),
        );
        if ([
          20018,
          20028,
        ].contains(_number(body['errcode'] ?? body['error_code']))) {
          throw MusicSearchException(tr('酷狗要求账号或设备验证，请在官方客户端验证后重试。'));
        }
        if (_number(body['status']) != 1) continue;
        data = body['data'] is Map<String, dynamic>
            ? _object(body['data'])
            : body;
        if ([
          'is_free_part',
          'isFreePart',
          'is_freepart',
          'is_free_part_url',
        ].any((key) => (_number(data[key]) ?? 0) > 0)) {
          continue;
        }
      }
      checkSession();
      var actual = _text(data[netease ? 'level' : 'quality']);
      if (netease && actual.isEmpty) {
        final bitrate = _number(data['br']) ?? 0;
        actual = switch (bitrate) {
          > 0 && <= 128000 => 'standard',
          > 128000 && <= 192000 => 'higher',
          > 192000 && <= 320000 => 'exhigh',
          _ => quality,
        };
      }
      if (actual.isNotEmpty && !ranks.contains(actual)) continue;
      final urls = [
        for (final key in ['url', 'play_url', 'backup_url', 'play_backup_url'])
          ...data[key] is List ? data[key] as List : [data[key]],
      ];
      for (final value in urls) {
        final uri = Uri.tryParse(_text(value));
        if (uri == null ||
            !['https', 'http'].contains(uri.scheme) ||
            uri.host.isEmpty ||
            uri.userInfo.isNotEmpty) {
          continue;
        }
        final audio = ResolvedAudio(
          uri,
          actual.isEmpty ? quality : actual,
          size:
              _number(data['size'] ?? data['fileSize'] ?? data['filesize']) ??
              0,
          format: _text(data['type'] ?? data['extName'] ?? data['extname']),
          checksum: _text(data['md5']),
        );
        if (download && audio.quality != quality) continue;
        if (audio.quality == quality) return audio;
        if (fallback == null ||
            ranks.indexOf(audio.quality) > ranks.indexOf(fallback.quality)) {
          fallback = audio;
        }
        break;
      }
    }
    if (fallback != null) return fallback;
    throw AudioUnavailableException(tr('暂无当前账号可播放的完整音源；不播放试听片段。'));
  }

  @override
  Future<String> lyrics(OnlineSong song) async {
    if (isBiliSong(song)) return (await _biliSongLyrics(song)).encode();
    final cached = await cache?.lyrics(song);
    if (cached != null) return cached;
    final content = await _fetchLyrics(song);
    cache?.rememberLyrics(song, content);
    return content;
  }

  /// B 站视频的歌词。用户给这首歌选过来源就用选的；没选过时依次是：
  /// 自己的修正 → 视频字幕 → 别人共享的修正 → 本机生成的 → 按歌名找、自动对时间。
  Future<SongLyric> _biliSongLyrics(OnlineSong song) async {
    // 一个来源连不上时接着试下一个
    Future<SongLyric?> attempt(LyricChoice choice) async {
      try {
        return await _biliLyricsFrom(song, choice);
      } catch (_) {
        return null;
      }
    }

    if (lyricFixes.choice(song.key) case final chosen?) {
      if (await attempt(chosen) case final found?) return found;
    }
    final corrected = await attempt(LyricChoice.corrected);
    if (corrected != null && corrected.owned) return corrected;
    final found = await attempt(LyricChoice.subtitle) ??
        corrected ??
        await attempt(LyricChoice.generated) ??
        await attempt(LyricChoice.matched);
    if (found != null) return found;
    // 都连不上就用以前缓存的；旧版本缓存的没对过时间
    final cached = SongLyric.decode(await cache?.lyrics(song) ?? '');
    return cached.isEmpty || cached.origin != LyricOrigin.normal
        ? cached
        : SongLyric(lyric: cached.lyric, translation: cached.translation, origin: LyricOrigin.unaligned);
  }

  /// 只从 [choice] 取歌词；那边没有时返回 null，连不上时抛出原因。
  Future<SongLyric?> _biliLyricsFrom(OnlineSong song, LyricChoice choice) async {
    if (choice == LyricChoice.corrected) return lyricFixes.correction(song.key) ?? await sharedLyrics?.get(song.id);
    if (choice == LyricChoice.generated) return generated?.read(song.key);
    final cached = SongLyric.decode(await cache?.lyrics(song) ?? '');
    if (!cached.isEmpty && cached.origin.choice == choice) return cached;
    final SongLyric found;
    if (choice == LyricChoice.subtitle) {
      await bili.client.session.ensureLoaded();
      final (:lines, :partial) = await biliSubtitleLyrics(bili.client, song.id).timeout(const Duration(seconds: 15));
      found = SongLyric.fromLines(lines, origin: LyricOrigin.subtitle);
      // 更好的那份这次没取到：先用着，不缓存，下次再试
      if (partial) return found;
    } else {
      found = await _findBiliLyrics(song);
    }
    if (found.isEmpty) return null;
    if (found.origin != LyricOrigin.unaligned) cache?.rememberLyrics(song, found.encode());
    return found;
  }

  /// 视频没有 B 站字幕时能当字幕用的，好的在前；[online] 为假时不问本站。
  Future<List<SongLyric>> savedLyrics(OnlineSong song, {required bool online}) async {
    SongLyric? shared;
    try {
      if (online) shared = await sharedLyrics?.get(song.id);
    } catch (_) {
      // 本站连不上，用本机的
    }
    return [?lyricFixes.correction(song.key), ?shared, ?await generated?.read(song.key)];
  }

  @override
  Future<SongLyric?> chooseLyrics(OnlineSong song, LyricChoice choice) async {
    final found = await _biliLyricsFrom(song, choice);
    if (found != null) lyricFixes.setChoice(song.key, choice);
    return found;
  }

  @override
  Future<SongLyric> saveLyrics(OnlineSong song, List<LyricLine> lines, LyricSaveTo to) async {
    final text = SongLyric.fromLines(lines, origin: LyricOrigin.mine, owned: true);
    lyricFixes.setCorrection(song.key, text);
    final shared = sharedLyrics;
    if (to == LyricSaveTo.device || shared == null) return text;
    final saved = to == LyricSaveTo.account ? await shared.saveMine(song.id, text) : await shared.save(song.id, text);
    if (saved == null) throw MusicSearchException(tr('本站没有保存成功'));
    lyricFixes.setCorrection(song.key, null);
    return saved;
  }

  @override
  Future<SongLyric> withdrawLyrics(OnlineSong song, LyricOrigin origin) async {
    if (origin == LyricOrigin.shared) await sharedLyrics?.withdraw(song.id);
    if (origin == LyricOrigin.synced) await sharedLyrics?.removeMine(song.id);
    lyricFixes.setCorrection(song.key, null);
    return _biliSongLyrics(song);
  }

  /// 歌名用 B 站识别出的背景音乐，认不出时看标题，到网易云取歌词；
  /// 再用 B 站自动生成的字幕把时间对到这个视频上。
  Future<SongLyric> _findBiliLyrics(OnlineSong song) async {
    final watch = Stopwatch()..start();
    BiliLyricHints hints;
    try {
      await bili.client.session.ensureLoaded();
      hints = await biliLyricHints(bili.client, song.id, song.title).timeout(const Duration(seconds: 12));
    } catch (_) {
      hints = const BiliLyricHints();
    }
    final candidates = await _lyricCandidates(song, hints);
    var plain = const SongLyric(origin: LyricOrigin.unaligned);
    LyricFit? best;
    for (final candidate in candidates) {
      final SongLyric text;
      try {
        text = SongLyric.decode(await _fetchLyrics(candidate));
      } on MusicSearchException {
        continue;
      }
      if (text.isEmpty || text.lyric == pureMusicLyric) continue;
      if (plain.isEmpty) {
        plain = SongLyric(lyric: text.lyric, translation: text.translation, origin: LyricOrigin.unaligned);
      }
      if (hints.tracks.isEmpty) break;
      final lines = text.lines;
      for (final track in hints.tracks) {
        final fit = alignLyrics(lines, track);
        if (fit != null && fit.score > (best?.score ?? 0)) best = fit;
      }
      if (best?.excellent == true || watch.elapsed > const Duration(seconds: 12)) break;
    }
    return best == null ? plain : SongLyric.fromLines(best.lines, origin: LyricOrigin.aligned);
  }

  /// 最像的几首歌，好的在前；不够像就不要。
  Future<List<OnlineSong>> _lyricCandidates(OnlineSong song, BiliLyricHints hints) async {
    final ranked = <String, (OnlineSong, double)>{};
    Future<double> look(String keyword, List<String> titles, String artist) async {
      final SearchPage found;
      try {
        found = await search(MusicProvider.netease, keyword.length > 80 ? keyword.substring(0, 80) : keyword, 1);
      } on MusicSearchException {
        return 0;
      }
      var top = 0.0;
      for (final candidate in found.songs) {
        var score = biliTitleScore(titles, song: candidate.title, artist: candidate.artist);
        if (score < .5) continue;
        if (score > top) top = score;
        if (artist.isNotEmpty && biliTitleScore([artist], song: candidate.artist, artist: '') >= .8) score += .5;
        if (score > (ranked[candidate.key]?.$2 ?? 0)) ranked[candidate.key] = (candidate, score);
      }
      return top;
    }

    if (hints.title.isNotEmpty) await look('${hints.title} ${hints.artist}'.trim(), [hints.title], hints.artist);
    if (ranked.isEmpty) {
      final titles = biliSongTitles(song.title);
      for (final keyword in titles.take(4)) {
        if (await look(keyword, titles, '') >= .95) break;
      }
    }
    // 一样像的保持搜索结果的先后
    final order = ranked.values.indexed.toList()
      ..sort((left, right) {
        final score = right.$2.$2.compareTo(left.$2.$2);
        return score != 0 ? score : left.$1.compareTo(right.$1);
      });
    return [for (final (_, (candidate, _)) in order.take(4)) candidate];
  }

  /// 汽水、咪咕没有能用的歌词接口：到网易云找歌名、歌手、版本都一样的那首，没有就不给，免得放错。
  Future<String> _lyricsByName(OnlineSong song) async {
    final keyword = '${song.title} ${song.artist}'.trim();
    final found = await search(MusicProvider.netease, keyword.length > 80 ? keyword.substring(0, 80) : keyword, 1);
    final same = found.songs
        .take(10)
        .where((item) => sameSong(song.title, song.artist, item.title, item.artist))
        .firstOrNull;
    return same == null ? '' : _fetchLyrics(same);
  }

  Future<String> _fetchLyrics(OnlineSong song) async {
    if (cit?.isOwn(song) ?? false) return _lyricsByName(song);
    if (song.pluginSource?.scripted == true) {
      final source = _pluginSource(song);
      if (source == null || subscriptions == null) {
        throw MusicSearchException(tr('请先重新安装该音源插件。'));
      }
      return scripts.lyrics(source, song);
    }
    song = _reachable(song);
    final lx = _lxOverride(song);
    if (lx != null) {
      final content = await scripts.lxLyrics(lx, _lxPlatform(lx, song), song);
      if (content != null && content.isNotEmpty) return content;
    }
    if (song.provider.gateway != null) {
      final body = await plugin.lyrics(song, source: _pluginSource(song));
      return encodeLyrics(_text(body['lyric']), _text(body['tlyric']));
    }
    if (song.provider == MusicProvider.netease) {
      try {
        final body = await _request(
          neteaseRequest('/api/song/lyric/v1', {
            'id': song.id,
            'cp': false,
            'tv': 0,
            'lv': 0,
            'rv': 0,
            'kv': 0,
            'yv': 0,
            'ytv': 0,
            'yrv': 0,
          }),
        );
        if (_number(body['code']) == 200) {
          final timed = _text(_object(body['yrc'])['lyric']);
          final original = timed.trim().isNotEmpty
              ? timed
              : _text(_object(body['lrc'])['lyric']);
          if (original.trim().isEmpty && (body['pureMusic'] == true || body['nolyric'] == true)) return pureMusicLyric;
          if (original.trim().isNotEmpty) {
            return encodeLyrics(
              original,
              _text(_object(body['tlyric'])['lyric']),
            );
          }
        }
      } on MusicSearchException catch (_) {}
      final body = await _request(
        neteaseRequest('/api/song/lyric', {
          'id': song.id,
          'tv': -1,
          'lv': -1,
          'rv': -1,
          'kv': -1,
          '_nmclfl': 1,
        }),
      );
      if (_number(body['code']) != 200) {
        throw MusicSearchException(tr('网易云歌词读取失败。'));
      }
      final original = _text(_object(body['lrc'])['lyric']);
      final translated = _text(_object(body['tlyric'])['lyric']);
      return encodeLyrics(original, translated);
    }
    final body = await _request(
      _gateway(
        '/v1/search',
        {
          'album_audio_id': song.albumAudioId.isEmpty ? '0' : song.albumAudioId,
          'appid': '1005',
          'clientver': '20489',
          'duration': '0',
          'hash': song.hash,
          'keyword': '${song.title} ${song.artist}',
          'lrctxt': '1',
          'man': 'no',
        },
        host: 'lyrics.kugou.com',
        clear: true,
      ),
    );
    final candidate = _items(body['candidates']).firstOrNull;
    if (candidate == null) return '';
    final result = await _request(
      _gateway('/download', {
        'ver': '1',
        'client': 'android',
        'id': _text(candidate['id']),
        'accesskey': _text(candidate['accesskey']),
        'fmt': 'lrc',
        'charset': 'utf8',
      }, host: 'lyrics.kugou.com'),
    );
    return utf8.decode(base64Decode(_text(result['content'])));
  }

  @override
  Future<SearchPage> searchCit(MusicProvider provider, String keyword) {
    final value = keyword.trim();
    final source = cit;
    if (value.isEmpty || value.length > 200) throw MusicSearchException(tr('请输入 1–200 字的关键词。'));
    if (source == null) throw MusicSearchException(tr('Cit 音源暂未开放'));
    return source.search(provider, value);
  }

  @override
  Future<SearchPage> search(
    MusicProvider provider,
    String keyword,
    int page,
  ) async {
    keyword = keyword.trim();
    if (keyword.isEmpty || keyword.length > 200 || page < 1) {
      throw MusicSearchException(tr('请输入 1–200 字的关键词。'));
    }
    if (provider == biliMusicProvider) return bili.search(keyword, page);
    if (provider.gateway != null) {
      final source = subscriptions?.sources
          .where((item) => item.id == provider.sourceId)
          .firstOrNull;
      if (subscriptions != null && source == null) {
        throw MusicSearchException(tr('内置订阅已停用，请先在订阅管理中启用。'));
      }
      return _searchPlugin(provider, source, keyword, page);
    }
    try {
      final response = await _transport(
        provider == MusicProvider.netease
            ? _neteaseRequest(keyword, page)
            : _kugouRequest(keyword, page),
      );
      return provider == MusicProvider.netease
          ? _neteasePage(response, page)
          : _kugouPage(response, page);
    } on MusicSearchException {
      rethrow;
    } on TimeoutException {
      throw MusicSearchException(tr('搜索超时，请稍后重试。'));
    } on IOException {
      throw MusicSearchException(tr('无法连接音乐平台，请检查网络后重试。'));
    } on FormatException {
      throw MusicSearchException(tr('音乐平台响应格式异常，请稍后重试。'));
    }
  }

  static const _hotSearchLimit = 12;
  static const _suggestionLimit = 8;

  /// Recommendations are an enhancement, not part of search: a disabled or
  /// scripted source simply yields no words instead of raising an error.
  ({bool enabled, MusicPluginSource? source}) _recommendationSource(
    MusicProvider provider,
    MusicPluginSource? source,
    String capability,
  ) {
    MusicPluginSource? resolved = source;
    if (resolved == null && provider.gateway != null && subscriptions != null) {
      resolved = subscriptions!.sources
          .where((item) => item.id == provider.sourceId)
          .firstOrNull;
      if (resolved == null) return (enabled: false, source: null);
    }
    if (resolved == null) return (enabled: true, source: null);
    if (resolved.scripted || !resolved.capabilities.contains(capability)) {
      return (enabled: false, source: null);
    }
    return (enabled: true, source: resolved);
  }

  @override
  Future<List<String>> hotSearches(
    MusicProvider provider, {
    MusicPluginSource? source,
  }) async {
    try {
      final official = await _officialHotSearches(provider);
      if (official != null) return _recommendationWords(official, limit: _hotSearchLimit);
      final resolved = _recommendationSource(provider, source, 'hotSearch');
      if (!resolved.enabled) return const [];
      final body = await plugin.request('music/hotSearch', {
        'platform': provider.gateway!,
      }, source: resolved.source);
      if (_number(body['code']) != 200) return const [];
      return _recommendationWords(
        _items(body['list']).map((item) => _text(item['word'])),
        limit: _hotSearchLimit,
      );
    } on Exception {
      return const [];
    }
  }

  /// 平台自己的热搜；不是直接连平台的来源给 null。
  Future<Iterable<String>?> _officialHotSearches(MusicProvider provider) async {
    switch (provider) {
      case biliMusicProvider:
        return bili.client.hotSearchWords();
      case MusicProvider.netease:
        final body = await neteaseApi('/api/hotsearchlist/get', const {}, weapi: true);
        return _items(body['data']).map((item) => _text(item['searchWord']));
      case MusicProvider.kugou:
        final body = await kugouApi('/api/v3/search/hot_tab', const {
          'navid': '1',
          'plat': '2',
        }, router: 'msearch.kugou.com');
        final list = _items(_object(body['data'])['list']).firstOrNull;
        return _items(list?['keywords']).map((item) => _text(item['keyword']));
      default:
        return null;
    }
  }

  /// 平台自己的联想词；不是直接连平台的来源给 null。
  Future<Iterable<String>?> _officialSuggestions(MusicProvider provider, String keyword) async {
    switch (provider) {
      case biliMusicProvider:
        return bili.suggestions(keyword);
      case MusicProvider.netease:
        final body = await neteaseApi('/api/search/suggest/keyword', {'s': keyword}, weapi: true);
        return _items(_object(body['result'])['allMatch']).map((item) => _text(item['keyword']));
      case MusicProvider.kugou:
        final body = await kugouApi('/v2/getSearchTip', {
          'keyword': keyword,
          'AlbumTipCount': '10',
          'CorrectTipCount': '10',
          'MVTipCount': '10',
          'MusicTipCount': '10',
          'radiotip': '1',
        }, router: 'searchtip.kugou.com');
        return _items(body['data']).expand((group) => _items(group['RecordDatas'])).map((item) => _text(item['HintInfo']));
      default:
        return null;
    }
  }

  @override
  Future<List<String>> searchSuggestions(
    MusicProvider provider,
    String keyword, {
    MusicPluginSource? source,
  }) async {
    final value = keyword.trim();
    if (value.isEmpty || value.length > 200) return const [];
    try {
      final official = await _officialSuggestions(provider, value);
      if (official != null) return _recommendationWords(official, limit: _suggestionLimit);
      final resolved = _recommendationSource(provider, source, 'suggest');
      if (!resolved.enabled) return const [];
      final body = await plugin.request('music/suggest', {
        'platform': provider.gateway!,
        'keyword': value,
      }, source: resolved.source);
      if (_number(body['code']) != 200) return const [];
      final songs = _items(body['songs']).map((item) {
        final title = _text(item['title']).trim();
        final artist = _text(item['artist']).trim();
        return artist.isEmpty ? title : '$title $artist';
      });
      final singers = _items(
        body['singers'],
      ).map((item) => _text(item['name']));
      final albums = _items(body['albums']).map((item) => _text(item['name']));
      return _recommendationWords([
        ...songs,
        ...singers,
        ...albums,
      ], limit: _suggestionLimit);
    } on Exception {
      return const [];
    }
  }

  static List<String> _recommendationWords(
    Iterable<String> words, {
    required int limit,
  }) => words
      .map((word) => word.trim())
      .where((word) => word.isNotEmpty && word.length <= 200)
      .toSet()
      .take(limit)
      .toList(growable: false);

  @override
  Future<SearchPage> searchPlugin(
    MusicPluginSource source,
    String keyword,
    int page,
  ) {
    if (keyword.trim().isEmpty || keyword.length > 200 || page < 1) {
      throw MusicSearchException(tr('请输入 1–200 字的关键词。'));
    }
    final provider =
        MusicProvider.values
            .where((item) => item.gateway == source.platform)
            .firstOrNull ??
        MusicProvider.gatewayKugou;
    final reference =
        _pluginSource(
          OnlineSong(
            provider: provider,
            id: '',
            title: '',
            artist: '',
            pluginSource: source,
          ),
        ) ??
        source;
    if (!reference.capabilities.contains('search')) {
      throw MusicSearchException(tr('该插件不支持歌曲搜索。'));
    }
    if (reference.scripted) {
      if (subscriptions == null) {
        throw MusicSearchException(tr('音源脚本引擎未初始化。'));
      }
      return scripts.search(reference, keyword.trim(), page);
    }
    if (reference.platform == 'all') {
      return _searchAggregatePlugin(reference, keyword.trim(), page);
    }
    return _searchPlugin(provider, reference, keyword.trim(), page);
  }

  Future<SearchPage> _searchAggregatePlugin(
    MusicPluginSource source,
    String keyword,
    int page,
  ) async {
    final pages = <SearchPage>[];
    Object? failure;
    for (final platform in source.supportedPlatforms) {
      final provider = MusicProvider.values.firstWhere(
        (item) => item.gateway == platform,
      );
      try {
        pages.add(await _searchPlugin(provider, source, keyword, page));
      } on Exception catch (error) {
        failure = error;
      }
    }
    if (pages.isEmpty && failure != null) throw failure;
    return SearchPage(
      songs: pages.expand((entry) => entry.songs).toList(),
      hasMore: pages.any((entry) => entry.hasMore),
    );
  }

  Future<SearchPage> _searchPlugin(
    MusicProvider provider,
    MusicPluginSource? source,
    String keyword,
    int page,
  ) async {
    // 插件引擎里选「B站」也直接搜 B 站，不走聚合音源
    if (provider == biliMusicProvider) return bili.search(keyword, page);
    final body = await plugin.request('music/search', {
      'platform': provider.gateway!,
      'keyword': keyword,
      'page': '$page',
      'limit': '$pageSize',
    }, source: source);
    if (_number(body['code']) != 200) {
      throw MusicSearchException(tr('音源服务未返回搜索结果。'));
    }
    final songs = _items(body['data'])
        .map(
          (item) => OnlineSong(
            provider: provider,
            id: _text(item['id']).isNotEmpty
                ? _text(item['id'])
                : _text(item['songId']),
            title: _text(item['title']),
            artist: _text(item['artist']),
            album: _text(item['album']),
            albumAudioId: _text(item['album_audio_id']),
            artwork: _text(item['artwork']),
            pluginSource: source,
            pluginData: item,
          ),
        )
        .where((song) => song.id.isNotEmpty && song.title.isNotEmpty)
        .toList();
    return SearchPage(
      songs: songs,
      hasMore: songs.isNotEmpty && body['isEnd'] == false,
    );
  }

  CatalogRequest _neteaseRequest(String keyword, int page) {
    const path = '/api/search/get';
    return neteaseRequest(path, {
      's': keyword,
      'type': 1,
      'limit': pageSize,
      'offset': (page - 1) * pageSize,
    });
  }

  CatalogRequest neteaseRequest(String path, Map<String, dynamic> payload) {
    final cookies = <String, String>{
      'os': 'pc',
      'appver': '3.1.17.204416',
      'deviceId': accounts.neteaseDevice,
      'osver': 'Microsoft-Windows-10-Professional-build-19045-64bit',
      'channel': 'netease',
      '__remember_me': 'true',
      'ntes_kaola_ad': '1',
      '_ntes_nuid': accounts.neteaseDevice,
      ...accounts.netease,
    };
    if ((cookies['MUSIC_U'] ?? '').isNotEmpty) cookies.remove('MUSIC_A');
    final data = jsonEncode({
      ...payload,
      'e_r': false,
      'header': {
        ...cookies,
        'os': 'pc',
        'appver': '3.1.17.204416',
        'versioncode': '140',
        'buildver': '${_clock() ~/ 1000}',
        'resolution': '1920x1080',
        'requestId': '${_clock()}_0',
      },
    });
    final digest = md5.convert(
      utf8.encode('nobody${path}use${data}md5forencrypt'),
    );
    final encrypted = Encrypter(
      AES(Key.fromUtf8('e82ckenh8dichen8'), mode: AESMode.ecb),
    ).encrypt('$path-36cd479b6b5-$data-36cd479b6b5-$digest');
    final params = encrypted.bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join()
        .toUpperCase();
    return CatalogRequest(
      Uri.https(
        'interface.music.163.com',
        path.replaceFirst('/api/', '/eapi/'),
      ),
      headers: {
        'Referer': 'https://music.163.com/',
        'User-Agent': 'Mozilla/5.0',
        'Cookie': cookies.entries
            .map((entry) => '${entry.key}=${entry.value}')
            .join('; '),
        'Content-Type': 'application/x-www-form-urlencoded',
      },
      body: Uri(queryParameters: {'params': params}).query,
    );
  }

  CatalogRequest _kugouRequest(String keyword, int page) {
    final now = '${_clock()}';
    final parameters = {
      'keyword': keyword,
      'page': '$page',
      'pagesize': '$pageSize',
      'platform': 'WebFilter',
      'appid': '1014',
      'srcappid': '2919',
      'clientver': '20000',
      'clienttime': now,
      'mid': now,
      'uuid': now,
      'dfid': '-',
    };
    final keys = parameters.keys.toList()..sort();
    final text = keys.map((key) => '$key=${parameters[key]}').join();
    const salt = 'NVPh5oo715z5DIWAeQlhMDsWXXQV4hwt';
    parameters['signature'] = md5
        .convert(utf8.encode('$salt$text$salt'))
        .toString();
    return CatalogRequest(
      Uri.https('songsearch.kugou.com', '/song_search_v2', parameters),
      headers: {
        'User-Agent': 'Mozilla/5.0',
        'Referer': 'https://www.kugou.com/',
      },
    );
  }

  SearchPage _neteasePage(Map<String, dynamic> body, int page) {
    if (body['code'] != 200) {
      throw MusicSearchException(tr('网易云暂未返回搜索结果，请稍后重试。'));
    }
    final result = _object(body['result']);
    final songs = _items(result['songs'])
        .map((song) {
          final artists = _items(song['artists'] ?? song['ar']);
          final album = _object(song['album'] ?? song['al']);
          return OnlineSong(
            provider: MusicProvider.netease,
            id: _text(song['id']),
            title: _text(song['name']),
            artist: artists.map((artist) => _text(artist['name'])).join(' / '),
            album: _text(album['name']),
            artwork: neteaseAlbumArtwork(album),
          );
        })
        .where((song) => song.id.isNotEmpty && song.title.isNotEmpty)
        .toList();
    final count = _number(result['songCount']);
    return SearchPage(
      songs: songs,
      hasMore:
          songs.isNotEmpty &&
          (count == null ? songs.length == pageSize : page * pageSize < count),
    );
  }

  SearchPage _kugouPage(Map<String, dynamic> body, int page) {
    if (_number(body['status']) != 1 ||
        (_number(body['error_code']) ?? 0) != 0) {
      throw MusicSearchException(tr('酷狗暂未返回搜索结果，请稍后重试。'));
    }
    final result = _object(body['data']);
    final songs = _items(result['lists'] ?? result['info'])
        .map((song) {
          final hash = _text(song['FileHash'] ?? song['hash']).toLowerCase();
          return OnlineSong(
            provider: MusicProvider.kugou,
            id: _text(song['Audioid'] ?? song['audio_id'] ?? hash),
            hash: hash,
            title: _clean(_text(song['SongName'] ?? song['songname'])),
            artist: _clean(_text(song['SingerName'] ?? song['singername'])),
            album: _clean(_text(song['AlbumName'] ?? song['album_name'])),
            artwork: _text(
              song['Image'] ?? song['img'] ?? song['album_img'],
            ).replaceAll('{size}', '400'),
            albumId: _text(song['AlbumID'] ?? song['album_id']),
            albumAudioId: _text(
              song['MixSongID'] ??
                  song['mixsongid'] ??
                  song['album_audio_id'] ??
                  song['ID'],
            ),
          );
        })
        .where(
          (song) =>
              RegExp(r'^[a-f0-9]{32}$').hasMatch(song.hash) &&
              song.title.isNotEmpty,
        )
        .toList();
    final count = _number(result['total']);
    return SearchPage(
      songs: songs,
      hasMore:
          songs.isNotEmpty &&
          (count == null ? songs.length == pageSize : page * pageSize < count),
    );
  }

  Future<ResolvedAudio> _resolvePlugin(
    OnlineSong song,
    String preferred,
    bool download,
  ) async {
    preferred =
        const {
          'standard': '128k',
          'higher': '192k',
          'exhigh': '320k',
          'lossless': 'flac',
          'hires': 'hires',
        }[preferred] ??
        preferred;
    final choices = <String>{
      preferred,
      if (!download) ...['hires', 'flac', '320k', '128k'],
    };
    for (final quality in choices) {
      final body = await plugin.request('music/url', {
        'source': song.provider.gateway!,
        'musicId': song.id,
        'quality': BuiltinMusicPlugin.quality(quality),
      }, source: _pluginSource(song));
      if (_number(body['code']) != 200 ||
          body['freeTrialInfo'] != null ||
          (_number(body['is_free_part']) ?? 0) > 0) {
        continue;
      }
      final uri = Uri.tryParse(_text(body['url']));
      if (uri == null ||
          !['http', 'https'].contains(uri.scheme) ||
          uri.host.isEmpty ||
          uri.userInfo.isNotEmpty) {
        continue;
      }
      final returnedQuality = _text(body['quality']);
      final actual = returnedQuality.isEmpty
          ? quality
          : const {
                  'standard': '128k',
                  'higher': '192k',
                  'exhigh': '320k',
                  'lossless': 'flac',
                  'flac24bit': 'hires',
                }[returnedQuality] ??
                returnedQuality;
      if (!const ['128k', '192k', '320k', 'flac', 'hires'].contains(actual) ||
          download && actual != quality) {
        continue;
      }
      return ResolvedAudio(
        uri,
        actual,
        size: _number(body['size']) ?? 0,
        format: _text(body['format']),
        checksum: _text(body['md5']),
      );
    }
    throw AudioUnavailableException(tr('音源服务未返回可用的完整音频。'));
  }

  Future<SearchVideoPage> searchVideos(
    MusicProvider provider,
    String keyword,
    int page,
  ) async {
    keyword = keyword.trim();
    if (keyword.isEmpty || keyword.length > 200 || page < 1) {
      throw MusicSearchException(tr('请输入 1–200 字的关键词。'));
    }
    if (provider == biliMusicProvider) {
      final found = await bili.searchVideos(keyword, page);
      return SearchVideoPage([
        for (final video in found.videos)
          MusicVideo(
            provider: provider,
            id: video.bvid,
            title: video.title,
            artist: video.upName,
            artwork: normalizeUrl(video.cover),
          ),
      ], found.hasMore);
    }
    final netease = provider == MusicProvider.netease;
    final body = netease
        ? await neteaseApi('/api/search/get', {
            's': keyword,
            'type': 1004,
            'limit': pageSize,
            'offset': (page - 1) * pageSize,
          })
        : await kugouApi('/v1/search/mv', {
            'albumhide': '0',
            'iscorrection': '1',
            'keyword': keyword,
            'nocollect': '0',
            'page': '$page',
            'pagesize': '$pageSize',
            'platform': 'AndroidFilter',
          }, router: 'complexsearch.kugou.com');
    if (netease ? _number(body['code']) != 200 : _number(body['status']) != 1) {
      throw MusicSearchException(netease ? tr('网易云暂未返回搜索结果，请稍后重试。') : tr('酷狗暂未返回搜索结果，请稍后重试。'));
    }
    final result = _object(body[netease ? 'result' : 'data']);
    final videos = [
      for (final item in _items(result[netease ? 'mvs' : 'lists']))
        netease
            ? MusicVideo(
                provider: provider,
                id: _text(item['id']),
                title: _text(item['name']),
                artist: _text(item['artistName']),
                artwork: neteaseAlbumArtwork({'picUrl': item['cover'] ?? item['imgurl16v9'] ?? item['imgurl']}),
              )
            : MusicVideo(
                provider: provider,
                id: _text(item['MvHash']).toLowerCase(),
                title: _clean(_text(item['MvName'])),
                artist: _clean(_text(item['SingerName'])),
                artwork: _kugouVideoCover(_text(item['Pic'])),
              ),
    ].where((video) => video.id.isNotEmpty && video.title.isNotEmpty).toList();
    final total = _number(result[netease ? 'mvCount' : 'total']) ?? 0;
    return SearchVideoPage(videos, videos.isNotEmpty && page * pageSize < total);
  }

  /// 酷狗只给文件名，前 8 位是日期，也是目录名。
  static String _kugouVideoCover(String name) =>
      RegExp(r'^\d{8}\w*\.\w+$').hasMatch(name) ? 'https://imge.kugou.com/mvhdpic/480/${name.substring(0, 8)}/$name' : '';

  /// 酷狗取播放地址时要带的校验值。
  String _kugouKey(String hash) {
    final lite = accounts.platform == 1;
    final salt = lite ? '185672dd44712f60bb1736df5a377e82' : '57ae12eb6890223e355ccfcb74edf70d';
    return md5
        .convert(utf8.encode('$hash$salt${lite ? 3116 : 1005}$_mid${accounts.kugou()['userid'] ?? '0'}'))
        .toString();
  }

  /// B 站的视频不在这里取地址，由视频页播放。
  Future<Uri> videoUrl(MusicVideo video) async {
    if (video.provider == biliMusicProvider) {
      throw MusicSearchException(tr('MV 服务未返回可播放的视频。'));
    }
    final String url;
    if (video.provider == MusicProvider.netease) {
      final body = await neteaseApi('/api/song/enhance/play/mv/url', {'id': video.id, 'r': 1080}, weapi: true);
      url = _text(_object(body['data'])['url']);
    } else {
      final body = await kugouApi('/v2/interface/index', {
        'backupdomain': '1',
        'cmd': '123',
        'ext': 'mp4',
        'ismp3': '0',
        'hash': video.id,
        'pid': '1',
        'type': '1',
        'key': _kugouKey(video.id),
      }, router: 'trackermv.kugou.com');
      url = _text(_object(_object(body['data'])[video.id])['downurl']);
    }
    final uri = Uri.tryParse(url);
    if (uri == null ||
        !['https', 'http'].contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw MusicSearchException(tr('MV 服务未返回可播放的视频。'));
    }
    return uri;
  }

  static Map<String, dynamic> _object(Object? value) =>
      value is Map<String, dynamic> ? value : const {};
  static List<Map<String, dynamic>> _items(Object? value) =>
      value is List ? value.whereType<Map<String, dynamic>>().toList() : [];
  static String _text(Object? value) => value?.toString() ?? '';
  static int? _number(Object? value) => int.tryParse(_text(value));
  static String _clean(String value) =>
      value.replaceAll(RegExp(r'</?em>', caseSensitive: false), '');
}

class _NativeAudioChoices {
  const _NativeAudioChoices(this.choices, this.checkSession);
  final Map<String, String> choices;
  final void Function() checkSession;
}
