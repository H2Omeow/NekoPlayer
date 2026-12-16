import 'bili_client.dart';
import 'bili_story.dart';

/// 播放器接口里用得到的部分：上次看到哪里、互动视频的剧情图版本。
class BiliPlayerInfo {
  const BiliPlayerInfo({this.lastPlayMs = 0, this.lastPlayCid = 0, this.graphVersion = 0});

  final int lastPlayMs;
  final int lastPlayCid;

  /// 互动视频才有；0 表示没有。
  final int graphVersion;
}

class BiliPlayerApi {
  const BiliPlayerApi(this.client);

  final BiliClient client;

  Future<BiliPlayerInfo> info({required String bvid, required int aid, required int cid}) async {
    final body = await client.getJson(
      'https://api.bilibili.com/x/player/wbi/v2?aid=$aid&cid=$cid&bvid=$bvid',
      signed: true,
    );
    final data = body['data'] is Map ? body['data'] as Map : const {};
    final interaction = data['interaction'];
    return BiliPlayerInfo(
      lastPlayMs: asInt(data['last_play_time']),
      lastPlayCid: asInt(data['last_play_cid']),
      graphVersion: interaction is Map ? asInt(interaction['graph_version']) : 0,
    );
  }

  /// 互动视频的一个节点；不给 [edgeId] 就是开头。
  Future<StoryNode> storyNode(String bvid, int graphVersion, {int? edgeId}) async {
    final body = await client.getJson(
      'https://api.bilibili.com/x/stein/edgeinfo_v2?bvid=$bvid&graph_version=$graphVersion'
      '${edgeId == null ? '' : '&edge_id=$edgeId'}',
    );
    final data = body['data'];
    if (data is! Map) throw const BiliException('互动视频的剧情信息获取失败');
    return parseStoryNode(data);
  }

  /// 把观看进度记到 B 站账号的历史里。
  Future<void> reportProgress({required int aid, required int cid, required int seconds}) => client.postAction(
    'https://api.bilibili.com/x/v2/history/report',
    {'aid': '$aid', 'cid': '$cid', 'progress': '$seconds'},
  );
}
