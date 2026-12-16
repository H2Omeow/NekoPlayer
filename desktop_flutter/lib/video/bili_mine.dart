import 'bili_client.dart';

/// 登录后账号头部要显示的数字。
class BiliProfile {
  const BiliProfile({
    required this.mid,
    required this.name,
    this.face = '',
    this.level = 0,
    this.coins = 0,
    this.following = 0,
    this.follower = 0,
  });

  final int mid;
  final String name;
  final String face;
  final int level;
  final num coins;
  final int following;
  final int follower;
}

/// 列表里的一个视频，外加它在这个列表里的附加信息。
class BiliListItem {
  const BiliListItem({
    required this.video,
    this.cid = 0,
    this.progressSec = 0,
    this.finished = false,
    this.viewedAt = 0,
    this.invalid = false,
  });

  final BiliVideo video;

  /// 上次看的那一 P；没有时是 0。
  final int cid;
  final int progressSec;
  final bool finished;

  /// 观看时间（秒级时间戳），只有历史记录才有。
  final int viewedAt;

  /// 视频已失效（被删除或下架），点不开。
  final bool invalid;

  double get progress {
    if (finished) return 1;
    if (video.durationSec <= 0 || progressSec <= 0) return 0;
    return (progressSec / video.durationSec).clamp(0.0, 1.0);
  }
}

class BiliFolder {
  const BiliFolder({required this.id, required this.title, required this.count});

  final int id;
  final String title;
  final int count;
}

class BiliUser {
  const BiliUser({required this.mid, required this.name, this.face = '', this.sign = ''});

  final int mid;
  final String name;
  final String face;
  final String sign;
}

/// 历史记录的翻页位置。
class BiliHistoryCursor {
  const BiliHistoryCursor({this.max = 0, this.viewAt = 0, this.business = ''});

  final int max;
  final int viewAt;
  final String business;
}

/// 「我的 B 站」用的接口，全部只读。登录失效时抛出 [BiliException.needsLogin]。
class BiliMineApi {
  const BiliMineApi(this.client);

  final BiliClient client;

  Future<Map> _data(String url) async {
    final body = await client.getJson(url);
    if (asInt(body['code']) == -101) throw const BiliException('请先登录 B 站账号', -101);
    final data = body['data'];
    return data is Map ? data : const {};
  }

  Future<BiliProfile> profile() async {
    final nav = await _data('https://api.bilibili.com/x/web-interface/nav');
    if (nav['isLogin'] != true) throw const BiliException('请先登录 B 站账号', -101);
    final mid = asInt(nav['mid']);
    var stat = const {};
    try {
      stat = await _data('https://api.bilibili.com/x/relation/stat?vmid=$mid');
    } on BiliException catch (failure) {
      // 关注和粉丝数取不到不影响看自己的列表
      if (failure.needsLogin) rethrow;
    }
    final level = nav['level_info'];
    return BiliProfile(
      mid: mid,
      name: asText(nav['uname']),
      face: normalizeUrl(asText(nav['face'])),
      level: level is Map ? asInt(level['current_level']) : 0,
      coins: nav['money'] is num ? nav['money'] as num : 0,
      following: asInt(stat['following']),
      follower: asInt(stat['follower']),
    );
  }

  Future<({List<BiliListItem> items, BiliHistoryCursor next, bool hasMore})> history({
    BiliHistoryCursor cursor = const BiliHistoryCursor(),
  }) async {
    final data = await _data(
      'https://api.bilibili.com/x/web-interface/history/cursor?max=${cursor.max}&view_at=${cursor.viewAt}'
      '&business=${cursor.business}&ps=20&type=archive',
    );
    final next = data['cursor'] is Map ? data['cursor'] as Map : const {};
    final items = [for (final item in _list(data['list'])) parseHistoryItem(item)];
    return (
      items: items.where((item) => item.video.bvid.isNotEmpty).toList(),
      next: BiliHistoryCursor(
        max: asInt(next['max']),
        viewAt: asInt(next['view_at']),
        business: asText(next['business']),
      ),
      hasMore: items.isNotEmpty && asInt(next['view_at']) > 0,
    );
  }

  Future<List<BiliFolder>> folders(int mid) async {
    final data = await _data('https://api.bilibili.com/x/v3/fav/folder/created/list-all?up_mid=$mid');
    return [
      for (final item in _list(data['list']))
        if (asInt(item['id']) > 0)
          BiliFolder(id: asInt(item['id']), title: asText(item['title']), count: asInt(item['media_count'])),
    ];
  }

  Future<({List<BiliListItem> items, bool hasMore})> folder(int id, {int page = 1}) async {
    final data = await _data(
      'https://api.bilibili.com/x/v3/fav/resource/list?media_id=$id&pn=$page&ps=20&order=mtime&platform=web',
    );
    return (
      items: [
        for (final item in _list(data['medias']))
          // 收藏夹里还会有音频和合集，这里只放视频
          if (asInt(item['type']) == 2) parseFolderItem(item),
      ],
      hasMore: data['has_more'] == true,
    );
  }

  Future<List<BiliListItem>> watchLater() async {
    final data = await _data('https://api.bilibili.com/x/v2/history/toview');
    return [
      for (final item in _list(data['list']))
        if (asText(item['bvid']).isNotEmpty) parseWatchLaterItem(item),
    ];
  }

  Future<({List<BiliUser> items, int total})> followings(int mid, {int page = 1}) async {
    final data = await _data('https://api.bilibili.com/x/relation/followings?vmid=$mid&pn=$page&ps=20&order=desc');
    return (
      items: [
        for (final item in _list(data['list']))
          BiliUser(
            mid: asInt(item['mid']),
            name: asText(item['uname']),
            face: normalizeUrl(asText(item['face'])),
            sign: asText(item['sign']),
          ),
      ],
      total: asInt(data['total']),
    );
  }
}

Iterable<Map> _list(Object? raw) => raw is List ? raw.whereType<Map>() : const [];

BiliListItem parseHistoryItem(Map raw) {
  final history = raw['history'] is Map ? raw['history'] as Map : const {};
  final progress = asInt(raw['progress']);
  return BiliListItem(
    video: BiliVideo(
      bvid: asText(history['bvid']),
      aid: asInt(history['oid']),
      title: cleanTitle(asText(raw['title'])),
      cover: normalizeUrl(asText(raw['cover'])),
      upName: asText(raw['author_name']),
      upFace: normalizeUrl(asText(raw['author_face'])),
      upMid: asInt(raw['author_mid']),
      durationSec: asInt(raw['duration']),
    ),
    cid: asInt(history['cid']),
    progressSec: progress < 0 ? 0 : progress,
    finished: progress == -1,
    viewedAt: asInt(raw['view_at']),
  );
}

BiliListItem parseFolderItem(Map raw) {
  final upper = raw['upper'] is Map ? raw['upper'] as Map : const {};
  final counts = raw['cnt_info'] is Map ? raw['cnt_info'] as Map : const {};
  return BiliListItem(
    video: BiliVideo(
      bvid: asText(raw['bvid'] ?? raw['bv_id']),
      aid: asInt(raw['id']),
      title: cleanTitle(asText(raw['title'])),
      cover: normalizeUrl(asText(raw['cover'])),
      upName: asText(upper['name']),
      upFace: normalizeUrl(asText(upper['face'])),
      upMid: asInt(upper['mid']),
      durationSec: asInt(raw['duration']),
      views: asInt(counts['play']),
      danmakuCount: asInt(counts['danmaku']),
    ),
    invalid: asInt(raw['attr']) != 0,
  );
}

BiliListItem parseWatchLaterItem(Map raw) {
  final owner = raw['owner'] is Map ? raw['owner'] as Map : const {};
  final stat = raw['stat'] is Map ? raw['stat'] as Map : const {};
  final progress = asInt(raw['progress']);
  return BiliListItem(
    video: BiliVideo(
      bvid: asText(raw['bvid']),
      aid: asInt(raw['aid']),
      title: cleanTitle(asText(raw['title'])),
      cover: normalizeUrl(asText(raw['pic'])),
      upName: asText(owner['name']),
      upFace: normalizeUrl(asText(owner['face'])),
      upMid: asInt(owner['mid']),
      durationSec: asInt(raw['duration']),
      views: asInt(stat['view']),
      danmakuCount: asInt(stat['danmaku']),
      pubdate: asInt(raw['pubdate']),
    ),
    cid: asInt(raw['cid']),
    progressSec: progress < 0 ? 0 : progress,
    finished: progress == -1,
  );
}

/// 历史记录的日期分组。
enum HistoryDay { today, yesterday, earlier }

HistoryDay historyDay(int seconds, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final start = DateTime(today.year, today.month, today.day);
  final time = DateTime.fromMillisecondsSinceEpoch(seconds * 1000);
  if (!time.isBefore(start)) return HistoryDay.today;
  return time.isBefore(DateTime(today.year, today.month, today.day - 1)) ? HistoryDay.earlier : HistoryDay.yesterday;
}
