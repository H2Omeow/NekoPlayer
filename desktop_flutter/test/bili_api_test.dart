import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_episodes.dart';
import 'package:nekoplayer_desktop/video/bili_mine.dart';
import 'package:nekoplayer_desktop/video/bili_replies.dart';
import 'package:nekoplayer_desktop/video/bili_space.dart';
import 'package:nekoplayer_desktop/video/bili_story.dart';
import 'package:nekoplayer_desktop/video/bili_suggest.dart';

import 'video_fakes.dart';

/// 真实返回裁剪出来的样本，用户名、头像和编号都换掉了。
Map<String, dynamic> fixture(String name) =>
    jsonDecode(File('test/fixtures/$name').readAsStringSync()) as Map<String, dynamic>;

void main() {
  group('评论', () {
    test('解析真实返回：置顶单独放、等级、表情、图片、楼中楼', () {
      final page = parseReplyPage(fixture('bili_reply.json'), first: true);
      expect(page.total, 1319);
      expect(page.upMid, 900001);
      expect(
        [...page.top, ...page.items].map((reply) => reply.rpid).toSet(),
        hasLength(page.top.length + page.items.length),
      );
      final all = [...page.top, ...page.items];
      expect(all.every((reply) => reply.uname.startsWith('示例用户') && reply.level <= 6), isTrue);
      final emoted = all.firstWhere((reply) => reply.emotes.isNotEmpty);
      expect(emoted.emotes.keys, contains('[喜极而泣]'));
      expect(replySegments(emoted.message, emoted.emotes).whereType<ReplyEmote>(), hasLength(3));
      expect(emoted.pictures, isNotEmpty);
      expect(all.any((reply) => reply.replies.isNotEmpty && reply.replies.first.root == reply.rpid), isTrue);
      final timed = all.firstWhere((reply) => reply.message.startsWith('3:09'));
      final time = replySegments(timed.message, const {}).first as ReplyTime;
      expect(time.position, const Duration(minutes: 3, seconds: 9));
    });

    test('翻到后面时不再重复给置顶', () {
      expect(parseReplyPage(replyPageJson(), first: false).top, isEmpty);
      expect(parseReplyPage(replyPageJson(), first: false).items.map((reply) => reply.rpid), isNot(contains(100)));
    });

    test('楼中楼请求带上楼号和页码', () async {
      final client = FakeBiliClient();
      client.routes['/x/v2/reply/reply'] = (_) => fixture('bili_reply_thread.json');
      final thread = await client.replies.thread(1, 5001, page: 2);
      expect(thread.total, 18);
      expect(thread.items, hasLength(4));
      expect(client.requests.single.queryParameters, containsPair('root', '5001'));
      expect(client.requests.single.queryParameters, containsPair('pn', '2'));
    });

    test('时间点：只认像时间的数字', () {
      List<String> times(String text) =>
          replySegments(text, const {}).whereType<ReplyTime>().map((item) => item.text).toList();
      expect(times('看 12:34 和 1:02:03，还有 9：30'), ['12:34', '1:02:03', '9：30']);
      expect(times('2025:12:16:30 比分 3:75 版本1.2:30'), isEmpty);
      expect(times('1:75:00'), isEmpty);
      expect(times('目录：1:12 开头'), ['1:12'], reason: '中文冒号后面紧跟着时间很常见');
      expect(
        (replySegments('1:02:03', const {}).single as ReplyTime).position,
        const Duration(hours: 1, minutes: 2, seconds: 3),
      );
    });

    test('转义只还原一次，尖括号里的字不丢', () {
      expect(cleanEntities('a &lt;b&gt; &amp;lt; &quot;c&quot;'), 'a <b> &lt; "c"');
    });

    test('发回复带 root 和 parent；服务端没带回内容时用已知信息拼一条', () async {
      useAccount(member);
      addTearDown(() => useAccount(guest));
      final client = FakeBiliClient();
      final added = await client.replies.add(7, '你好', root: 101, parent: 202);
      expect(client.posts.single.path, '/x/v2/reply/add');
      expect(client.posts.single.data, {
        'type': '1',
        'oid': '7',
        'message': '你好',
        'plat': '1',
        'root': '101',
        'parent': '202',
      });
      expect((added.uname, added.message, added.root), ('示例账号', '你好', 101));
    });
  });

  group('搜索推荐', () {
    test('真实返回：匹配上的部分单独成段', () {
      final items = parseSuggestions(fixture('bili_suggest.json'));
      expect(items.map((item) => item.value), ['猫和老鼠', '猫', '猫meme', '猫猫']);
      expect(items.first.parts, [(text: '猫', hit: true), (text: '和老鼠', hit: false)]);
    });

    test('没有推荐时 result 是空数组', () {
      expect(parseSuggestions({'code': 0, 'result': <dynamic>[]}), isEmpty);
      expect(parseSuggestions({'code': 0}), isEmpty);
      expect(suggestionParts('', '猫'), [(text: '猫', hit: false)]);
    });
  });

  group('分 P 与合集', () {
    test('分 P 缺标题或页码时照样能用', () {
      final parts = parseParts([
        {'cid': 1, 'page': 1, 'part': '序', 'duration': 60},
        {'cid': 2, 'part': null},
        {'cid': 0, 'part': '坏的'},
      ]);
      expect(parts.map((part) => (part.cid, part.page, part.title)), [(1, 1, '序'), (2, 2, '')]);
    });

    test('多个小节摊平成一个列表，只有一个小节时不写节名', () {
      Map<String, dynamic> section(String title, List<String> ids) => {
        'title': title,
        'episodes': [
          for (final id in ids)
            {
              'bvid': id,
              'aid': 1,
              'cid': 2,
              'title': id,
              'arc': {
                'pic': '//i0.hdslb.com/a.jpg',
                'duration': 90,
                'stat': {'view': 3},
              },
            },
        ],
      };
      final season = parseSeason({
        'id': 5,
        'title': '合集',
        'sections': [
          section('上', ['a', 'b']),
          section('下', ['c']),
        ],
      })!;
      expect(season.episodes.map((item) => (item.bvid, item.section)), [('a', '上'), ('b', '上'), ('c', '下')]);
      expect(season.episodes.first.cover, startsWith('https://'));
      expect(season.indexOf('c'), 2);
      expect(
        parseSeason({
          'sections': [
            section('正片', ['a']),
          ],
        })!.episodes.single.section,
        isEmpty,
      );
      expect(parseSeason({'sections': <dynamic>[]}), isNull);
      expect(parseSeason(null), isNull);
    });
  });

  group('互动视频', () {
    test('条件表达式', () {
      const values = <String, num>{'a': 3, 'b': 0, 'v_1': 7};
      bool test(String source) => storyCondition(source, values);
      expect(test(''), isTrue);
      expect(test(r'$a>=1 && $b==0'), isTrue);
      expect(test(r'$a>3 || $b!=0'), isFalse);
      expect(test(r'!($a==3)'), isFalse);
      expect(test(r'($a+1)*2==8 && $v_1-$a>=4'), isTrue);
      expect(test(r'$a+2*$b-1 == 2'), isTrue, reason: '乘除先于加减');
      expect(test(r'$missing==0'), isTrue, reason: '没见过的变量当 0');
    });

    test('写错的表达式当作成立，不会崩', () {
      for (final source in [r'$a >=', r'$a ?? 1', '((((', r'$a/0>1', 'abc', '&&', '(' * 500, r'1 2 3']) {
        expect(storyCondition(source, const {'a': 1}), isTrue, reason: source);
      }
    });

    test('动作按顺序执行，写错的那句跳过', () {
      final values = <String, num>{'a': 1};
      storyAction(r'$a=$a+1;$b = $a*10; 乱写 ;$c=(1;$d=$b-5', values);
      expect(values, {'a': 2, 'b': 20, 'd': 15});
      storyAction('', values);
      expect(values['a'], 2);
    });

    StoryNode node(
      int id,
      List<Map<String, dynamic>> choices, {
      Map<String, dynamic> extra = const {},
      List<dynamic>? vars,
    }) => parseStoryNode({
      'edge_id': id,
      'is_leaf': choices.isEmpty ? 1 : 0,
      'hidden_vars': ?vars,
      'edges': {
        'dimension': {'width': 1920, 'height': 1080},
        'questions': [
          if (choices.isNotEmpty)
            {'type': 1, 'start_time_r': 5000, 'duration': -1, 'pause_video': 1, 'choices': choices, ...extra},
        ],
      },
    });

    test('选择会改变量，条件不成立的选项不出现，退回时变量一起退', () {
      final root = node(
        1,
        [
          {'id': 2, 'cid': 22, 'option': '送花', 'native_action': r'$love=$love+2'},
          {'id': 3, 'cid': 33, 'option': '走开', 'is_default': 1},
        ],
        vars: [
          {'id_v2': r'$love', 'value': 1, 'type': 1, 'is_show': 1, 'name': '好感度'},
          {'id_v2': r'$dice', 'value': 0, 'type': 2, 'is_show': 0, 'name': '骰子'},
        ],
      );
      final run = StoryRun(root, 11, random: math.Random(1));
      expect(run.shownValues, [(name: '好感度', value: 1)]);
      expect(run.values['dice'], inInclusiveRange(1, 100));
      expect(run.defaultChoice!.text, '走开');
      expect(run.canGoBack, isFalse);

      final next = node(2, [
        {'id': 4, 'cid': 44, 'option': '表白', 'condition': r'$love>=3'},
        {'id': 5, 'cid': 55, 'option': '再见', 'condition': r'$love<3'},
      ]);
      run.advance(run.choices.first, next);
      expect(run.cid, 22);
      expect(run.shownValues.single.value, 3);
      expect(run.choices.map((choice) => choice.text), ['表白']);

      run.advance(run.choices.first, node(4, const []));
      expect(run.node.ending, isTrue);
      run.back();
      expect((run.cid, run.node.edgeId, run.values['love']), (22, 2, 3));
      run.back();
      expect((run.cid, run.values['love'], run.canGoBack), (11, 1, false));
      run.advance(run.choices.first, next);
      run.restart();
      expect((run.cid, run.values['love'], run.canGoBack), (11, 1, false));
    });

    test('条件全不成立时退回全部选项，剧情不会卡死', () {
      final run = StoryRun(
        node(1, [
          {'id': 2, 'cid': 2, 'option': '甲', 'condition': '1==2'},
          {'id': 3, 'cid': 3, 'option': '乙', 'condition': '1==2'},
        ]),
        1,
      );
      expect(run.choices, hasLength(2));
    });

    test('类型 0、没有文字的选项是自动跳转；类型 2 有坐标才摆在画面上', () {
      expect(
        node(
          1,
          [
            {'id': 2, 'cid': 2, 'option': '甲'},
          ],
          extra: {'type': 0},
        ).question!.silent,
        isTrue,
      );
      expect(
        node(1, [
          {'id': 2, 'cid': 2, 'option': ''},
        ]).question!.silent,
        isTrue,
      );
      final placed = node(
        1,
        [
          {'id': 2, 'cid': 2, 'option': '甲', 'x': 960, 'y': 540},
        ],
        extra: {'type': 2},
      );
      expect(placed.question!.positioned, isTrue);
      expect(
        node(
          1,
          [
            {'id': 2, 'cid': 2, 'option': '甲'},
          ],
          extra: {'type': 2},
        ).question!.positioned,
        isFalse,
      );
    });
  });

  group('UP 主主页', () {
    test('头部资料', () {
      final card = parseSpaceCard(spaceCardJson);
      expect((card.name, card.level, card.fans, card.archiveCount, card.likes), ('猫耳机研究所', 6, 326000, 184, 2315000));
      expect(card.official, 'bilibili 知名数码 UP 主');
      expect(() => parseSpaceCard({'code': 0, 'data': null}), throwsA(isA<BiliException>()));
    });

    test('视频列表带排序、关键词；被风控时说明是限制访问', () async {
      final client = FakeBiliClient();
      final page = await client.space.videos(42, page: 2, order: BiliSpaceOrder.played, keyword: ' 耳机 ');
      expect(page.total, 40);
      expect(page.items, hasLength(10));
      expect(page.items.first.upMid, 42);
      final query = client.requests.single.queryParameters;
      expect((query['pn'], query['order'], query['keyword']), ('2', 'click', '耳机'));
      expect(
        () => parseSpaceVideos({
          'code': 0,
          'data': {'v_voucher': 'x'},
        }, 42),
        throwsA(isA<BiliException>().having((failure) => failure.restricted, 'restricted', isTrue)),
      );
    });

    test('动态的各种类型', () async {
      final items = (await FakeBiliClient().space.dynamics(42)).items;
      expect(items, hasLength(6));
      final [video, draw, forward, missing, article, live] = items;
      expect((video.video!.bvid, video.video!.views, video.video!.durationSec), ('BV1dynamic01', 124000, 506));
      expect((draw.title, draw.images.length), ('桌面近况', 5));
      expect(forward.text, '这期讲得很清楚，推荐。');
      expect(forward.origin!.name, '声学小课堂');
      expect(forward.origin!.video!.bvid, 'BV1origin001');
      expect(missing.originMissing, isTrue);
      expect(article.link!.url, 'https://www.bilibili.com/read/cv1');
      expect(live.recognized, isFalse);
      expect(live.webUrl, 'https://t.bilibili.com/1006');
      expect((live.likes, live.comments, live.forwards), (15200, 340, 12));
    });

    test('老的图片动态和只有文字的动态', () {
      final old = parseDynamic(
        dynamicJson(
          '1',
          text: '文字',
          major: {
            'type': 'MAJOR_TYPE_DRAW',
            'draw': {
              'items': [
                {'src': 'http://i0.hdslb.com/a.jpg', 'width': 1, 'height': 2},
              ],
            },
          },
        ),
      );
      expect((old.text, old.images.single.url), ('文字', 'https://i0.hdslb.com/a.jpg'));
      final word = parseDynamic(dynamicJson('2', text: '只有文字'));
      expect((word.text, word.recognized, word.images.length), ('只有文字', true, 0));
      expect(parseDynamic(const {}).id, '');
    });
  });

  group('我的 B 站', () {
    test('账号头部', () async {
      final profile = await FakeBiliClient().mine.profile();
      expect((profile.mid, profile.level, profile.coins, profile.following, profile.follower), (7, 5, 128.5, 213, 12));
    });

    test('登录失效抛出需要登录，不当成空列表', () async {
      final client = FakeBiliClient();
      client.routes['/x/web-interface/history/cursor'] = (_) => {'code': -101, 'message': '账号未登录'};
      client.routes['/x/web-interface/nav'] = (_) => {
        'code': -101,
        'data': {'isLogin': false},
      };
      final needsLogin = throwsA(isA<BiliException>().having((failure) => failure.needsLogin, 'needsLogin', isTrue));
      await expectLater(client.mine.history(), needsLogin);
      await expectLater(client.mine.profile(), needsLogin);
    });

    test('历史记录：进度、看完、翻页位置', () async {
      final client = FakeBiliClient();
      final first = await client.mine.history();
      expect(first.items, hasLength(7));
      expect((first.items[0].progressSec, first.items[0].cid, first.items[0].finished), (35, 7000, false));
      expect((first.items[1].finished, first.items[1].progress), (true, 1));
      expect(first.hasMore, isTrue);
      final second = await client.mine.history(cursor: first.next);
      final query = client.requests.last.queryParameters;
      expect((query['max'], query['view_at'], query['business']), ('88', '1700000000', 'archive'));
      expect(second.hasMore, isFalse);
    });

    test('收藏夹里失效的视频有标记', () async {
      final page = await FakeBiliClient().mine.folder(11);
      expect(page.hasMore, isTrue);
      expect(page.items.where((item) => item.invalid), hasLength(1));
    });

    test('今天、昨天、更早', () {
      final now = DateTime(2025, 3, 1, 0, 30);
      int at(DateTime time) => time.millisecondsSinceEpoch ~/ 1000;
      expect(historyDay(at(DateTime(2025, 3, 1, 0, 5)), now: now), HistoryDay.today);
      expect(historyDay(at(DateTime(2025, 2, 28, 23, 59)), now: now), HistoryDay.yesterday);
      expect(historyDay(at(DateTime(2025, 2, 28)), now: now), HistoryDay.yesterday);
      expect(historyDay(at(DateTime(2025, 2, 27, 23, 59)), now: now), HistoryDay.earlier);
    });
  });
}
