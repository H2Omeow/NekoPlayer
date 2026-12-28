import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/ui/video/video_hub.dart';
import 'package:nekoplayer_desktop/ui/video/video_surface.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_episodes.dart';
import 'package:nekoplayer_desktop/video/video_settings.dart';

/// 不碰 libmpv 的播放器：记录收到的命令，进度由测试用 [emit] 推。
class FakeVideoPlayer extends PlatformPlayer {
  FakeVideoPlayer() : super(configuration: const PlayerConfiguration());

  final seeks = <Duration>[];
  final volumes = <double>[];
  final rates = <double>[];
  int opened = 0;
  int toggled = 0;
  int paused = 0;
  bool disposed = false;

  /// 每次 open 的地址和起播位置。
  final sources = <Media>[];
  bool isPlaying = false;

  void emit({
    Duration? position,
    Duration? duration,
    Duration? buffer,
    bool? playing,
    bool? buffering,
    bool? completed,
    String? error,
  }) {
    state = state.copyWith(position: position, duration: duration, buffer: buffer, playing: playing);
    if (error != null) errorController.add(error);
    if (buffering != null) bufferingController.add(buffering);
    if (duration != null) durationController.add(duration);
    if (position != null) positionController.add(position);
    if (buffer != null) bufferController.add(buffer);
    if (playing != null) {
      isPlaying = playing;
      playingController.add(playing);
    }
    if (completed != null) completedController.add(completed);
  }

  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opened++;
    if (playable is Media) sources.add(playable);
    // 和真的播放器一样，打开新文件时先把上一个的状态清掉
    emit(playing: play, completed: false, position: Duration.zero, duration: Duration.zero);
  }

  @override
  Future<void> playOrPause() async {
    toggled++;
    emit(playing: !isPlaying);
  }

  @override
  Future<void> play() async => emit(playing: true);

  @override
  Future<void> pause() async {
    paused++;
    emit(playing: false);
  }

  int stopped = 0;

  @override
  Future<void> stop() async {
    stopped++;
    emit(playing: false);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await super.dispose();
  }

  @override
  Future<void> seek(Duration duration) async => seeks.add(duration);

  @override
  Future<void> setVolume(double volume) async => volumes.add(volume);

  @override
  Future<void> setRate(double rate) async => rates.add(rate);
}

/// 画面占位：记录被创建了几次，全屏、滚动、改窗口大小时都不应该重建。
class FakeVideoView extends StatefulWidget {
  const FakeVideoView({super.key});

  static int created = 0;

  @override
  State<FakeVideoView> createState() => _FakeVideoViewState();
}

class _FakeVideoViewState extends State<FakeVideoView> {
  @override
  void initState() {
    super.initState();
    FakeVideoView.created++;
  }

  @override
  Widget build(BuildContext context) => const DecoratedBox(
    decoration: BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [Color(0xFF24466B), Color(0xFF6F5B8C), Color(0xFFD08C73)],
      ),
    ),
    child: SizedBox.expand(),
  );
}

VideoSurfaceFactory fakeSurface(FakeVideoPlayer player) =>
    ({required VoidCallback onOutputError}) => VideoSurface(
      player: Player(platformPlayer: player),
      ready: Future<void>.value(),
      view: const FakeVideoView(),
    );

const sampleVideo = BiliVideo(
  bvid: 'BV1sample0001',
  aid: 1,
  title: '【4K 修复】把家里的旧电脑改造成音乐服务器：从选硬件、装系统到无损播放的完整记录，附全部配置文件与踩坑清单',
  cover: 'https://example.test/cover/0',
  upName: '猫耳机研究所',
  upFace: 'https://example.test/face/0',
  durationSec: 754,
  views: 1284300,
  danmakuCount: 8421,
  pubdate: 1730000000,
);

/// 指定分 P、合集或互动视频的视频信息。
BiliDetail detailOf({
  BiliVideo video = sampleVideo,
  int cid = 9,
  List<BiliPart> pages = const [],
  BiliSeason? season,
  bool interactive = false,
}) => BiliDetail(
  video: video,
  cid: cid,
  desc: '简介',
  tname: '音乐',
  ownerMid: 42,
  ownerFace: '',
  views: video.views,
  danmakuCount: video.danmakuCount,
  replyCount: 3120,
  likeCount: 10,
  coinCount: 20,
  favCount: 30,
  pages: pages,
  season: season,
  interactive: interactive,
);

List<BiliVideo> sampleVideos(int count) => [
  for (var index = 0; index < count; index++)
    BiliVideo(
      bvid: 'BV1related${index.toString().padLeft(3, '0')}',
      aid: 100 + index,
      title: const [
        '为什么老唱片听起来更「暖」？一次讲清楚模拟与数字的差别',
        '十分钟学会给播放器写插件',
        '【合集】2025 年度动画歌曲混剪｜踩点到最后一秒，建议戴上耳机观看',
        '小房间声学处理实测：花 200 块能改善多少',
        '猫听到自己的录音会有什么反应？',
      ][index % 5],
      cover: 'https://example.test/cover/${index + 1}',
      upName: const ['阿黄的录音棚', '代码与猫', '混剪组 Neko', '声学小课堂', '橘座日常'][index % 5],
      durationSec: 95 + index * 137,
      views: 3200 * (index + 1) * (index + 3),
      danmakuCount: 45 * (index + 2),
      pubdate: 1728000000 + index * 86400,
    ),
];

/// 假的 B 站接口：全部返回固定数据，从不联网。
class FakeBiliClient extends BiliClient {
  FakeBiliClient({this.danmakuItems = const [], this.relatedVideos});

  final List<BiliDanmaku> danmakuItems;
  final List<BiliVideo>? relatedVideos;

  /// 按 BV 号给出别的视频信息（多 P、合集、互动视频）。
  final details = <String, BiliDetail>{};
  final detailCalls = <String>[];
  final playCalls = <({String bvid, int cid})>[];

  @override
  Future<BiliDetail> detail(String bvid) async {
    detailCalls.add(bvid);
    await detailGate?.future;
    if (detailFailure case final failure?) throw failure;
    return details[bvid] ?? sampleDetail;
  }

  static const sampleDetail = BiliDetail(
    video: sampleVideo,
    cid: 9,
    desc:
        '这期把一台 2014 年的旧主机改成了 24 小时运行的音乐服务器。\n\n'
        '00:00 为什么不直接买 NAS\n'
        '01:12 硬件清单与功耗实测\n'
        '03:40 装系统和挂载硬盘\n'
        '06:05 无损播放链路怎么检查\n'
        '09:30 踩过的坑\n\n'
        '配置文件在评论区置顶，拿走不谢。有问题可以直接留言，我会尽量回复。',
    tname: '数码',
    ownerMid: 42,
    ownerFace: 'https://example.test/face/0',
    views: 1284300,
    danmakuCount: 8421,
    replyCount: 3120,
    likeCount: 96400,
    coinCount: 41200,
    favCount: 58800,
    shareCount: 7310,
  );

  @override
  Future<List<BiliVideo>> related(String bvid) async {
    if (relatedFails) throw const BiliException('请求被拦截', -412);
    return relatedVideos ?? sampleVideos(24);
  }

  /// 热门和搜索各有几页，每页 24 个。
  int listPages = 1;
  List<BiliVideo> _listPage(int page) =>
      page > listPages ? const [] : sampleVideos(24 * page).skip(24 * (page - 1)).toList();

  @override
  Future<List<BiliVideo>> popular({int page = 1}) async {
    popularCalls.add(page);
    return _listPage(page);
  }

  final popularCalls = <int>[];

  @override
  Future<List<BiliVideo>> search(String keyword, {int page = 1, String order = 'totalrank', int duration = 0}) async => _listPage(page);

  @override
  Future<List<String>> hotSearchWords() async => const [];

  /// 每个播放源带的备用地址。
  List<String> playBackups = const [];

  @override
  Future<BiliPlaySource> playUrl(String bvid, int cid, {int qn = 80}) async {
    playCalls.add((bvid: bvid, cid: cid));
    if (playFailure case final failure?) throw failure;
    return BiliPlaySource(
      url: 'https://example.test/$cid.m4s',
      backupUrls: playBackups,
      quality: playQuality,
      label: '1080P',
      acceptQuality: const [80, 64, 32, 16],
      acceptLabels: const ['高清 1080P', '高清 720P', '清晰 480P', '流畅 360P'],
    );
  }

  @override
  Future<List<BiliDanmaku>> allDanmaku(int cid, int aid, int durationSec) async => danmakuItems;

  /// 设了就要等它完成，视频信息才到。
  Completer<void>? detailGate;
  Object? detailFailure;
  Object? playFailure;
  int playQuality = 80;

  /// 设为 true 模拟对应的接口失败。
  bool upCardFails = false;
  bool relatedFails = false;

  @override
  Future<BiliUpCard> upCard(int mid) async {
    if (upCardFails) throw const BiliException('请求被拦截', -412);
    return const BiliUpCard(follower: 326000, archiveCount: 184);
  }

  @override
  Future<BiliRelation> relation(int aid) async => const BiliRelation(liked: true);

  @override
  Future<bool> isFollowing(int mid) async => false;

  // ==================== 按地址返回的接口 ====================

  /// 地址里的路径 → 返回内容。没有登记的路径会报错，测试里不会悄悄联网。
  late final Map<String, FutureOr<Map<String, dynamic>> Function(Uri uri)> routes = {
    '/x/v2/reply/main': (uri) => replyPageJson(page: int.parse(uri.queryParameters['next'] ?? '0')),
    '/x/v2/reply/reply': (uri) => threadJson(root: int.parse(uri.queryParameters['root']!)),
    '/x/player/wbi/v2': (_) => {'code': 0, 'data': <String, dynamic>{}},
    '/x/v2/dm/view': (_) => {'code': 0, 'data': <String, dynamic>{}},
    '/main/suggest': (_) => {'code': 0, 'result': <dynamic>[]},
    '/x/web-interface/card': (_) => spaceCardJson,
    '/x/space/wbi/arc/search': (uri) => spaceVideosJson(page: int.parse(uri.queryParameters['pn']!)),
    '/x/polymer/web-dynamic/v1/feed/space': (_) => dynamicsJson,
    '/x/web-interface/nav': (_) => {
      'code': 0,
      'data': {
        'isLogin': true,
        'mid': 7,
        'uname': '示例账号',
        'face': '',
        'money': 128.5,
        'level_info': {'current_level': 5},
      },
    },
    '/session_svr/v1/session_svr/get_sessions': (_) => sessionsJson(),
    '/session_svr/v1/session_svr/session_detail': (_) => {'code': 1000004, 'message': '会话不存在'},
    '/session_svr/v1/session_svr/single_unread': (_) => {
      'code': 0,
      'data': {'unfollow_unread': 1, 'follow_unread': 2},
    },
    '/account/v1/user/cards': (_) => peopleJson,
    '/svr_sync/v1/svr_sync/fetch_session_msgs': (uri) => chatJson(
      before: int.parse(uri.queryParameters['end_seqno'] ?? '0'),
      after: int.parse(uri.queryParameters['begin_seqno'] ?? '0'),
    ),
    '/x/dm/adv/state': (_) => {
      'code': 0,
      'data': {'coins': 2, 'accept': true, 'hasBuy': false},
    },
    '/x/relation/stat': (_) => {
      'code': 0,
      'data': {'following': 213, 'follower': 12},
    },
    '/x/web-interface/history/cursor': (uri) => historyJson(first: uri.queryParameters['max'] == '0'),
    '/x/v3/fav/folder/created/list-all': (_) => {
      'code': 0,
      'data': {
        'list': [
          {'id': 11, 'title': '默认收藏夹', 'media_count': 22},
          {'id': 12, 'title': '学习资料', 'media_count': 3},
        ],
      },
    },
    '/x/v3/fav/resource/list': (uri) => folderJson(page: int.parse(uri.queryParameters['pn']!)),
    '/x/v2/history/toview': (_) => watchLaterJson,
    '/x/relation/followings': (_) => {
      'code': 0,
      'data': {
        'total': 6,
        'list': [
          for (var index = 0; index < 6; index++)
            {
              'mid': 300 + index,
              'uname': const ['阿黄的录音棚', '代码与猫', '混剪组 Neko', '声学小课堂', '橘座日常', '一个名字特别特别长的 UP 主用来看看会不会溢出'][index],
              'face': 'https://example.test/face/$index',
              'sign': index == 3 ? '' : '每周更新，感谢关注。商务合作请看置顶动态，不接受催更但可以投喂。',
            },
        ],
      },
    },
  };

  /// 请求过的地址（不含直接改写的那些方法）。
  final requests = <Uri>[];

  /// 会改动账号的请求。只记下来，从不发出去。
  final posts = <({String path, Map<String, String> data})>[];
  Object? postFailure;

  /// 设了就要等它完成，用来看「正在提交」时的样子。
  Completer<void>? postGate;
  Map<String, dynamic> Function(String path, Map<String, String> data)? postResult;

  Iterable<Uri> requestsTo(String path) => requests.where((uri) => uri.path == path);
  Iterable<Map<String, String>> postsTo(String path) =>
      posts.where((post) => post.path == path).map((post) => post.data);

  @override
  Future<Map<String, dynamic>> getJson(String url, {bool signed = false, bool withLogin = true}) async {
    final uri = Uri.parse(url);
    requests.add(uri);
    final route = routes[uri.path];
    if (route == null) throw StateError('测试里没有准备这个接口：${uri.path}');
    return route(uri);
  }

  @override
  Future<Map<String, dynamic>> postAction(String url, Map<String, String> data, {Set<int> alsoOk = const {}}) async {
    final path = Uri.parse(url).path;
    posts.add((path: path, data: data));
    await postGate?.future;
    final failure = postFailure;
    if (failure != null) throw failure;
    return postResult?.call(path, data) ?? const {};
  }

  @override
  Future<String> signUrl(String url) async => '$url${url.contains('?') ? '&' : '?'}w_rid=test';

  /// 传到图床的文件，同样只记下来。
  final uploads = <BiliFile>[];

  @override
  Future<Map<String, dynamic>> postFile(
    String url,
    Map<String, String> data, {
    required BiliFile file,
    BiliCancel? cancel,
  }) async {
    uploads.add(file);
    final result = await postAction(url, data);
    if (cancel?.cancelled ?? false) throw const BiliException('已取消');
    return result.isEmpty
        ? {
            'image_url': 'http://example.test/up/${uploads.length}.${file.name.split('.').last}',
            'image_width': 800,
            'image_height': 600,
            'img_size': 12.5,
          }
        : result;
  }
}

/// 两帧的 1×1 GIF；[frames] 为 1 时是静止的。
Uint8List gifBytes({int frames = 2}) => Uint8List.fromList([
  ...'GIF89a'.codeUnits, 1, 0, 1, 0, 0x80, 0, 0, 0, 0, 0, 255, 255, 255, //
  for (var i = 0; i < frames; i++) ...[
    0x21, 0xF9, 4, 0, 10, 0, 0, 0, 0x2C, 0, 0, 0, 0, 1, 0, 1, 0, 0, 2, 2, 0x44, 1, 0, //
  ],
  0x3B,
]);

Map<String, dynamic> chatMessageJson(int seq, int sender, int type, Object content, {int? time, int status = 0}) => {
  'sender_uid': sender,
  'msg_type': type,
  'content': content is String ? content : jsonEncode(content),
  'msg_seqno': seq,
  'timestamp': time ?? 1730000000 + seq * 40,
  'msg_key': 7245963000000000000 + seq,
  'msg_status': status,
};

/// 会话列表：置顶带未读的、免打扰的、系统通知、粉丝团。
Map<String, dynamic> sessionsJson() => {
  'code': 0,
  'data': {
    'has_more': 0,
    'session_list': [
      {
        'talker_id': 42,
        'session_type': 1,
        'unread_count': 3,
        'top_ts': 1,
        'session_ts': 1730000900000000,
        'last_msg': chatMessageJson(9, 42, 1, {'content': '那台主机我今天又测了一遍功耗，数据等下发你'}),
      },
      {
        'talker_id': 301,
        'session_type': 1,
        'unread_count': 120,
        'is_dnd': 1,
        'session_ts': 1730000800000000,
        'last_msg': chatMessageJson(8, 301, 2, {'url': 'https://example.test/picture/1', 'width': 800, 'height': 600}),
      },
      {
        'talker_id': 302,
        'session_type': 1,
        'account_info': {'name': 'UP主小助手', 'pic_url': 'https://example.test/face/2'},
        'session_ts': 1730000700000000,
        'last_msg': chatMessageJson(7, 302, 10, {'title': '你的稿件审核通过了', 'text': '', 'jump_uri': ''}),
      },
      {
        'talker_id': 303,
        'session_type': 2,
        'group_name': '猫耳机研究所粉丝团',
        'session_ts': 1730000600000000,
        'last_msg': chatMessageJson(6, 9, 1, {'content': '今晚更新吗'}),
      },
    ],
  },
};

const peopleJson = <String, dynamic>{
  'code': 0,
  'data': [
    {'mid': 42, 'name': '猫耳机研究所', 'face': 'https://example.test/face/0'},
    {'mid': 301, 'name': '一个名字特别特别长的用户用来看看会不会溢出', 'face': 'https://example.test/face/1'},
  ],
};

/// 和 42 的聊天，各种消息都有；[after] 之后没有新的。
Map<String, dynamic> chatJson({int before = 0, int after = 0}) {
  final older = before > 0;
  return {
    'code': 0,
    'data': {
      'has_more': older || after > 0 ? 0 : 1,
      'min_seqno': older ? 1 : 10,
      'e_infos': [
        {'text': '[doge]', 'url': 'https://example.test/emote/3'},
      ],
      'messages': after > 0
          ? <dynamic>[]
          : older
          ? [chatMessageJson(1, 42, 1, {'content': '更早的一条'})]
          : [
              chatMessageJson(18, 42, 99, {}),
              chatMessageJson(17, 42, 1, {'content': '好的，等你消息[doge]'}),
              chatMessageJson(16, 7, 1, {'content': '收到，晚上我照着配一遍。'}),
              chatMessageJson(15, 42, 2, {'url': 'https://example.test/picture/2', 'width': 1600, 'height': 900}),
              chatMessageJson(14, 42, 7, {
                'title': '把旧电脑改成家里的音乐服务器，一年电费不到一百块',
                'author': '猫耳机研究所',
                'thumb': 'https://example.test/cover/0',
                'bvid': 'BV1xx411c7mD',
              }),
              chatMessageJson(12, 7, 1, {'content': '写错了'}, status: 1),
              chatMessageJson(11, 7, 1, {'content': '你好，想问下你那台主机的功耗是怎么测的？'}),
              chatMessageJson(10, 42, 18, {'content': '[{"text":"对方关注了你"}]'}),
            ],
    },
  };
}

const guest = BiliAccount.guest;
const member = BiliAccount(mid: 7, name: '示例账号', face: '', isLogin: true);

/// 登录状态是全应用一份，测试之间要还原。
void useAccount(BiliAccount account) => BiliSession.instance.account = account;

Map<String, dynamic> replyJson({
  required int rpid,
  String uname = '示例用户',
  int mid = 900,
  String message = '示例评论',
  int level = 4,
  int root = 0,
  int like = 0,
  bool liked = false,
  int rcount = 0,
  bool upLiked = false,
  bool upReplied = false,
  Map<String, dynamic> content = const {},
  List<Map<String, dynamic>> replies = const [],
}) => {
  'rpid': rpid,
  'mid': mid,
  'root': root,
  'like': like,
  'action': liked ? 1 : 0,
  'rcount': rcount,
  'ctime': 1730000000 + rpid % 1000 * 60,
  'member': {
    'uname': uname,
    'avatar': 'https://example.test/face/${rpid % 5}',
    'level_info': {'current_level': level},
    'vip': {'vipStatus': rpid.isEven ? 1 : 0},
  },
  'content': {'message': message, ...content},
  'up_action': {'like': upLiked, 'reply': upReplied},
  'replies': replies,
};

/// 一页评论：第一页带置顶、UP 主自己的评论、图片、表情、时间点和楼中楼。
Map<String, dynamic> replyPageJson({int page = 0}) => {
  'code': 0,
  'data': {
    'upper': {'mid': 42},
    'cursor': {'next': page + 1, 'is_end': page >= 1, 'all_count': 3120},
    'top_replies': [
      if (page == 0)
        replyJson(
          rpid: 100,
          uname: '猫耳机研究所',
          mid: 42,
          level: 6,
          like: 5321,
          message: '配置文件放这里了，直接拿走。\n目录：1:12 硬件清单，03:40 装系统，9:30 踩过的坑',
        ),
    ],
    'replies': page == 0
        ? [
            replyJson(
              rpid: 101,
              uname: '耳朵很挑',
              like: 1200,
              upLiked: true,
              upReplied: true,
              rcount: 5,
              message: '功耗那段太实用了，正好家里也有一台闲置的。[doge]',
              content: {
                'emote': {
                  '[doge]': {'url': 'https://example.test/emote/3'},
                },
                'pictures': [
                  for (var index = 0; index < 3; index++)
                    {'img_src': 'https://example.test/picture/$index', 'img_width': 1600, 'img_height': 900},
                ],
              },
              replies: [
                replyJson(rpid: 201, root: 101, uname: '猫耳机研究所', mid: 42, level: 6, message: '闲置的最合适，记得先清灰。'),
                replyJson(rpid: 202, root: 101, uname: '旧电脑爱好者', level: 3, like: 12, message: '回复 @猫耳机研究所 :清灰加一'),
              ],
            ),
            replyJson(
              rpid: 102,
              uname: '一个名字特别特别长的用户用来看看名字会不会把等级标挤出去',
              level: 2,
              like: 88,
              liked: true,
              message: List.filled(12, '第 6 分钟那个检查方法第一次见，学到了。').join(),
            ),
            replyJson(rpid: 103, uname: '路过的猫', level: 0, message: '第一'),
          ]
        : [
            for (var index = 0; index < 3; index++)
              replyJson(rpid: 110 + index, level: index + 1, message: '第二页 $index'),
          ],
  },
};

Map<String, dynamic> threadJson({required int root, int count = 5}) => {
  'code': 0,
  'data': {
    'page': {'num': 1, 'size': 20, 'count': count},
    'replies': [
      for (var index = 0; index < count; index++)
        replyJson(rpid: 201 + index, root: root, uname: '楼中楼 $index', level: index % 7, message: '楼中楼回复 $index'),
    ],
  },
};

const spaceCardJson = <String, dynamic>{
  'code': 0,
  'data': {
    'following': false,
    'archive_count': 184,
    'like_num': 2315000,
    'card': {
      'mid': '42',
      'name': '猫耳机研究所',
      'face': 'https://example.test/face/0',
      'sign': '认真听每一首歌。更新看缘分，配置文件都在评论区置顶。',
      'fans': 326000,
      'attention': 87,
      'level_info': {'current_level': 6},
      'Official': {'title': 'bilibili 知名数码 UP 主'},
    },
    'space': {'l_img': 'https://example.test/cover/2'},
  },
};

Map<String, dynamic> spaceVideosJson({int page = 1, int total = 40, int size = 30}) => {
  'code': 0,
  'data': {
    'page': {'count': total, 'pn': page, 'ps': size},
    'list': {
      'vlist': [
        for (final (index, video) in sampleVideos(total).skip((page - 1) * size).take(size).indexed)
          {
            'bvid': 'BV1space${(page - 1) * size + index}',
            'aid': video.aid,
            'title': video.title,
            'pic': video.cover,
            'author': '猫耳机研究所',
            'mid': 42,
            'length': formatDuration(video.durationSec),
            'play': video.views,
            'video_review': video.danmakuCount,
            'created': video.pubdate,
          },
      ],
    },
  },
};

Map<String, dynamic> dynamicJson(
  String id, {
  String type = 'DYNAMIC_TYPE_WORD',
  String name = '猫耳机研究所',
  int mid = 42,
  String? text,
  Map<String, dynamic>? major,
  Map<String, dynamic>? orig,
  String action = '',
}) => {
  'id_str': id,
  'type': type,
  'modules': {
    'module_author': {
      'name': name,
      'mid': mid,
      'face': 'https://example.test/face/0',
      'pub_time': '昨天 12:30',
      'pub_action': action,
    },
    'module_dynamic': {
      'desc': text == null ? null : {'text': text},
      'major': major,
    },
    'module_stat': {
      'forward': {'count': 12},
      'comment': {'count': 340},
      'like': {'count': 15200},
    },
  },
  'orig': ?orig,
};

Map<String, dynamic> archiveMajor({String bvid = 'BV1dynamic01'}) => {
  'type': 'MAJOR_TYPE_ARCHIVE',
  'archive': {
    'bvid': bvid,
    'aid': '501',
    'title': '小房间声学处理实测：花 200 块能改善多少',
    'cover': 'https://example.test/cover/3',
    'duration_text': '08:26',
    'stat': {'play': '12.4万', 'danmaku': '863'},
  },
};

final dynamicsJson = <String, dynamic>{
  'code': 0,
  'data': {
    'has_more': false,
    'offset': '',
    'items': [
      dynamicJson('1001', type: 'DYNAMIC_TYPE_AV', text: '新视频来了，欢迎来挑错。', major: archiveMajor(), action: '投稿了视频'),
      dynamicJson(
        '1002',
        type: 'DYNAMIC_TYPE_DRAW',
        major: {
          'type': 'MAJOR_TYPE_OPUS',
          'opus': {
            'title': '桌面近况',
            'summary': {'text': '换了新的耳机架，终于不用挂在显示器上了。'},
            'pics': [
              for (var index = 0; index < 5; index++)
                {'url': 'https://example.test/picture/$index', 'width': 1200, 'height': 900},
            ],
          },
        },
      ),
      dynamicJson(
        '1003',
        type: 'DYNAMIC_TYPE_FORWARD',
        text: '这期讲得很清楚，推荐。',
        orig: dynamicJson(
          '900',
          type: 'DYNAMIC_TYPE_AV',
          name: '声学小课堂',
          mid: 77,
          major: archiveMajor(bvid: 'BV1origin001'),
        ),
      ),
      dynamicJson(
        '1004',
        type: 'DYNAMIC_TYPE_FORWARD',
        text: '可惜看不到了',
        orig: {'type': 'DYNAMIC_TYPE_NONE', 'modules': <String, dynamic>{}},
      ),
      dynamicJson(
        '1005',
        type: 'DYNAMIC_TYPE_ARTICLE',
        major: {
          'type': 'MAJOR_TYPE_ARTICLE',
          'article': {
            'title': '无损播放链路检查清单',
            'desc': '从文件到耳机，一步一步排除重采样。',
            'covers': ['https://example.test/cover/4'],
            'jump_url': '//www.bilibili.com/read/cv1',
          },
        },
      ),
      dynamicJson(
        '1006',
        type: 'DYNAMIC_TYPE_LIVE_RCMD',
        major: {'type': 'MAJOR_TYPE_LIVE_RCMD', 'live_rcmd': <String, dynamic>{}},
      ),
    ],
  },
};

int daysAgo(int days) {
  final now = DateTime.now();
  return DateTime(now.year, now.month, now.day - days).millisecondsSinceEpoch ~/ 1000 + (days == 0 ? 0 : 3600);
}

Map<String, dynamic> historyJson({bool first = true}) => {
  'code': 0,
  'data': {
    'cursor': first
        ? {'max': 88, 'view_at': 1700000000, 'business': 'archive'}
        : {'max': 0, 'view_at': 0, 'business': ''},
    'list': [
      for (final (index, video) in sampleVideos(first ? 7 : 2).indexed)
        {
          'title': video.title,
          'cover': video.cover,
          'author_name': video.upName,
          'author_mid': 300 + index,
          'view_at': daysAgo(first ? const [0, 0, 1, 1, 1, 6, 9][index] : 20),
          'progress': const [35, -1, 60, 0, 200, 80, 10][index],
          'duration': video.durationSec,
          'history': {
            'bvid': first ? video.bvid : 'BV1older00$index',
            'oid': video.aid,
            'cid': 7000 + index,
            'page': 1,
          },
        },
    ],
  },
};

/// 收藏夹：第一页 20 个，其中第 3 个已经失效；第二页 2 个。
Map<String, dynamic> folderJson({int page = 1}) => {
  'code': 0,
  'data': {
    'has_more': page == 1,
    'medias': [
      for (final (index, video) in sampleVideos(page == 1 ? 20 : 2).indexed)
        {
          'id': page * 1000 + index,
          'type': 2,
          'title': page == 1 && index == 2 ? '已失效视频' : video.title,
          'cover': video.cover,
          'duration': video.durationSec,
          'upper': {'mid': 300, 'name': video.upName},
          'bvid': 'BV1fav${page}x$index',
          'attr': page == 1 && index == 2 ? 9 : 0,
          'cnt_info': {'play': video.views, 'danmaku': video.danmakuCount},
        },
    ],
  },
};

final watchLaterJson = <String, dynamic>{
  'code': 0,
  'data': {
    'count': 3,
    'list': [
      for (final (index, video) in sampleVideos(3).indexed)
        {
          'aid': video.aid,
          'bvid': video.bvid,
          'title': video.title,
          'pic': video.cover,
          'duration': video.durationSec,
          'owner': {'mid': 300, 'name': video.upName},
          'stat': {'view': video.views, 'danmaku': video.danmakuCount},
          'progress': index == 0 ? 40 : 0,
          'cid': 8000 + index,
        },
    ],
  },
};

/// 默认不登录、播放器和设置都是假的中枢。
Future<VideoHub> fakeHub({
  required FakeVideoPlayer player,

  /// 关掉后再开视频会新建播放器；要测这个时从这里给新的。
  FakeVideoPlayer Function()? nextPlayer,
  FakeBiliClient? client,
  PlayerController? music,
  VideoSettingsStore? store,
  math.Random? random,
}) async {
  // 页面第一次打开时会读本机存的登录信息，先读好，免得把测试设的账号换回游客
  final account = BiliSession.instance.account;
  await BiliSession.instance.ensureLoaded();
  useAccount(account);
  return VideoHub(
    client: client ?? FakeBiliClient(),
    store: store ?? await VideoSettingsStore.open(),
    createSurface: ({required onOutputError}) =>
        fakeSurface(nextPlayer?.call() ?? player)(onOutputError: onOutputError),
    probe: (_) async => true,
    music: music,
    random: random,
  );
}

/// 把中枢和页面一起放进界面树，页面撤掉时跟着释放（否则定时器会留到测试结束）。
class HubHost extends StatefulWidget {
  const HubHost({super.key, required this.hub, required this.child});

  final VideoHub hub;
  final Widget child;

  @override
  State<HubHost> createState() => _HubHostState();
}

class _HubHostState extends State<HubHost> {
  @override
  void dispose() {
    widget.hub.dispose();
    widget.hub.music?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
