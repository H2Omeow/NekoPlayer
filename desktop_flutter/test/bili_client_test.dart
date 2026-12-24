import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:nekoplayer_desktop/video/bili_playback.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('wbiQuery', () {
    test('sorts keys and encodes spaces as %20, not +', () {
      final query = wbiQuery({'keyword': 'lofi hip hop', 'page': '1', 'wts': '1700000000'});
      expect(query, 'keyword=lofi%20hip%20hop&page=1&wts=1700000000');
    });

    test("strips !'()* from values before encoding", () {
      final query = wbiQuery({'keyword': "rock'n(roll)!*"});
      expect(query, 'keyword=rocknroll');
    });

    test('percent-encodes non-ASCII as UTF-8', () {
      expect(wbiQuery({'keyword': '音乐'}), 'keyword=%E9%9F%B3%E4%B9%90');
    });
  });

  group('BiliSession.importCookie', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('drops a pasted "Cookie:" header prefix', () async {
      final session = BiliSession.instance;
      await session.importCookie('Cookie: SESSDATA=abc; bili_jct=token; DedeUserID=42');
      expect(session.cookieValue('SESSDATA'), 'abc');
      expect(session.csrf, 'token');
      expect(session.account.mid, 42);
      expect(session.cookieHeader.toLowerCase().contains('cookie:'), isFalse);
    });

    test('accepts newline separated cookies', () async {
      final session = BiliSession.instance;
      await session.importCookie('SESSDATA=abc\nbili_jct=token');
      expect(session.cookieValue('SESSDATA'), 'abc');
      expect(session.csrf, 'token');
    });
  });

  test('BiliException marks login problems', () {
    expect(const BiliException('x', -101).needsLogin, isTrue);
    expect(const BiliException('x', -111).needsLogin, isTrue);
    expect(const BiliException('x', 65006).needsLogin, isFalse);
  });

  group('DASH 取流', dashTests);
  group('播放器取流辅助', playbackHelperTests);
}

/// 一路 DASH 视频流的假数据；[camel] 为 true 时用驼峰字段名（baseUrl/backupUrl）。
Map<String, Object?> _video(int id, int codec, {bool camel = false, int bandwidth = 1000}) => {
  'id': id,
  camel ? 'baseUrl' : 'base_url': 'https://cdn.example/v-$id-$codec.m4s',
  camel ? 'backupUrl' : 'backup_url': ['https://backup.example/v-$id-$codec.m4s'],
  'bandwidth': bandwidth,
  'codecid': codec,
  'width': 1920,
  'height': 1080,
  camel ? 'frameRate' : 'frame_rate': '30.000',
};

Map<String, Object?> _audio(int id, int bandwidth) => {
  'id': id,
  'base_url': 'https://cdn.example/a-$id.m4s',
  'backup_url': ['https://backup.example/a-$id.m4s'],
  'bandwidth': bandwidth,
  'codecid': 0,
};

Map<String, Object?> _dashData({
  required List<Map<String, Object?>> videos,
  List<Map<String, Object?>>? audios,
  List<int> accept = const [120, 116, 112, 80, 64, 32, 16],
  List<String> labels = const ['超清 4K', '高清 1080P60', '高清 1080P+', '高清 1080P', '高清 720P', '清晰 480P', '流畅 360P'],
}) => {
  'quality': 80,
  'accept_quality': accept,
  'accept_description': labels,
  'dash': {
    'video': videos,
    'audio': ?audios,
    'dolby': {'type': 1, 'audio': [_audio(30250, 999999)]},
    'flac': {'audio': _audio(30251, 999999)},
  },
};

void dashTests() {
  group('BiliDashStream.fromJson', () {
    test('认下划线字段名', () {
      final stream = BiliDashStream.fromJson(_video(80, 7))!;
      expect(stream.id, 80);
      expect(stream.url, 'https://cdn.example/v-80-7.m4s');
      expect(stream.backupUrls, ['https://backup.example/v-80-7.m4s']);
      expect(stream.codecId, 7);
      expect(stream.bandwidth, 1000);
      expect(stream.width, 1920);
      expect(stream.height, 1080);
      expect(stream.frameRate, '30.000');
    });

    test('认驼峰字段名', () {
      final stream = BiliDashStream.fromJson(_video(64, 12, camel: true))!;
      expect(stream.url, 'https://cdn.example/v-64-12.m4s');
      expect(stream.backupUrls, ['https://backup.example/v-64-12.m4s']);
      expect(stream.frameRate, '30.000');
      expect(stream.urls, [
        'https://cdn.example/v-64-12.m4s',
        'https://backup.example/v-64-12.m4s',
      ]);
    });

    test('两种写法同时出现时合并去重，并补全 // 开头的地址', () {
      final stream = BiliDashStream.fromJson({
        'id': 80,
        'base_url': '//cdn.example/a.m4s',
        'baseUrl': 'https://cdn.example/a.m4s',
        'backup_url': ['https://b1.example/a.m4s', ''],
        'backupUrl': ['https://b1.example/a.m4s', 'https://b2.example/a.m4s'],
      })!;
      expect(stream.url, 'https://cdn.example/a.m4s');
      expect(stream.backupUrls, ['https://b1.example/a.m4s', 'https://b2.example/a.m4s']);
    });

    test('用户分享带宽的节点排到最后', () {
      final stream = BiliDashStream.fromJson({
        'id': 30232,
        'base_url': 'https://xy1x2x3x4xy.mcdn.bilivideo.cn:8082/a.m4s',
        'backup_url': ['https://upos-sz-mirror.bilivideo.com/a.m4s?from=mcdn.bilivideo.cn', 'https://b2.example/a.m4s'],
      })!;
      expect(stream.url, 'https://upos-sz-mirror.bilivideo.com/a.m4s?from=mcdn.bilivideo.cn');
      expect(stream.backupUrls, ['https://b2.example/a.m4s', 'https://xy1x2x3x4xy.mcdn.bilivideo.cn:8082/a.m4s']);
    });

    test('主地址缺失时用第一个备用地址顶上；完全没有地址返回 null', () {
      final stream = BiliDashStream.fromJson({
        'id': 32,
        'base_url': '',
        'backupUrl': ['https://b1.example/a.m4s'],
      })!;
      expect(stream.url, 'https://b1.example/a.m4s');
      expect(stream.backupUrls, isEmpty);
      expect(BiliDashStream.fromJson({'id': 32}), isNull);
      expect(BiliDashStream.fromJson('not a map'), isNull);
    });
  });

  group('选流规则', () {
    test('同一档内按 AVC > HEVC > AV1 选编码', () {
      final source = parseDashPlaySource(
        _dashData(videos: [
          _video(80, 13),
          _video(80, 12),
          _video(80, 7),
          _video(64, 13),
          _video(64, 12),
        ]),
        qn: 80,
      )!;
      expect(source.quality, 80);
      expect(source.codecId, 7);
      expect(source.url, 'https://cdn.example/v-80-7.m4s');

      final lower = parseDashPlaySource(
        _dashData(videos: [_video(64, 13), _video(64, 12)]),
        qn: 64,
      )!;
      expect(lower.codecId, 12);
    });

    test('去掉 HDR / 杜比视界 / 8K，菜单只列真正有流的档位且从高到低', () {
      final source = parseDashPlaySource(
        _dashData(videos: [
          _video(64, 7),
          _video(127, 7),
          _video(126, 12),
          _video(125, 12),
          _video(116, 7),
          _video(80, 7),
        ]),
        qn: 127,
      )!;
      expect(source.acceptQuality, [116, 80, 64]);
      expect(source.quality, 116);
    });

    test('目标清晰度：有就用，否则不超过请求的最高档，再没有就用最低档', () {
      final videos = [_video(112, 7), _video(80, 7), _video(32, 7)];
      expect(parseDashPlaySource(_dashData(videos: videos), qn: 80)!.quality, 80);
      expect(parseDashPlaySource(_dashData(videos: videos), qn: 116)!.quality, 112);
      expect(parseDashPlaySource(_dashData(videos: videos), qn: 64)!.quality, 32);
      expect(parseDashPlaySource(_dashData(videos: videos), qn: 16)!.quality, 32);

      expect(pickTargetQuality(const [], 80), isNull);
      expect(pickTargetQuality(const [64, 116, 80], 100), 80);
      expect(pickTargetQuality(const [64, 116, 80], 6), 64);
    });

    test('音频取 bandwidth 最高的一路，忽略 dolby 和 flac', () {
      final source = parseDashPlaySource(
        _dashData(
          videos: [_video(80, 7)],
          audios: [_audio(30216, 67000), _audio(30280, 190000), _audio(30232, 132000)],
        ),
        qn: 80,
      )!;
      expect(source.dash, isTrue);
      expect(source.audioId, 30280);
      expect(source.audioUrl, 'https://cdn.example/a-30280.m4s');
      expect(source.audioUrls, [
        'https://cdn.example/a-30280.m4s',
        'https://backup.example/a-30280.m4s',
      ]);
      expect(source.videoUrls, [
        'https://cdn.example/v-80-7.m4s',
        'https://backup.example/v-80-7.m4s',
      ]);
      expect(source.hasBackups, isTrue);
    });

    test('没有音频流时不挂外挂音轨', () {
      final source = parseDashPlaySource(_dashData(videos: [_video(80, 7)]), qn: 80)!;
      expect(source.audioUrl, isEmpty);
      expect(source.audioUrls, isEmpty);
      expect(source.audioId, 0);
    });

    test('菜单标签按 accept_quality 下标取 accept_description，取不到用内置名称', () {
      final source = parseDashPlaySource(
        _dashData(
          videos: [_video(116, 7), _video(80, 7), _video(74, 7)],
          accept: const [116, 80, 74],
          labels: const ['高清 1080P60', '高清 1080P'],
        ),
        qn: 80,
      )!;
      expect(source.acceptLabels, ['高清 1080P60', '高清 1080P', '720P60']);
      expect(source.labelFor(116), '高清 1080P60');
      expect(source.labelFor(74), '720P60');
      expect(source.labelFor(32), '480P');
      expect(source.label, '1080P');
    });

    test('没有 dash 或过滤后没有视频流时返回 null', () {
      expect(parseDashPlaySource({'durl': []}, qn: 80), isNull);
      expect(
        parseDashPlaySource(_dashData(videos: [_video(127, 7), _video(126, 12)]), qn: 80),
        isNull,
      );
      expect(parseDashPlaySource({'dash': {'video': null}}, qn: 80), isNull);
    });
  });

  group('durl 回退', () {
    test('解析 durl 的主地址与备用地址，菜单去掉不支持的档位', () {
      final source = parseDurlPlaySource({
        'quality': 64,
        'accept_quality': [127, 80, 64, 32],
        'accept_description': ['超高清 8K', '高清 1080P', '高清 720P', '清晰 480P'],
        'durl': [
          {
            'url': '//cdn.example/v.mp4',
            'backup_url': ['https://b1.example/v.mp4'],
          },
        ],
      }, qn: 80);
      expect(source.dash, isFalse);
      expect(source.url, 'https://cdn.example/v.mp4');
      expect(source.videoUrls, ['https://cdn.example/v.mp4', 'https://b1.example/v.mp4']);
      expect(source.audioUrls, isEmpty);
      expect(source.quality, 64);
      expect(source.acceptQuality, [80, 64, 32]);
      expect(source.acceptLabels, ['高清 1080P', '高清 720P', '清晰 480P']);
    });

    test('durl 没有地址时报错', () {
      expect(
        () => parseDurlPlaySource({'durl': []}, qn: 80),
        throwsA(isA<BiliException>()),
      );
    });

    test('先请求 DASH，有 dash 时不再请求', () async {
      final requested = <int>[];
      final source = await resolvePlaySource((fnval) async {
        requested.add(fnval);
        return {'code': 0, 'data': _dashData(videos: [_video(80, 7)])};
      }, qn: 80);
      expect(requested, [4048]);
      expect(source.dash, isTrue);
    });

    test('响应里没有 dash 时用 fnval=1 再请求一次，走 durl', () async {
      final requested = <int>[];
      final source = await resolvePlaySource((fnval) async {
        requested.add(fnval);
        if (fnval == 4048) {
          return {
            'code': 0,
            'data': {'quality': 64, 'accept_quality': [64]},
          };
        }
        return {
          'code': 0,
          'data': {
            'quality': 64,
            'accept_quality': [64, 32],
            'accept_description': ['高清 720P', '清晰 480P'],
            'durl': [
              {'url': 'https://cdn.example/legacy.mp4'},
            ],
          },
        };
      }, qn: 80);
      expect(requested, [4048, 1]);
      expect(source.dash, isFalse);
      expect(source.url, 'https://cdn.example/legacy.mp4');
      expect(source.acceptQuality, [64, 32]);
    });

    test('dash 过滤后没有视频流时同样回退', () async {
      final requested = <int>[];
      await resolvePlaySource((fnval) async {
        requested.add(fnval);
        return fnval == 4048
            ? {'code': 0, 'data': _dashData(videos: [_video(127, 7)])}
            : {
                'code': 0,
                'data': {
                  'durl': [
                    {'url': 'https://cdn.example/legacy.mp4'},
                  ],
                },
              };
      }, qn: 80);
      expect(requested, [4048, 1]);
    });

    test('两次都拿不到数据时报错', () async {
      await expectLater(
        resolvePlaySource((fnval) async => {'code': 0, 'data': null}, qn: 80),
        throwsA(isA<BiliException>()),
      );
    });
  });
}

void playbackHelperTests() {
  test('mpv 路径列表里的网址要转义分隔符', () {
    expect(
      mpvPathListItem('https://cdn.example:4483/a.m4s?x=1', windows: false),
      r'https\://cdn.example\:4483/a.m4s?x=1',
    );
    expect(
      mpvPathListItem('https://cdn.example/a.m4s?x=1;y=2', windows: true),
      r'https://cdn.example/a.m4s?x=1\;y=2',
    );
  });

  test('按顺序返回第一个能用的地址，都不通时返回 null', () async {
    final probed = <String>[];
    Future<bool> probe(String url) async {
      probed.add(url);
      return url.contains('backup');
    }

    expect(await firstReachableUrl(['https://a', 'https://backup-1', 'https://backup-2'], probe), 'https://backup-1');
    expect(probed, ['https://a', 'https://backup-1']);
    expect(await firstReachableUrl(['https://a', 'https://b'], probe), isNull);
    expect(await firstReachableUrl(const [], probe), isNull);
  });

  test('连上了却一直不回话，或者说到一半没了，都会说明原因', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      if (request.uri.path != '/half') return;
      request.response.write('{"code"');
      await request.response.flush();
    });
    final client = BiliClient(patience: const Duration(milliseconds: 200));
    for (final path in ['silent', 'half']) {
      await expectLater(
        client.getJson('http://127.0.0.1:${server.port}/$path'),
        throwsA(isA<BiliException>().having((e) => e.message, '原因', contains('没有及时响应'))),
        reason: path,
      );
    }
  });

  group('probeBiliStream', () {
    late HttpServer server;
    final seen = <HttpHeaders>[];

    setUp(() async {
      seen.clear();
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        seen.add(request.headers);
        final allowed = request.uri.path == '/ok' &&
            request.headers.value('referer') == 'https://www.bilibili.com/';
        request.response.statusCode = allowed ? HttpStatus.partialContent : HttpStatus.forbidden;
        if (allowed) request.response.add([0]);
        await request.response.close();
      });
    });

    tearDown(() => server.close(force: true));

    test('带着 Referer/UA 只请求 1 个字节', () async {
      expect(await probeBiliStream('http://127.0.0.1:${server.port}/ok'), isTrue);
      expect(seen.single.value('range'), 'bytes=0-0');
      expect(seen.single.value('user-agent'), biliCdnHeaders['User-Agent']);
      expect(seen.single.value('origin'), 'https://www.bilibili.com');
    });

    test('403 和连不上都算不可用', () async {
      expect(await probeBiliStream('http://127.0.0.1:${server.port}/dead'), isFalse);
      final closed = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = closed.port;
      await closed.close();
      expect(
        await probeBiliStream('http://127.0.0.1:$port/ok', timeout: const Duration(seconds: 2)),
        isFalse,
      );
    });
  });
}
