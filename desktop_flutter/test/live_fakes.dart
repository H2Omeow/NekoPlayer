import 'dart:async';

import 'package:nekoplayer_desktop/video/bili_live_chat.dart';

import 'video_fakes.dart';

/// 直播接口的样本，按真实返回裁剪过，名字和地址都换成了示例。
Map<String, dynamic> _ok(Object? data) => {'code': 0, 'message': '0', 'data': data};

Map<String, dynamic> livePlayJson({int status = 1, int quality = 250, bool portrait = false}) => {
  'room_id': 5001,
  'live_status': status,
  'is_portrait': portrait,
  'is_locked': false,
  'encrypted': false,
  'playurl_info': status != 1
      ? null
      : {
          'playurl': {
            'g_qn_desc': [
              {'qn': 10000, 'desc': '原画'},
              {'qn': 400, 'desc': '蓝光'},
              {'qn': 250, 'desc': '超清'},
            ],
            'stream': [
              {
                'protocol_name': 'http_hls',
                'format': [
                  {
                    'format_name': 'ts',
                    'codec': [_codec('avc', '/hls/1.m3u8?', quality)],
                  },
                ],
              },
              {
                'protocol_name': 'http_stream',
                'format': [
                  {
                    'format_name': 'flv',
                    'codec': [_codec('hevc', '/live/265.flv?', quality), _codec('avc', '/live/264.flv?', quality)],
                  },
                ],
              },
            ],
          },
        },
};

Map<String, dynamic> _codec(String name, String path, int quality) => {
  'codec_name': name,
  'current_qn': quality,
  'accept_qn': [10000, 400, 250],
  'base_url': path,
  'url_info': [
    {'host': 'https://a.example.test', 'extra': 'sign=1'},
    {'host': 'https://b.example.test', 'extra': 'sign=2'},
  ],
};

final liveRoomJson = {
  'room_info': {
    'room_id': 5001,
    'uid': 42,
    'title': '深夜写代码，顺便放点歌',
    'cover': 'https://example.test/cover/1',
    'live_status': 1,
    'live_start_time': DateTime.now().millisecondsSinceEpoch ~/ 1000 - 5000,
    'parent_area_name': '生活',
    'area_name': '编程',
    'tags': '编程,音乐,聊天',
    'online': 1200,
    'description': '<p>每晚八点开播</p><p>聊聊播放器和猫&nbsp;</p>',
  },
  'anchor_info': {
    'base_info': {'uname': '猫耳机研究所', 'face': 'https://example.test/face/0'},
    'relation_info': {'attention': 326000},
  },
  'news_info': {'content': '周五休息一天'},
  'watched_show': {'text_large': '2.7万人看过'},
  'like_info_v3': {'total_likes': 42587},
  'guard_info': {'count': 23},
  'super_chat_info': {
    'message_list': [
      {
        'id': 1,
        'price': 30,
        'message': '这首歌叫什么名字呀',
        'end_time': 4000000000,
        'uid': 9,
        'user_info': {'uname': '夜猫子', 'face': ''},
      },
    ],
  },
};

Map<String, dynamic> liveCardJson(int index) => {
  'roomid': 5001 + index,
  'uid': 42 + index,
  'title': const ['深夜写代码，顺便放点歌', '学习直播间｜一起背单词', '电台点歌，来了就能听', '今天把这个游戏打通关'][index % 4],
  'uname': const ['猫耳机研究所', '图书馆的灯', '阿黄电台', '橘座日常'][index % 4],
  'user_cover': 'https://example.test/cover/${index + 1}',
  'face': 'https://example.test/face/$index',
  'area_v2_name': const ['编程', '陪伴学习', '电台', '单机游戏'][index % 4],
  'watched_show': {'text_large': '${index + 2}.7万人看过'},
  'online': 1200 * (index + 1),
};

/// 给假接口登记直播用到的路径。[status] 是房间现在的状态。
void serveLive(FakeBiliClient client, {int Function()? status, Map<String, dynamic>? play}) {
  Map<String, dynamic> list(int from) => _ok({
    'count': 60,
    'list': [for (var index = 0; index < 30; index++) liveCardJson(from + index)],
  });
  client.routes.addAll({
    '/xlive/web-room/v2/index/getRoomPlayInfo': (_) => _ok(play ?? livePlayJson(status: status?.call() ?? 1)),
    '/xlive/web-room/v1/index/getInfoByRoom': (_) => _ok({
      ...liveRoomJson,
      'room_info': {...liveRoomJson['room_info']!, 'live_status': status?.call() ?? 1},
    }),
    '/xlive/web-room/v1/index/getDanmuInfo': (_) => _ok({'token': 't', 'host_list': <Object>[]}),
    '/room/v1/Danmu/getConf': (_) => _ok({'token': 't', 'host_server_list': <Object>[]}),
    '/xlive/web-room/v1/index/getInfoByUser': (_) => _ok({
      'property': {
        'danmu': {'length': 30},
      },
    }),
    '/live/getRoundPlayVideo': (_) => _ok({'bvid': 'BV1round', 'cid': 77, 'title': '上次的录像', 'play_time': 65}),
    '/room/v1/Area/getList': (_) => _ok([
      for (final (id, name, children) in const [
        (1, '娱乐', ['视频唱见', '舞见', '电台']),
        (2, '网游', ['射击', '策略']),
        (11, '知识', ['陪伴学习', '编程', '科普']),
      ])
        {
          'id': id,
          'name': name,
          'list': [
            for (final (index, child) in children.indexed) {'id': '${id * 100 + index}', 'name': child},
          ],
        },
    ]),
    '/room/v3/area/getRoomList': (uri) => list(4 + (int.parse(uri.queryParameters['page']!) - 1) * 30),
    '/xlive/web-interface/v1/webMain/getMoreRecList': (_) => _ok({
      'recommend_room_list': [for (var index = 0; index < 6; index++) liveCardJson(index)],
    }),
    '/xlive/web-ucenter/user/following': (_) => _ok({
      'totalPage': 1,
      'list': [
        for (var index = 0; index < 4; index++)
          {...liveCardJson(index), 'live_status': index < 3 ? 1 : 0, 'text_small': '1.2万'},
      ],
    }),
    '/room/v1/Room/get_status_info_by_uids': (_) => _ok({
      '42': {
        'live_status': 1,
        'room_id': 5001,
        'title': '深夜写代码，顺便放点歌',
        'uname': '猫耳机研究所',
        'cover_from_user': 'https://example.test/cover/1',
        'area_v2_name': '编程',
        'online': 1200,
      },
    }),
    '/xlive/general-interface/v1/rank/queryContributionRank': (_) => _ok({
      'item': [
        for (var index = 0; index < 12; index++)
          {'rank': index + 1, 'uid': 900 + index, 'name': '听众 ${index + 1}', 'score': 9000 ~/ (index + 1), 'face': ''},
      ],
    }),
    '/xlive/app-room/v2/guardTab/topListNew': (uri) {
      Object user(int rank) => {
        'rank': rank,
        'uinfo': {
          'uid': 700 + rank,
          'base': {'name': '船员 $rank', 'face': ''},
          'guard': {'level': 3},
        },
      };
      final first = uri.queryParameters['page'] == '1';
      return _ok({
        'info': {'page': 2},
        'top3': [for (var rank = 1; rank <= 3; rank++) user(rank)],
        'list': [for (var rank = first ? 4 : 24; rank < (first ? 24 : 27); rank++) user(rank)],
      });
    },
    '/xlive/web-ucenter/v1/report/GetReportPageInfo': (_) => _ok({
      'tags': ['违法违规', '低俗色情', '垃圾广告', '引战骂人', '未成年人相关', '其他'],
    }),
    '/x/web-interface/wbi/search/type': (uri) => searchJson(uri.queryParameters['search_type']!),
    '/x/article/view': (_) => articleJson,
  });
}

/// 永远连不上的弹幕连接，测试自己把消息喂给会话。
LiveChat silentChat(int roomId) => LiveChat(
  roomId: roomId,
  server: () => Completer<LiveChatServer>().future,
  onConnected: (_) {},
  onEvents: (_) {},
);

Map<String, dynamic> searchJson(String type) => _ok({
  'numPages': 2,
  'result': switch (type) {
    'live_room' => [
      for (var index = 0; index < 8; index++)
        {
          ...liveCardJson(index),
          'title': '<em class="keyword">猫</em>的直播间 $index',
          'cover': '//example.test/cover/$index',
          'cate_name': '生活',
        },
    ],
    'bili_user' => [
      for (var index = 0; index < 6; index++)
        {
          'mid': 42 + index,
          'uname': const ['猫耳机研究所', '橘座日常', '代码与猫'][index % 3],
          'upic': '//example.test/face/$index',
          'usign': '每天给猫拍一张照片，拍到它同意为止',
          'fans': 326000 ~/ (index + 1),
          'videos': 184,
          'is_live': index == 0 ? 1 : 0,
          'room_id': 5001,
          'official_verify': {'desc': index == 1 ? '知名宠物 UP 主' : ''},
        },
    ],
    'article' => [
      for (var index = 0; index < 6; index++)
        {
          'id': 100 + index,
          'title': '给<em class="keyword">猫</em>听的歌单：哪些声音会让它们放松',
          'desc': '猫的听力范围比人宽得多，这篇整理了几种它们不讨厌的声音，也说说哪些最好别放。',
          'image_urls': ['//example.test/cover/$index'],
          'author': '声学小课堂',
          'view': 52000,
          'like': 1300,
        },
    ],
    _ => [
      for (var index = 0; index < 4; index++)
        {
          'season_id': 33 + index,
          'title': '<em class="keyword">猫</em>的报恩',
          'cover': 'https://example.test/cover/$index',
          'season_type_name': type == 'media_ft' ? '电影' : '番剧',
          'pubtime': 1027090800,
          'areas': '日本',
          'styles': '奇幻/冒险',
          'desc': '女孩在路上救了一只猫，后来被带去了猫的国度。',
          'media_score': {'score': 9.6},
          'index_show': '全 1 话',
        },
    ],
  },
});

final articleJson = _ok({
  'title': '给猫听的歌单',
  'publish_time': 1730000000,
  'author': {'mid': 42, 'name': '声学小课堂', 'face': 'https://example.test/face/3'},
  'stats': {'view': 52000, 'like': 1300},
  'opus': {
    'content': {
      'paragraphs': [
        {
          'para_type': 1,
          'format': {'heading_type': 1},
          'text': {
            'nodes': [
              {
                'word': {'words': '猫能听见什么'},
              },
            ],
          },
        },
        {
          'para_type': 1,
          'text': {
            'nodes': [
              {
                'word': {'words': '猫的听力范围比人宽得多，高的部分能到 '},
              },
              {
                'word': {
                  'words': '64 千赫',
                  'style': {'bold': true},
                },
              },
              {
                'word': {'words': '。可以先看看'},
              },
              {
                'link': {'show_text': '这个视频', 'link': '//www.bilibili.com/video/BV1xx411c7mD'},
              },
            ],
          },
        },
        {
          'para_type': 2,
          'pic': {
            'pics': [
              {'url': 'https://example.test/cover/2', 'width': 1600, 'height': 900},
            ],
          },
        },
        {
          'para_type': 4,
          'text': {
            'nodes': [
              {
                'word': {'words': '声音不用大，猫觉得刚好的时候人几乎听不见。'},
              },
            ],
          },
        },
        for (final (index, text) in const ['大提琴独奏', '下雨的声音', '慢速的钢琴曲'].indexed)
          {
            'para_type': 5,
            'format': {
              'list_format': {'level': 1, 'order': index + 1},
            },
            'text': {
              'nodes': [
                {
                  'word': {'words': text},
                },
              ],
            },
          },
        {
          'para_type': 7,
          'code': {'content': 'play(rain, volume: 20)'},
        },
      ],
    },
  },
});
