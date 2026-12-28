import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../i18n/app_language.dart';
import '../i18n/tr.dart';
import 'cloud_public.dart';
import 'cloud_thumb_cache.dart';

/// 云存储 / 赞赏 / 森空岛绑定接口（桌面端）。
///
/// 请求发到 player.nekoh2o.top，带本站账号的 Bearer token；对象直传地址是
/// 雨云 ROS 域名，不带 token。
class CloudException implements Exception {
  const CloudException(
    this.code,
    this.message, {
    this.needSkland = false,
    this.quotaReason,
    this.resetAt = 0,
  });
  final int code;
  final String message;
  final bool needSkland;

  /// 额度不够时是 five（5 小时）、week（每周）或 site（本站本月），其余为空。
  final String? quotaReason;
  final int resetAt;
  @override
  String toString() => message;
}

class CloudFile {
  const CloudFile({
    required this.id,
    required this.name,
    required this.size,
    required this.category,
    required this.createdAt,
    this.publicId = '',
    this.savedFrom = '',
    this.thumb = '',
  });
  final String id;
  final String name;
  final int size;
  final String category;
  final int createdAt;

  /// 公开在文件库里的编号，没公开时为空。
  final String publicId;

  /// 转存来的文件从哪来，自己上传的为空。转存的不占空间，也不能再公开。
  final String savedFrom;

  /// 缩略图的地址，只有路径；没有时为空。
  final String thumb;

  factory CloudFile.fromJson(Map<String, dynamic> json) => CloudFile(
    id: '${json['id']}',
    name: '${json['name'] ?? ''}',
    size: (json['size'] as num?)?.toInt() ?? 0,
    category: '${json['category'] ?? ''}',
    createdAt: (json['created_at'] as num?)?.toInt() ?? 0,
    publicId: '${json['public_id'] ?? ''}',
    savedFrom: '${json['source_via'] ?? ''}',
    thumb: CloudThumbCache.sitePath(json['thumb']),
  );
}

int _int(Object? value) => (value as num?)?.toInt() ?? 0;

Map<String, dynamic> _map(Object? value) =>
    value is Map<String, dynamic> ? value : const {};

class CloudTier {
  const CloudTier({
    required this.id,
    required this.label,
    required this.price,
    this.originalPrice,
    required this.storageBytes,
    required this.fiveBytes,
    required this.weekBytes,
    this.weekCardDays = 0,
    this.storageNote = '',
    this.trafficNote = '',
    this.expiresAt = 0,
    this.fileLimits,
  });
  final String id;
  final String label;

  /// 现在要付的价格；打折时 [originalPrice] 是原价，不打折是空。
  final num price;
  final num? originalPrice;
  final int storageBytes;
  final int fiveBytes;
  final int weekBytes;

  /// 每隔多少天送一张每周重置卡，0 表示不送。
  final int weekCardDays;

  /// 数字的来历，例如“= 免费 × 3.25”。
  final String storageNote;
  final String trafficNote;
  final int expiresAt;

  /// 单个视频、图片、音乐、自定义文件的大小上限，0 表示不限；服务器没给时为空。
  final List<int>? fileLimits;

  bool get free => id == 'free';

  static const _limitKeys = ['maxVideo', 'maxImage', 'maxAudio', 'maxCustom'];

  factory CloudTier.fromJson(String id, Map<String, dynamic> json) {
    final notes = _map(json['notes']);
    return CloudTier(
      id: id,
      label: '${json['label'] ?? id}',
      price: (json['price'] as num?) ?? 0,
      originalPrice: json['originalPrice'] as num?,
      storageBytes: _int(json['storageBytes']),
      fiveBytes: _int(json['fiveBytes']),
      weekBytes: _int(json['weekBytes'] ?? json['trafficBytes']),
      weekCardDays: _int(json['weekCardDays']),
      storageNote: '${notes['storage'] ?? ''}',
      trafficNote: '${notes['traffic'] ?? ''}',
      expiresAt: _int(json['expiresAt']),
      fileLimits: _limitKeys.every(json.containsKey) ? [for (final key in _limitKeys) _int(json[key])] : null,
    );
  }
}

/// 赞赏的几个档位，和正在进行的打折活动。
class CloudPricing {
  const CloudPricing(this.tiers, [this.discount]);
  final List<CloudTier> tiers;
  final CloudDiscount? discount;
}

class CloudDiscount {
  const CloudDiscount(this.name, this.percent, this.until);
  final String name;

  /// 付原价的百分之几，80 就是 8 折。
  final num percent;
  final int until;

  static CloudDiscount? parse(Object? json) => switch (json) {
    {'name': final String name, 'percent': final num percent} when percent > 0 && percent < 100 => CloudDiscount(
      name,
      percent,
      _int(json['until']),
    ),
    _ => null,
  };

  static String _number(num value) => value.toStringAsFixed(1).replaceFirst('.0', '');

  /// 中文写「8 折」，别的语言写便宜了多少。
  String get label => AppLanguage.currentTag.startsWith('zh')
      ? tr('{fold} 折', {'fold': _number(percent / 10)})
      : tr('便宜 {off}%', {'off': _number(100 - percent)});
}

class CloudMeter {
  const CloudMeter(this.used, this.limit, [this.resetAt = 0]);
  final int used;
  final int limit;
  final int resetAt;

  factory CloudMeter.fromJson(Object? json) {
    final map = _map(json);
    return CloudMeter(_int(map['used']), _int(map['limit']), _int(map['resetAt']));
  }
}

/// 账号当前的额度、重置卡和每日任务。
class CloudState {
  const CloudState({
    required this.tier,
    required this.storage,
    required this.files,
    required this.fileLimit,
    required this.five,
    required this.extra,
    required this.week,
    required this.available,
    required this.sitePaused,
    required this.borrowMax,
    required this.borrowBytes,
    required this.borrowHours,
    required this.borrowDays,
    required this.fiveCards,
    required this.weekCards,
    this.gifts = const {},
    this.received,
    required this.tasks,
  });

  final CloudTier tier;
  final CloudMeter storage;
  final int files;
  final int fileLimit;
  final CloudMeter five;
  final CloudMeter extra;
  final CloudMeter week;
  final int available;
  final bool sitePaused;
  final int borrowMax;
  final int borrowBytes;
  final int borrowHours;
  final int borrowDays;
  final int fiveCards;
  final int weekCards;

  /// 哪几种卡（five、week）里有节日送的；老服务器不说。
  final Set<String> gifts;

  /// 领过哪些节日的礼物，如 newyear2027，卡用掉了也在里面；老服务器不说，是 null。
  final Set<String>? received;
  final CloudTasks tasks;

  factory CloudState.fromJson(Map<String, dynamic> json) {
    final tier = _map(json['tier']);
    final storage = _map(json['storage']);
    final borrow = _map(json['borrow']);
    final cards = _map(json['cards']);
    return CloudState(
      tier: CloudTier.fromJson('${tier['id'] ?? 'free'}', tier),
      storage: CloudMeter.fromJson(storage),
      files: _int(storage['files']),
      fileLimit: _int(storage['fileLimit']),
      five: CloudMeter.fromJson(json['five']),
      extra: CloudMeter.fromJson(json['extra']),
      week: CloudMeter.fromJson(json['week']),
      available: _int(json['available']),
      sitePaused: json['sitePaused'] == true,
      borrowMax: _int(borrow['max']),
      borrowBytes: _int(borrow['bytes']),
      borrowHours: _int(borrow['hours']),
      borrowDays: _int(borrow['days']),
      fiveCards: _int(cards['five']),
      weekCards: _int(cards['week']),
      gifts: {
        if (cards['items'] case final List<Object?> items)
          for (final card in items.whereType<Map<String, dynamic>>())
            if ('${card['source']}'.startsWith('gift:')) '${card['kind']}',
      },
      received: switch (cards['gifts']) {
        final List<Object?> names => {for (final name in names) '$name'},
        _ => null,
      },
      tasks: CloudTasks.fromJson(_map(json['tasks'])),
    );
  }
}

/// 每日、每周任务的进度。[weekNeed] 是 0 说明服务器还没有每周任务。
class CloudTasks {
  const CloudTasks({
    this.checkedIn = false,
    this.transferred = false,
    this.listenSeconds = 0,
    this.listenNeed = 0,
    this.todayDone = false,
    this.points = 0,
    this.weekNeed = 0,
    this.weekDone = false,
    this.ahead = false,
    this.weekEndsAt = 0,
    this.weeks = 0,
    this.weeksNeed = 0,
    this.hidden = false,
    this.inviteCode = '',
    this.invited = 0,
    this.waiting = 0,
    this.canEnterInvite = false,
  });

  final bool checkedIn;
  final bool transferred;
  final int listenSeconds;
  final int listenNeed;
  final bool todayDone;
  final int points;
  final int weekNeed;
  final bool weekDone;

  /// 靠邀请提前进了下一周。
  final bool ahead;
  final int weekEndsAt;
  final int weeks;
  final int weeksNeed;
  final bool hidden;
  final String inviteCode;
  final int invited;

  /// 邀请成功、还在排队生效的人数。
  final int waiting;
  final bool canEnterInvite;

  bool get listened => listenNeed > 0 && listenSeconds >= listenNeed;

  factory CloudTasks.fromJson(Map<String, dynamic> json) {
    final listen = _map(json['listen']);
    final week = _map(json['week']);
    final weeks = _map(json['weeks']);
    final invite = _map(json['invite']);
    return CloudTasks(
      checkedIn: json['checkin'] == true,
      transferred: json['transfer'] == true,
      listenSeconds: _int(listen['seconds']),
      listenNeed: _int(listen['need']),
      todayDone: _map(json['today'])['done'] == true,
      points: _int(week['points']),
      weekNeed: _int(week['need']),
      weekDone: week['done'] == true,
      ahead: week['ahead'] == true,
      weekEndsAt: _int(week['endsAt']),
      weeks: _int(weeks['count']),
      weeksNeed: _int(weeks['need']),
      hidden: json['hidden'] == true,
      inviteCode: '${invite['code'] ?? ''}',
      invited: _int(invite['count']),
      waiting: _int(invite['waiting']),
      canEnterInvite: invite['canEnter'] == true,
    );
  }
}

class CloudShare {
  const CloudShare({
    required this.token,
    required this.name,
    required this.size,
    required this.direct,
    required this.url,
    required this.downloads,
    required this.maxDownloads,
    required this.expiresAt,
  });
  final String token;
  final String name;
  final int size;
  final bool direct;
  final String url;
  final int downloads;
  final int maxDownloads;
  final int expiresAt;
}

/// 别人分享给我的文件。
class SharedCloudFile {
  const SharedCloudFile(this.token, this.name, this.size, this.category, {this.wallpaper});
  final String token;
  final String name;
  final int size;
  final String category;

  /// 是壁纸时才有，可以直接存进壁纸库。
  final CloudWallpaper? wallpaper;
}

/// 云端的一张壁纸。[fileId] 只有自己传的才有。
class CloudWallpaper {
  const CloudWallpaper({
    this.id = '',
    this.fileId = '',
    this.name = '',
    this.size = 0,
    this.video = false,
    this.width = 0,
    this.height = 0,
    this.duration = 0,
    this.thumb = '',
    this.shared = false,
    this.label = '',
    this.labelId = 0,
    this.newLabel,
  });
  final String id;
  final String fileId;
  final String name;
  final int size;
  final bool video;
  final int width;
  final int height;
  final int duration;
  final String thumb;

  /// 自己传的，正在分享。
  final bool shared;

  /// 分享时选的分类，没分类是空的。
  final String label;
  final int labelId;
  final NewCategory? newLabel;

  factory CloudWallpaper.fromJson(Map<String, dynamic> json) => CloudWallpaper(
    id: '${json['id'] ?? ''}',
    fileId: '${json['fileId'] ?? ''}',
    name: '${json['name'] ?? ''}',
    size: _int(json['size']),
    video: json['kind'] == 'video',
    width: _int(json['width']),
    height: _int(json['height']),
    duration: _int(json['duration']),
    thumb: '${json['thumb'] ?? ''}',
    shared: json['shared'] == true,
    // 打开分享时只有名字
    label: json['label'] is String ? json['label'] as String : '${_map(json['label'])['name'] ?? ''}',
    labelId: _int(_map(json['label'])['id']),
    newLabel: NewCategory.parse(json['newLabel']),
  );
}

/// 一段下载许可：链接只能取 [start]..[end] 这一段。
class CloudChunk {
  const CloudChunk(this.url, this.range, this.start, this.end, this.size);
  final String url;
  final String range;
  final int start;
  final int end;
  final int size;
}

class CloudNotice {
  const CloudNotice(this.title, this.body, this.createdAt, {required this.read});
  final String title;
  final String body;
  final int createdAt;
  final bool read;
}

class CloudOrder {
  const CloudOrder({
    required this.id,
    required this.tier,
    required this.months,
    required this.status,
    required this.amount,
    required this.createdAt,
    this.hasReceipt = false,
    this.rejectReason = '',
  });
  final String id;
  final String tier;
  final int months;
  final String status;
  final num amount;
  final int createdAt;
  final bool hasReceipt;
  final String rejectReason;
}

class SklandTicket {
  const SklandTicket(this.sid, this.url);
  final String sid;
  final String url;
}

typedef WallpaperShare = ({String url, String label, int labelId, NewCategory? newLabel});
typedef WallpaperLabels = ({List<({int id, String name})> items, NewCategoryQuota? quota});

class CloudFilesClient {
  CloudFilesClient({
    required String Function() token,
    this.baseUrl = 'https://player.nekoh2o.top',
  }) : _token = token;

  final String baseUrl;
  static const _account = 'https://account.nekoh2o.top';
  static const partSize = 5 * 1024 * 1024;

  final String Function() _token;

  Future<Map<String, dynamic>> _json(
    String method,
    String path, {
    Map<String, dynamic>? body,
    List<int>? bytes,
    bool auth = true,
    bool guest = false,
    String? base,
  }) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final uri = Uri.parse('${base ?? baseUrl}$path');
      final request = await client.openUrl(method, uri);
      request.followRedirects = false;
      if (auth) {
        final value = _token();
        if (value.isEmpty && !guest) throw const CloudException(401, '请先登录 NekoPlayer 账号');
        if (value.isNotEmpty) request.headers.set(HttpHeaders.authorizationHeader, 'Bearer $value');
      }
      if (body != null) {
        request.headers.contentType = ContentType.json;
        request.write(jsonEncode(body));
      } else if (bytes != null) {
        request.headers.contentType = ContentType.binary;
        request.contentLength = bytes.length;
        request.add(bytes);
      }
      final response = await request.close();
      final received = <int>[];
      await for (final chunk in response) {
        received.addAll(chunk);
      }
      final text = utf8.decode(received, allowMalformed: true);
      if (text.isEmpty) {
        if (response.statusCode >= 400) {
          throw CloudException(response.statusCode, '请求失败（HTTP ${response.statusCode}）');
        }
        return {'code': 0};
      }
      // 服务器还没有这个接口时，回来的是网页
      if (text.trimLeft().startsWith('<')) {
        throw CloudException(response.statusCode, '服务器正在升级云存储，请稍后刷新。');
      }
      final decoded = jsonDecode(text);
      if (decoded is! Map<String, dynamic>) {
        throw const CloudException(500, '响应格式异常');
      }
      final code = (decoded['code'] as num?)?.toInt() ?? 0;
      if (code != 0 || response.statusCode >= 400) {
        throw CloudException(
          code != 0 ? code : response.statusCode,
          '${decoded['msg'] ?? decoded['message'] ?? '请求失败'}',
          needSkland: decoded['needSkland'] == true,
          quotaReason: code == 429 ? decoded['reason'] as String? : null,
          resetAt: _int(decoded['resetAt']),
        );
      }
      final data = decoded['data'];
      return data is Map<String, dynamic> ? data : decoded;
    } on SocketException {
      throw const CloudException(0, '无法连接服务器，请检查网络');
    } on HttpException {
      throw const CloudException(0, '连接中断，请重试');
    } on FormatException {
      throw const CloudException(500, '响应格式异常');
    } finally {
      client.close(force: true);
    }
  }

  /// 服务器还没升级到新额度规则时 [state] 为空。
  Future<({List<CloudFile> files, CloudState? state})> files() async {
    final body = await _json('GET', '/files');
    final data = body['data'];
    final state = body['state'];
    return (
      files: [
        if (data is List)
          for (final item in data)
            if (item is Map<String, dynamic>) CloudFile.fromJson(item),
      ],
      state: state is Map<String, dynamic> ? CloudState.fromJson(state) : null,
    );
  }

  Future<CloudState> state() async =>
      CloudState.fromJson(await _json('GET', '/cloud/state'));

  /// 预支 [count] 份 5 小时额度。
  Future<CloudState> borrow(int count) async => CloudState.fromJson(
    await _json('POST', '/cloud/borrow', body: {'count': count}),
  );

  /// [kind] 是 five 或 week。
  Future<CloudState> useCard(String kind) async =>
      CloudState.fromJson(await _json('POST', '/cloud/cards/$kind/use'));

  Future<CloudState> checkIn() async =>
      CloudState.fromJson(await _json('POST', '/cloud/checkin'));

  /// 上报又听了几秒歌；返回今天是不是已经听够。
  Future<bool> listen(int seconds) async {
    final data = await _json('POST', '/cloud/listen', body: {'seconds': seconds});
    final need = _int(data['need']);
    return need > 0 && _int(data['seconds']) >= need;
  }

  /// 返回 card、later 或空。
  Future<String> mark(String kind) async =>
      '${(await _json('POST', '/cloud/mark', body: {'kind': kind}))['gift'] ?? ''}';

  Future<CloudState> enterInvite(String code) async =>
      CloudState.fromJson(await _json('POST', '/cloud/invite', body: {'code': code}));

  Future<void> rename(String id, String name) async {
    await _json('PATCH', '/files/$id', body: {'name': name});
  }

  Future<List<CloudShare>> shares() async {
    final data = (await _json('GET', '/shares'))['data'];
    return [
      if (data is List)
        for (final item in data.whereType<Map<String, dynamic>>())
          CloudShare(
            token: '${item['token']}',
            name: '${item['name']}',
            size: _int(item['size']),
            direct: item['mode'] == 'direct',
            url: '$baseUrl${item['path']}',
            downloads: _int(item['downloads']),
            maxDownloads: _int(item['maxDownloads']),
            expiresAt: _int(item['expiresAt']),
          ),
    ];
  }

  Future<void> revokeShare(String token) async {
    await _json('DELETE', '/shares/$token');
  }

  Future<SharedCloudFile> shared(String token) async {
    final body = await _json('GET', '/cloud/shared/$token');
    return SharedCloudFile(
      token,
      '${body['name']}',
      _int(body['size']),
      '${body['category']}',
      wallpaper: switch (body['wallpaper']) {
        final Map<String, dynamic> info => CloudWallpaper.fromJson(info),
        _ => null,
      },
    );
  }

  // ---------- 壁纸 ----------

  /// 我存在云端的壁纸，包括别人分享给我的。
  Future<List<CloudWallpaper>> wallpapers() async {
    final items = (await _json('GET', '/cloud/wallpapers/mine'))['items'];
    return [
      if (items is List)
        for (final item in items.whereType<Map<String, dynamic>>()) CloudWallpaper.fromJson(item),
    ];
  }

  /// 把刚传好的文件登记成壁纸。[thumb] 是 64KB 以内的小图。
  Future<CloudWallpaper> addWallpaper(CloudWallpaper info, List<int>? thumb) async => CloudWallpaper.fromJson(
    await _json('POST', '/cloud/wallpapers/mine', body: {
      'fileId': info.fileId,
      'kind': info.video ? 'video' : 'image',
      'width': info.width,
      'height': info.height,
      'duration': info.duration,
      if (thumb != null) 'thumb': base64Encode(thumb),
    }),
  );

  /// 自己传的连文件一起删，别人分享来的只去掉自己这一条。
  Future<void> removeWallpaper(String id) async {
    await _json('DELETE', '/cloud/wallpapers/mine/$id');
  }

  /// 分享自己传的壁纸，返回链接。链接一直有效，直到取消；分享过的给的还是同一个。
  /// [label] 是空时不改分类；新建的要等审核。
  Future<WallpaperShare> shareWallpaper(String id, [CategoryChoice? label]) async {
    final data = await _json('POST', '/cloud/wallpapers/mine/$id/share', body: label == null
        ? null
        : label.fresh
        ? {'newLabel': label.newName}
        : {'label': int.tryParse(label.id) ?? 0});
    return (
      url: '$baseUrl${data['path']}',
      label: '${_map(data['label'])['name'] ?? ''}',
      labelId: _int(_map(data['label'])['id']),
      newLabel: NewCategory.parse(data['newLabel']),
    );
  }

  /// 分享壁纸时能选的分类。
  Future<WallpaperLabels> wallpaperLabels() async {
    final data = await _json('GET', '/cloud/wallpapers/labels');
    final items = data['items'];
    return (
      items: [
        if (items is List)
          for (final item in items.whereType<Map<String, dynamic>>()) (id: _int(item['id']), name: '${item['name']}'),
      ],
      quota: NewCategoryQuota.parse(data['newLabel']),
    );
  }

  /// 取消分享。链接打不开了，已经存过的人不受影响。
  Future<void> unshareWallpaper(String id) async {
    await _json('DELETE', '/cloud/wallpapers/mine/$id/share');
  }

  /// 把别人分享的壁纸存进自己的壁纸库，不占空间。
  Future<CloudWallpaper> saveWallpaper(String token) async =>
      CloudWallpaper.fromJson(await _json('POST', '/cloud/wallpapers/save', body: {'token': token}));

  /// 要一段下载许可。自己的文件传 [fileId]，别人的分享传 [shareToken]，
  /// 公开文件库里的传 [publicId]，壁纸库里的传 [wallpaperId]。
  Future<CloudChunk> chunk({
    String? fileId,
    String? shareToken,
    String? publicId,
    String? wallpaperId,
    required int offset,
  }) async {
    final body = await _json(
      'POST',
      wallpaperId != null
          ? '/cloud/wallpapers/mine/$wallpaperId/chunk'
          : publicId != null
          ? '/cloud/public/$publicId/chunk'
          : shareToken != null
          ? '/cloud/shared/$shareToken/chunk'
          : '/files/$fileId/chunk',
      body: {'offset': offset},
    );
    return CloudChunk(
      '${body['url']}',
      '${body['range']}',
      _int(body['start']),
      _int(body['end']),
      _int(body['size']),
    );
  }

  /// 公开文件库的一页，不登录也能看；登录了会标出自己的和转存过的。
  Future<PublicPage> publicFiles(PublicQuery query, String after) async {
    final params = {
      if (query.tag.isNotEmpty) 'tag': query.tag,
      if (query.text.isNotEmpty) 'q': query.text,
      'sort': query.hot ? 'hot' : 'new',
      if (after.isNotEmpty) 'after': after,
    };
    return PublicPage.fromJson(
      await _json('GET', '/cloud/public?${Uri(queryParameters: params).query}', guest: true),
    );
  }

  Future<List<PublicTag>> publicTags() async {
    final tags = (await _json('GET', '/cloud/public/tags', guest: true))['tags'];
    return [
      if (tags is List)
        for (final tag in tags.whereType<Map<String, dynamic>>()) PublicTag.fromJson(tag),
    ];
  }

  Future<MyPublic> myPublic() async =>
      MyPublic.fromJson(await _json('GET', '/cloud/public/mine'));

  /// 公开一个文件；已经公开的再调一次是换标签。
  /// 新建的分类要等审核时返回它，否则返回 null。
  Future<NewCategory?> publish(String fileId, CategoryChoice tag) async => NewCategory.parse(
    (await _json('POST', '/cloud/public', body: {
      'fileId': fileId,
      'tag': tag.id,
      if (tag.fresh) 'newTag': {'name': tag.newName, 'parent': tag.parent},
    }))['newTag'],
  );

  Future<void> unpublish(String publicId) async {
    await _json('DELETE', '/cloud/public/$publicId');
  }

  /// 转存到自己的云存储，和原文件是同一份，不占空间。
  Future<void> savePublic(String publicId) async {
    await _json('POST', '/cloud/public/$publicId/save');
  }

  Future<void> reportPublic(String publicId, String reason, String note) async {
    await _json('POST', '/cloud/public/$publicId/report', body: {'reason': reason, 'note': note});
  }

  Future<({List<CloudNotice> items, int unread})> notices() async {
    final body = await _json('GET', '/notifications');
    final data = body['data'];
    return (
      items: [
        if (data is List)
          for (final item in data.whereType<Map<String, dynamic>>())
            CloudNotice(
              '${item['title'] ?? ''}',
              '${item['body'] ?? ''}',
              _int(item['created_at']),
              read: _int(item['read_at']) > 0,
            ),
      ],
      unread: _int(body['unread']),
    );
  }

  Future<void> markNoticesRead() async {
    await _json('POST', '/notifications/read');
  }

  Future<void> delete(String id) async {
    await _json('DELETE', '/files/$id');
  }

  /// 生成分享链接。[direct] 为真时是免登录的直接文件链接，流量算分享者的。
  Future<String> share(
    String id, {
    required bool direct,
    required int days,
    int maxDownloads = 0,
  }) async {
    final body = await _json('POST', '/files/$id/share', body: {
      'mode': direct ? 'direct' : 'page',
      'expiresDays': days,
      'maxDownloads': maxDownloads,
    });
    return '$baseUrl${body['path'] ?? '/s/${body['token']}'}';
  }

  Future<CloudPricing> pricing() async {
    final body = await _json('GET', '/pricing', auth: false);
    final tiers = _map(body['tiers']);
    return CloudPricing([
      for (final entry in tiers.entries)
        if (entry.key != 'free' && entry.value is Map<String, dynamic>)
          CloudTier.fromJson(entry.key, entry.value as Map<String, dynamic>),
    ], CloudDiscount.parse(body['discount']));
  }

  Future<List<CloudOrder>> myOrders() async {
    final body = await _json('GET', '/orders/mine');
    final data = body['data'] ?? body['orders'];
    return [
      if (data is List)
        for (final item in data)
          if (item is Map<String, dynamic>)
            CloudOrder(
              id: '${item['id']}',
              tier: '${item['tier']}',
              months: (item['months'] as num?)?.toInt() ?? 1,
              status: '${item['status']}',
              amount: (item['amount'] as num?) ?? 0,
              createdAt: _int(item['created_at']),
              hasReceipt: '${item['receipt_key'] ?? ''}'.isNotEmpty,
              rejectReason: '${item['reject_reason'] ?? ''}',
            ),
    ];
  }

  /// 要付多少以返回的为准：打开页面到下单之间，打折可能刚好结束。
  Future<({String id, num? amount})> createOrder(String tier, int months) async {
    final body = await _json('POST', '/orders', body: {'tier': tier, 'months': months});
    return (id: '${body['id']}', amount: body['amount'] as num?);
  }

  Future<void> uploadReceipt(String orderId, List<int> bytes, String mime) async {
    final client = HttpClient();
    try {
      final request = await client.postUrl(Uri.parse('$baseUrl/orders/$orderId/receipt'));
      request.headers.set(HttpHeaders.authorizationHeader, 'Bearer ${_token()}');
      request.headers.contentType = ContentType('image', mime.split('/').last);
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close();
      await response.drain<void>();
      if (response.statusCode >= 400) {
        throw CloudException(response.statusCode, '凭证上传失败');
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<SklandTicket> sklandStart() async {
    final body = await _json('POST', '/auth/skland/start', body: const {}, base: _account);
    return SklandTicket('${body['sid']}', '${body['url']}');
  }

  Future<void> sklandSmsSend(String phone) async {
    await _json('POST', '/auth/skland/sms/send', body: {'phone': phone}, base: _account);
  }

  Future<String> sklandSmsVerify(String phone, String code) async {
    final body = await _json(
      'POST',
      '/auth/skland/sms/verify',
      body: {'phone': phone, 'code': code},
      base: _account,
    );
    return '${body['state']}';
  }

  Future<String> sklandPasswordVerify(String phone, String password) async {
    final body = await _json(
      'POST',
      '/auth/skland/password/verify',
      body: {'phone': phone, 'password': password},
      base: _account,
    );
    return '${body['state']}';
  }

  Future<String> sklandPoll(String sid) async {
    final body = await _json('GET', '/auth/skland/poll?sid=$sid', base: _account);
    return '${body['state']}';
  }

  // ---------- 上传 ----------

  /// 小文件：拿一个直传链接。
  Future<({String fileId, String url})> uploadUrl(String name, int size, String category) async {
    final body = await _json('POST', '/files/upload-url', body: {
      'name': name,
      'size': size,
      'category': category,
    });
    return (fileId: '${body['fileId']}', url: '${body['uploadUrl']}');
  }

  /// 返回文件在云存储里的编号。
  Future<String> completeUpload(String fileId) async =>
      '${(await _json('POST', '/files/complete', body: {'fileId': fileId}))['id'] ?? ''}';

  /// 大文件：建一个分片上传会话，服务器保留 24 小时。
  Future<({String fileId, int partSize, int partCount})> createMultipart(
    String name,
    int size,
    String category,
  ) async {
    final body = await _json('POST', '/files/multipart', body: {
      'name': name,
      'size': size,
      'category': category,
    });
    return (
      fileId: '${body['fileId']}',
      partSize: (body['partSize'] as num?)?.toInt() ?? partSize,
      partCount: _int(body['partCount']),
    );
  }

  Future<String> partUrl(String fileId, int number) async =>
      '${(await _json('GET', '/files/multipart/$fileId/part/$number'))['url']}';

  /// 返回文件在云存储里的编号。
  Future<String> completeMultipart(String fileId, List<String> etags) async {
    final body = await _json('POST', '/files/multipart/$fileId/complete', body: {
      'parts': [
        for (final (index, etag) in etags.indexed) {'partNumber': index + 1, 'etag': etag},
      ],
    });
    return '${body['id'] ?? ''}';
  }

  /// 交一张 64 KB 以内的缩略图。
  Future<void> putThumb(String fileId, List<int> bytes) async {
    await _json('POST', '/files/$fileId/thumb', bytes: bytes);
  }

  Future<void> abortMultipart(String fileId) async {
    try {
      await _json('POST', '/files/multipart/$fileId/abort');
    } on CloudException {
      // 服务器会自己清理过期的会话
    }
  }

  Future<String> putBytes(String url, List<int> bytes) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.putUrl(Uri.parse(url));
      request.headers.contentType = ContentType.binary;
      request.contentLength = bytes.length;
      request.add(bytes);
      final response = await request.close();
      await response.drain<void>();
      if (response.statusCode >= 400) {
        throw CloudException(response.statusCode, '上传失败（HTTP ${response.statusCode}）');
      }
      return response.headers.value('etag') ?? '';
    } on IOException {
      throw const CloudException(0, '连接中断，请重试');
    } finally {
      client.close(force: true);
    }
  }
}

const cloudHost = 'player.nekoh2o.top';

/// 从粘贴的文字里找出文件分享链接的口令；不是本站的分享链接时返回 null。
String? cloudShareToken(String text) {
  final match = RegExp(
    r'(?:https?://player\.nekoh2o\.top/[cds]/|nekoplayer://cloud/)([A-Za-z0-9_-]{8,64})',
  ).firstMatch(text);
  return match?.group(1);
}

String cloudCategoryOf(String name) {
  final ext = name.contains('.') ? name.split('.').last.toLowerCase() : '';
  return switch (ext) {
    'mp4' || 'mkv' || 'webm' || 'mov' || 'avi' => 'video',
    'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'heic' => 'image',
    'mp3' || 'flac' || 'm4a' || 'wav' || 'ogg' || 'opus' || 'aac' => 'audio',
    _ => 'custom',
  };
}

/// 额度上限用三位小数，Pro 的 1.625GB 才不会显示成 1.63GB。
String formatCloudLimit(int bytes) => formatCloudBytes(bytes, digits: 3);

String formatCloudBytes(int bytes, {int digits = 2}) {
  if (bytes <= 0) return '0B';
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  var value = bytes.toDouble();
  var index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index++;
  }
  if (index == 0 || value >= 100) {
    return '${value.toStringAsFixed(0)}${units[index]}';
  }
  final text = value
      .toStringAsFixed(digits)
      .replaceFirst(RegExp(r'\.?0+$'), '');
  return '$text${units[index]}';
}

/// 价格最多两位小数，末尾的零不写。
String cloudPrice(num price) => price.toStringAsFixed(2).replaceFirst(RegExp(r'\.?0+$'), '');

String cloudDateLabel(int ms) {
  if (ms <= 0) return '';
  final date = DateTime.fromMillisecondsSinceEpoch(ms);
  String two(int v) => v.toString().padLeft(2, '0');
  return '${date.year}-${two(date.month)}-${two(date.day)}';
}

/// 恢复时间：今天只写钟点，别的日子带上日期。
String cloudTimeLabel(int ms) {
  if (ms <= 0) return '';
  final date = DateTime.fromMillisecondsSinceEpoch(ms);
  final now = DateTime.now();
  String two(int v) => v.toString().padLeft(2, '0');
  final clock = '${two(date.hour)}:${two(date.minute)}';
  if (date.year == now.year && date.month == now.month && date.day == now.day) return clock;
  return '${date.month}-${two(date.day)} $clock';
}

String cloudOrderStatus(String status) => switch (status) {
  'pending' => tr('待审核'),
  'approved' => tr('已开通'),
  'rejected' => tr('已驳回'),
  _ => status,
};
