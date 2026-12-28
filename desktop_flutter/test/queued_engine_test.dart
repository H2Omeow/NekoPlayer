import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/local_media.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/playback/playback_engine.dart';

import 'fakes.dart';

void main() {
  late QueueSource source;
  late TestEngine engine;
  late List<String> notices;
  final tracks = songs(5);

  setUp(() {
    source = QueueSource();
    notices = [];
    engine = TestEngine(source: source, random: Random(5))..onNotice = notices.add;
  });
  tearDown(() => engine.dispose());

  test('请求头跟着地址一起交给内核，本地文件没有请求头', () async {
    final folder = await Directory.systemTemp.createTemp('nekoplayer-queue-');
    addTearDown(() => folder.delete(recursive: true));
    final local = await File('${folder.path}/夜 晚.flac').writeAsString('x');
    await engine.open(tracks, 0);
    expect(engine.loads.single.headers, {'Referer': 'https://example.test/'});
    await engine.open([Track(path: local.path, title: '夜晚', artist: '')], 0);
    expect(engine.loads.last.headers, isEmpty);
    expect(engine.loads.last.uri, local.uri);
    await engine.open([Track(path: '${folder.path}/没了.flac', title: '没了', artist: '')], 0).catchError((_) {});
    expect(engine.error, contains('文件已移动或删除'));
  });

  test('不在这台电脑上的本地歌曲会跳过，并说明原因', () async {
    Track missing(String name) => Track.fromLocal(LocalMedia(fingerprint: name, name: '$name.flac', title: name));
    engine.findFile = (track) async => null;
    await engine.open([missing('甲'), missing('乙'), tracks[2]], 0, skip: true);
    expect(engine.heard, '2');
    expect(notices, ['「甲」等 2 首不在这台电脑上，已跳过']);
    await engine.open([missing('甲'), tracks[2]], 0, skip: true);
    expect(notices.last, '「甲」不在这台电脑上，已跳过');
    await engine.open([missing('甲')], 0).catchError((_) {});
    expect(engine.error, contains('这台电脑上没有这个文件'));
  });

  test('本地歌曲放找到的那个文件', () async {
    engine.findFile = (track) async => '/别处/找到的.flac';
    await engine.open([Track.fromLocal(const LocalMedia(fingerprint: 'f', name: 'a.flac', title: 'a'))], 0);
    expect(engine.loads.last.uri, Uri.file('/别处/找到的.flac'));
  });

  test('改列表不影响正在放的，下一首按新的顺序', () async {
    await engine.open(tracks, 1);
    await engine.replaceQueue([tracks[2], tracks[1], tracks[0]], 1);
    expect((engine.loads.length, engine.currentPath), (1, 'netease:1'));
    await expectLater(engine.replaceQueue(tracks, 0), throwsArgumentError);
    expect(engine.currentPath, 'netease:1');
    await engine.next();
    expect((engine.currentPath, engine.playing), ('netease:0', true));
    await engine.clearQueue();
    expect((engine.currentPath, engine.playing), (null, false));
    await engine.next();
    expect(engine.currentPath, isNull);
  });

  test('顺序播放到头停下，点播放从头再放；循环接回第一首；单曲循环每次换新地址', () async {
    await engine.open(tracks, 4);
    await engine.finish();
    expect((engine.index, engine.playing, engine.position), (4, false, Duration.zero));
    expect(engine.duration, const Duration(minutes: 3));
    await engine.toggle();
    expect((engine.index, engine.heard, source.requests.join()), (4, '4', '44'));
    await engine.setRepeatMode(RepeatMode.loop);
    await engine.finish();
    expect(engine.heard, '0');
    await engine.setRepeatMode(RepeatMode.single);
    await engine.finish();
    expect((engine.heard, source.requests.join()), ('0', '4400'));
    await engine.next();
    expect(engine.index, 1);
    await engine.previous();
    expect(engine.index, 0);
  });

  test('随机播放每首都放过才重复，上一首原路退回', () async {
    await engine.setRepeatMode(RepeatMode.shuffle);
    await engine.open(tracks, 0);
    final order = [0];
    for (var count = 0; count < 4; count++) {
      await engine.finish();
      order.add(engine.index);
    }
    expect(order.toSet(), hasLength(5));
    for (final index in order.reversed.skip(1)) {
      await engine.previous();
      expect(engine.index, index);
    }
    for (var count = 0; count < 20; count++) {
      final before = engine.index;
      await engine.next();
      expect(engine.index, isNot(before));
    }
  });

  test('确定放不了的一直往后跳，并告诉用户', () async {
    source.gone.addAll(['1', '2', '3']);
    await engine.open(tracks, 0);
    await engine.next();
    expect((engine.heard, engine.index, engine.error), ('4', 4, null));
    expect(notices, ['「歌曲1」等 3 首放不了，已跳过']);
    source.gone.remove('2');
    await engine.open(tracks, 0);
    await engine.finish();
    expect(engine.heard, '2');
    expect(notices.last, '「歌曲1」放不了，已换到下一首');
  });

  test('断网时点下一首：试三首就停，原来的接着放', () async {
    await engine.open(tracks, 0);
    engine.at = const Duration(seconds: 30);
    source.offline = true;
    await engine.next().catchError((_) {});
    expect(source.requests, ['0', '1', '2', '3']);
    expect((engine.index, engine.heard, engine.position), (0, '0', const Duration(seconds: 30)));
    expect(engine.error, '「歌曲1」放不了：连不上');
    source.offline = false;
    await engine.next();
    expect((engine.heard, engine.error), ('1', null));
  });

  test('断网时自己换歌：停在下一首，网络好了点播放接上', () async {
    await engine.open(tracks, 0);
    source.offline = true;
    await engine.finish();
    expect((engine.index, engine.playing, engine.loading), (1, false, false));
    expect(engine.error, contains('歌曲1'));
    source.offline = false;
    await engine.toggle();
    expect((engine.heard, engine.playing, engine.error), ('1', true, null));
  });

  test('放到一半断了：换新地址从断的地方接着放；又停在同一处才换下一首', () async {
    const cut = Duration(seconds: 50);
    await engine.open(tracks, 0);
    await engine.finish(reason: const MusicSearchException('断了'), at: cut);
    expect((engine.index, engine.heard, engine.position), (0, '0', cut));
    expect(source.requests, ['0', '0']);
    await engine.finish(reason: const MusicSearchException('断了'), at: cut);
    expect((engine.index, engine.heard, engine.position), (1, '1', Duration.zero));
    expect(notices, ['「歌曲0」放不了，已换到下一首']);
    // 一直连不上就停在断的地方
    source.offline = true;
    await engine.finish(reason: const MusicSearchException('断了'), at: cut);
    expect((engine.index, engine.position, engine.playing), (1, cut, false));
    source.offline = false;
    await engine.toggle();
    expect((engine.heard, engine.position), ('1', cut));
  });

  test('点一首放不了的：说明原因，还放原来的；播放全部则往后找', () async {
    await engine.open(tracks, 0);
    source.gone.add('3');
    await expectLater(engine.open(songs(6), 3), throwsA(isA<MusicSearchException>()));
    expect((engine.index, engine.heard, engine.error), (0, '0', '「歌曲3」放不了：下架了'));
    engine.clearError();
    expect(engine.error, isNull);
    await engine.open(songs(6), 3, skip: true);
    expect(engine.heard, '4');
    // 地址拿到了却打不开：原来那首已经放掉了，停在原来的位置等用户
    engine.at = const Duration(seconds: 9);
    engine.broken.add('5');
    await engine.open(songs(6), 5).catchError((_) {});
    expect((engine.index, engine.position, engine.playing), (4, const Duration(seconds: 9), false));
    await engine.toggle();
    expect((engine.heard, engine.position), ('4', const Duration(seconds: 9)));
  });

  test('连点下一首：路过的不用等，最后一首才真的打开', () async {
    await engine.open(tracks, 0);
    engine.slow = Completer();
    final pending = <Future<void>>[];
    for (var count = 0; count < 3; count++) {
      engine.giveUp();
      pending.add(engine.next());
      await pumpEventQueue();
      expect((engine.index, engine.loading, engine.playing), (count + 1, true, true));
    }
    engine.slow!.complete();
    await Future.wait(pending);
    expect(engine.loads.map(engine.songOf), ['0', '3']);
    expect((engine.index, engine.heard, engine.loading), (3, '3', false));
  });

  test('打开的时候按暂停：打开了也不出声，也不再往后找', () async {
    await engine.open(tracks, 0);
    final slow = engine.slow = Completer();
    engine.broken.add('2');
    final next = engine.next();
    await pumpEventQueue();
    await engine.pause();
    expect((engine.loading, engine.playing), (true, false));
    slow.complete();
    await next;
    expect((engine.index, engine.running, engine.playing), (1, false, false));
    engine.slow = Completer();
    final failing = engine.next().catchError((_) {});
    await pumpEventQueue();
    await engine.pause();
    engine.slow!.complete();
    await failing;
    expect(source.requests, ['0', '1', '2']);
    expect(engine.playing, isFalse);
  });

  test('放完的时候正好点了下一首，不会连跳两首', () async {
    await engine.open(tracks, 0);
    final next = engine.next();
    engine.announceEnd();
    await next;
    await pumpEventQueue();
    expect((engine.index, engine.heard), (1, '1'));
  });

  test('换声音的途中不自己换歌', () async {
    await engine.open(tracks, 0);
    engine.keepGoing = false;
    await engine.finish(at: const Duration(seconds: 5));
    expect((engine.index, engine.position, engine.playing), (0, const Duration(seconds: 5), false));
  });

  test('进度走动不惊动只看状态的界面', () async {
    await engine.open(tracks, 0);
    var all = 0, status = 0;
    engine.addListener(() => all++);
    engine.status.addListener(() => status++);
    for (var tick = 0; tick < 20; tick++) {
      engine.at += const Duration(milliseconds: 50);
      engine.notifyListeners();
    }
    expect((all, status), (20, 0));
    await engine.pause();
    expect(status, 1);
  });
}
