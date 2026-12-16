import 'bili_client.dart';

/// 分 P 里的一段。
class BiliPart {
  const BiliPart({required this.cid, required this.page, required this.title, this.durationSec = 0});

  final int cid;

  /// 第几 P，从 1 开始。
  final int page;
  final String title;
  final int durationSec;
}

/// 合集里的一个视频。
class BiliEpisode {
  const BiliEpisode({
    required this.bvid,
    required this.aid,
    required this.cid,
    required this.title,
    this.cover = '',
    this.durationSec = 0,
    this.views = 0,
    this.section = '',
  });

  final String bvid;
  final int aid;
  final int cid;
  final String title;
  final String cover;
  final int durationSec;
  final int views;

  /// 所在的小节名；合集只有一个小节时为空。
  final String section;
}

/// 合集。小节已经按顺序摊平成一个列表。
class BiliSeason {
  const BiliSeason({required this.id, required this.title, required this.episodes, this.cover = ''});

  final int id;
  final String title;
  final String cover;
  final List<BiliEpisode> episodes;

  int indexOf(String bvid) => episodes.indexWhere((episode) => episode.bvid == bvid);
}

/// 解析 `view.pages`；没有 cid 的项跳过。
List<BiliPart> parseParts(Object? raw) => [
  if (raw is List)
    for (final (index, item) in raw.whereType<Map>().indexed)
      if (asInt(item['cid']) > 0)
        BiliPart(
          cid: asInt(item['cid']),
          page: asInt(item['page']) > 0 ? asInt(item['page']) : index + 1,
          title: cleanTitle(asText(item['part'])),
          durationSec: asInt(item['duration']),
        ),
];

/// 解析 `view.ugc_season`；不在合集里或合集是空的时返回 null。
BiliSeason? parseSeason(Object? raw) {
  if (raw is! Map) return null;
  final sections = raw['sections'] is List ? (raw['sections'] as List).whereType<Map>().toList() : const <Map>[];
  final episodes = [
    for (final section in sections)
      if (section['episodes'] is List)
        for (final item in (section['episodes'] as List).whereType<Map>())
          if (asText(item['bvid']).isNotEmpty) _episode(item, sections.length > 1 ? asText(section['title']) : ''),
  ];
  if (episodes.isEmpty) return null;
  return BiliSeason(
    id: asInt(raw['id']),
    title: cleanTitle(asText(raw['title'])),
    cover: normalizeUrl(asText(raw['cover'])),
    episodes: episodes,
  );
}

BiliEpisode _episode(Map raw, String section) {
  final arc = raw['arc'] is Map ? raw['arc'] as Map : const {};
  final stat = arc['stat'] is Map ? arc['stat'] as Map : const {};
  return BiliEpisode(
    bvid: asText(raw['bvid']),
    aid: asInt(raw['aid']),
    cid: asInt(raw['cid']),
    title: cleanTitle(asText(raw['title'])),
    cover: normalizeUrl(asText(arc['pic'])),
    durationSec: asInt(arc['duration']),
    views: asInt(stat['view']),
    section: section,
  );
}
