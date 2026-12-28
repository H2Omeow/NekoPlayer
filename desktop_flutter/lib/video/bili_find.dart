import 'package:flutter/foundation.dart';

import 'bili_client.dart';
import 'bili_live.dart';

/// 搜索页的分类；视频走原来的 [BiliClient.search]。
enum SearchKind {
  video('视频', 'video', [
    ('totalrank', '综合'),
    ('click', '最多播放'),
    ('pubdate', '最新发布'),
    ('dm', '最多弹幕'),
    ('stow', '最多收藏'),
  ]),
  live('直播', 'live_room', [('online', '人气最高'), ('live_time', '最新开播')]),
  user('用户', 'bili_user', [('', '综合'), ('fans', '粉丝最多')]),
  article('专栏', 'article', [
    ('totalrank', '综合'),
    ('click', '最多阅读'),
    ('pubdate', '最新发布'),
    ('attention', '最多喜欢'),
  ]),
  bangumi('番剧', 'media_bangumi', []),
  film('影视', 'media_ft', []);

  const SearchKind(this.label, this.type, this.orders);

  final String label;
  final String type;
  final List<(String, String)> orders;
}

/// 视频时长的筛选，值是接口要的编号。
const searchDurations = [(0, '全部时长'), (1, '10 分钟以下'), (2, '10–30 分钟'), (3, '30–60 分钟'), (4, '60 分钟以上')];

@immutable
class FoundUser {
  const FoundUser({
    required this.mid,
    required this.name,
    this.face = '',
    this.sign = '',
    this.fans = 0,
    this.videos = 0,
    this.official = '',
    this.liveRoom = 0,
  });

  final int mid;
  final String name;
  final String face;
  final String sign;
  final int fans;
  final int videos;
  final String official;

  /// 正在直播时的房间号，没在播是 0。
  final int liveRoom;
}

@immutable
class FoundArticle {
  const FoundArticle({
    required this.id,
    required this.title,
    this.summary = '',
    this.cover = '',
    this.author = '',
    this.views = 0,
    this.likes = 0,
  });

  final int id;
  final String title;
  final String summary;
  final String cover;
  final String author;
  final int views;
  final int likes;
}

/// 番剧和影视。
@immutable
class FoundSeason {
  const FoundSeason({
    required this.id,
    required this.title,
    this.cover = '',
    this.type = '',
    this.about = '',
    this.desc = '',
    this.score = '',
    this.progress = '',
  });

  final int id;
  final String title;
  final String cover;
  final String type;

  /// 「2022 · 日本 · 漫画改/音乐」。
  final String about;
  final String desc;
  final String score;

  /// 「全 12 话」。
  final String progress;

  String get link => 'https://www.bilibili.com/bangumi/play/ss$id';
}

class BiliFindApi {
  const BiliFindApi(this.client);

  final BiliClient client;

  Future<LivePage<T>> _find<T>(
    SearchKind kind,
    String keyword,
    int page,
    String order,
    T? Function(Object? raw) parse,
  ) async {
    final body = await client.getJson(
      'https://api.bilibili.com/x/web-interface/wbi/search/type?search_type=${kind.type}'
      '&keyword=${Uri.encodeQueryComponent(keyword)}&page=$page${order.isEmpty ? '' : '&order=$order'}',
      signed: true,
    );
    final data = body['data'];
    // 被风控时返回成功但没有结果，不能当成「没有找到」
    if (dig(data, 'result') == null && digText(data, 'v_voucher').isNotEmpty) {
      throw const BiliException('搜索被 B 站风控拦截，请稍后重试', -352);
    }
    final items = [for (final raw in digList(data, 'result')) ?parse(raw)];
    return (items: items, hasMore: items.isNotEmpty && page < digInt(data, 'numPages'));
  }

  Future<LivePage<LiveCard>> rooms(String keyword, int page, String order) => _find(
    SearchKind.live,
    keyword,
    page,
    order,
    (raw) => digInt(raw, 'roomid') == 0 ? null : parseLiveCard(raw),
  );

  Future<LivePage<FoundUser>> users(String keyword, int page, String order) => _find(
    SearchKind.user,
    keyword,
    page,
    order,
    (raw) => digInt(raw, 'mid') == 0
        ? null
        : FoundUser(
            mid: digInt(raw, 'mid'),
            name: cleanTitle(digText(raw, 'uname')),
            face: normalizeUrl(digText(raw, 'upic')),
            sign: digText(raw, 'usign').trim(),
            fans: digInt(raw, 'fans'),
            videos: digInt(raw, 'videos'),
            official: digText(raw, 'official_verify.desc'),
            liveRoom: digInt(raw, 'is_live') == 1 ? digInt(raw, 'room_id') : 0,
          ),
  );

  Future<LivePage<FoundArticle>> articles(String keyword, int page, String order) => _find(
    SearchKind.article,
    keyword,
    page,
    order,
    (raw) => digInt(raw, 'id') == 0
        ? null
        : FoundArticle(
            id: digInt(raw, 'id'),
            title: cleanTitle(digText(raw, 'title')),
            summary: cleanTitle(digText(raw, 'desc')).trim(),
            cover: normalizeUrl(digText(raw, 'image_urls.0')),
            author: digText(raw, 'author'),
            views: digInt(raw, 'view'),
            likes: digInt(raw, 'like'),
          ),
  );

  Future<LivePage<FoundSeason>> seasons(SearchKind kind, String keyword, int page) => _find(
    kind,
    keyword,
    page,
    '',
    (raw) {
      final id = digInt(raw, 'season_id');
      if (id == 0) return null;
      final published = digInt(raw, 'pubtime');
      final score = digText(raw, 'media_score.score');
      return FoundSeason(
        id: id,
        title: cleanTitle(digText(raw, 'title')),
        cover: normalizeUrl(digText(raw, 'cover')),
        type: digText(raw, 'season_type_name'),
        about: [
          // 上映年份按北京时间算
          if (published > 0) '${DateTime.fromMillisecondsSinceEpoch((published + 28800) * 1000, isUtc: true).year}',
          digText(raw, 'areas'),
          digText(raw, 'styles'),
        ].where((part) => part.isNotEmpty).join(' · '),
        desc: digText(raw, 'desc').trim(),
        score: score == '0' ? '' : score,
        progress: digText(raw, 'index_show'),
      );
    },
  );
}
