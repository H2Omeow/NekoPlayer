import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/desktop_integration.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/overlay/overlay_style.dart';
import 'package:nekoplayer_desktop/playback/playback_engine.dart';
import 'package:nekoplayer_desktop/player_controller.dart';

import 'fakes.dart';

class SeekEngine extends FakeEngine {
  int nextCalls = 0;
  int opens = 0;
  @override
  Future<void> open(List<Track> tracks, int index, {bool play = true, Duration start = Duration.zero, bool skip = false}) async {
    opens++;
    await super.open(tracks, index, play: play, start: start, skip: skip);
  }

  @override
  Future<void> next() async {
    nextCalls++;
  }
}

class FakeVideo implements VideoRemote {
  final asked = <String>[];

  @override
  final ValueNotifier<int> progress = ValueNotifier(0);
  @override
  String id = 'bili:BV1:1';
  @override
  String title = '一个视频';
  @override
  String artist = '某个 UP';
  @override
  bool playing = true;
  @override
  Duration position = const Duration(seconds: 30);
  @override
  Duration duration = const Duration(minutes: 5);
  @override
  double volume = 60;
  @override
  double rate = 1;

  @override
  Future<void> play() async => asked.add('play');
  @override
  Future<void> pause() async => asked.add('pause');
  @override
  Future<void> toggle() async => asked.add('toggle');
  @override
  Future<void> next() async => asked.add('next');
  @override
  Future<void> previous() async => asked.add('previous');
  @override
  Future<void> seek(Duration position) async => asked.add('seek ${position.inSeconds}');
  @override
  void setVolume(double value) => asked.add('volume $value');
  @override
  void setRate(double value) => asked.add('rate $value');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('test/desktop');
  late List<MethodCall> calls;
  late PlayerController player;
  late SeekEngine engine;
  late DesktopIntegration desktop;
  setUp(() async {
    calls = [];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          calls.add(call);
          if (call.method == 'initialize') {
            return {
              'media': true,
              'lyrics': true,
              'positioning': false,
              'tray': true,
            };
          }
          if (call.method == 'configureTray') {
            return call.arguments['closeToTray'];
          }
          return null;
        });
    engine = SeekEngine();
    player = PlayerController(engine: engine, store: MemoryStore());
    await player.initialize();
    desktop = DesktopIntegration(player, channel: channel);
    await desktop.initialize();
  });
  tearDown(() async {
    desktop.dispose();
    await player.flushed;
    player.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Future<void> send(String method, [Map<String, dynamic>? arguments]) async {
    final complete = Completer<void>();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          channel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, arguments),
          ),
          (_) => complete.complete(),
        );
    await complete.future;
  }

  Future<void> loadSong() => player.play([
    Track.fromOnline(
      const OnlineSong(
        provider: MusicProvider.netease,
        id: '1',
        title: 'Night',
        artist: 'Neko',
      ),
    ),
  ], 0);

  test(
    'system controls preserve a deferred selection without implicit decoding',
    () async {
      final tracks = [
        for (final id in ['1', '2', '1'])
          Track.fromOnline(
            OnlineSong(
              provider: MusicProvider.netease,
              id: id,
              title: 'Song $id',
              artist: 'Neko',
            ),
          ),
      ];
      await player.importPlaybackQueue(
        tracks,
        PlaybackSession(
          paths: tracks.map((track) => track.path).toList(),
          index: 2,
          position: const Duration(seconds: 23),
        ),
      );
      expect(desktop.state()['title'], 'Song 1');
      expect(desktop.state()['position'], 23000000);
      expect(desktop.state()['duration'], 0);
      expect(desktop.state()['hasTrack'], isTrue);
      expect(desktop.state()['playing'], isFalse);
      await send('action', {'action': 'pause'});
      await send('action', {'action': 'seek', 'value': 10000000});
      expect(player.position, const Duration(seconds: 23));
      expect(engine.opens, 0);
      await send('action', {'action': 'stop'});
      expect(player.position, Duration.zero);
      expect(engine.opens, 0);
      await send('action', {'action': 'next'});
      expect(engine.opens, 1);
      expect(engine.nextCalls, 0);
      expect(player.queueIndex, 0);
      expect(engine.playing, isTrue);
    },
  );

  test(
    'close to tray requires explicit opt in and a live system tray',
    () async {
      expect(desktop.trayAvailable, isTrue);
      expect(desktop.closeToTray, isFalse);
      await desktop.configureTray(true);
      expect(desktop.closeToTray, isTrue);
      await desktop.configureTray(false);
      expect(desktop.closeToTray, isFalse);
      await desktop.configureTray(true);
      await send('trayChanged', {'available': false});
      expect(desktop.trayAvailable, isFalse);
      expect(desktop.closeToTray, isFalse);
      final previous = calls.length;
      await desktop.configureTray(true);
      expect(calls.length, previous);
      final beforeRecovery = calls.length;
      await send('trayChanged', {'available': true});
      expect(desktop.closeToTray, isFalse);
      expect(
        calls
            .skip(beforeRecovery)
            .where((call) => call.method == 'configureTray'),
        isNotEmpty,
      );
    },
  );

  test('nothing is sent before the system controls exist', () async {
    desktop.dispose();
    await pumpEventQueue();
    calls.clear();
    desktop = DesktopIntegration(player, channel: channel)
      ..connectVideo(ChangeNotifier(), () => null);
    await desktop.initialize();
    await pumpEventQueue();
    expect(
      calls.map((call) => call.method).where((method) => method == 'initialize' || method == 'state'),
      ['initialize', 'state'],
    );
  });

  test('closing the window waits until everything has been saved', () async {
    final saved = Completer<void>();
    final listener = AppLifecycleListener(
      onExitRequested: () async {
        await saved.future;
        return AppExitResponse.exit;
      },
    );
    addTearDown(listener.dispose);
    var answered = false;
    final asked = send('quit').then((_) => answered = true);
    await pumpEventQueue();
    expect(answered, isFalse);
    saved.complete();
    await asked;
    expect(answered, isTrue);
  });

  test('native rejection never marks close to tray enabled', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => false);
    await desktop.configureTray(true);
    expect(desktop.closeToTray, isFalse);
    expect(desktop.error, isNotNull);
  });

  test(
    'metadata uses opaque track IDs and never leaks paths or credentials',
    () async {
      expect(desktop.mediaAvailable, isTrue);
      expect(desktop.positioningAvailable, isFalse);
      engine.currentPath = '/private/music/song.mp3';
      player.queue = [
        const Track(
          path: '/private/music/song.mp3',
          title: 'Local',
          artist: 'Neko',
        ),
      ];
      final state = desktop.state();
      expect(state['trackId'], startsWith('/top/nekoh2o/track/t'));
      expect(state.toString(), isNot(contains('/private/')));
      expect(state['title'], 'Local');
    },
  );

  test(
    'system transport actions and bounded seek reach playback engine',
    () async {
      await loadSong();
      await send('action', {'action': 'pause'});
      expect(engine.playing, isFalse);
      await send('action', {'action': 'play'});
      expect(engine.playing, isTrue);
      await send('action', {'action': 'next'});
      expect(engine.nextCalls, 1);
      await send('action', {'action': 'seek', 'value': 999999999});
      expect(engine.position, engine.duration);
      await send('action', {'action': 'seekRelative', 'value': -999999999});
      expect(engine.position, Duration.zero);
      await send('action', {'action': 'seek', 'value': double.nan});
      expect(engine.position, Duration.zero);
      await send('action', {'action': 'stop'});
      expect(engine.playing, isFalse);
    },
  );

  test('system settings reject nonfinite values and clamp volume', () async {
    await send('action', {'action': 'volume', 'value': 1.5});
    expect(player.volume, 100);
    await send('action', {'action': 'volume', 'value': double.infinity});
    expect(player.volume, 100);
    await send('action', {'action': 'rate', 'value': 10});
    expect(player.rate, 2);
    await send('action', {'action': 'loop', 'value': 'Track'});
    expect(player.repeat, RepeatMode.single);
    await send('action', {'action': 'loop', 'value': 'bad'});
    expect(player.repeat, RepeatMode.single);
    await send('action', {'action': 'shuffle', 'value': true});
    expect(player.repeat, RepeatMode.shuffle);
  });

  test(
    'overlay synchronizes timed lyrics, settings and native close event',
    () async {
      await loadSong();
      player.lyrics = [
        const LyricLine(Duration.zero, 'Current'),
        const LyricLine(Duration(seconds: 10), 'Next'),
      ];
      desktop.configureOverlay(enabled: true, lock: true, size: 190, alpha: .1);
      expect(desktop.overlayContent().line, 'Current');
      expect(desktop.overlayContent().second, 'Next');
      expect(desktop.overlayContent().title, 'Night · Neko');
      expect(desktop.fontSize, DesktopIntegration.maxFontSize);
      expect(desktop.opacity, .25);
      expect(desktop.locked, isTrue);
      await send('overlayClosed');
      expect(desktop.overlay, isFalse);
    },
  );

  test(
    'desktop lyric settings survive restart while close-to-tray stays opt in',
    () async {
      desktop.dispose();
      final settings = MemoryStore();
      desktop = DesktopIntegration(
        player,
        channel: channel,
        settings: settings,
      );
      await desktop.initialize();
      desktop.configureOverlay(
        enabled: true,
        lock: true,
        size: 42,
        alpha: .6,
        showTitle: false,
        showProgress: false,
        showControls: true,
        style: OverlayPreset.all[3].style.copyWith(width: 900),
      );
      await desktop.configureTray(true);
      await desktop.flushed;
      expect(settings.value, isNot(contains('closeToTray')));
      desktop.dispose();
      desktop = DesktopIntegration(
        player,
        channel: channel,
        settings: settings,
      );
      await desktop.initialize();
      expect(desktop.overlay, isTrue);
      expect(desktop.locked, isTrue);
      expect(desktop.fontSize, 42);
      expect(desktop.opacity, .6);
      expect(desktop.overlayTitle, isFalse);
      expect(desktop.overlayProgress, isFalse);
      expect(desktop.overlayControls, isTrue);
      expect(desktop.overlayStyle, OverlayPreset.all[3].style.copyWith(width: 900));
      expect(desktop.overlayContent().showTitle, isFalse);
      expect(desktop.overlayContent().showProgress, isFalse);
      expect(desktop.overlayContent().showControls, isTrue);
      expect(desktop.closeToTray, isFalse);
      await send('overlayClosed');
      await desktop.flushed;
      expect(jsonDecode(settings.value!)['overlay'], isFalse);
    },
  );

  test('unreadable desktop settings remain protected from overwrite', () async {
    desktop.dispose();
    final settings = MemoryStore()..value = '{invalid';
    desktop = DesktopIntegration(player, channel: channel, settings: settings);
    await desktop.initialize();
    expect(desktop.error, contains('读取失败'));
    desktop.configureOverlay(enabled: true, size: 40);
    await desktop.flushed;
    expect(settings.value, '{invalid');
    expect(settings.writes, 0);
    expect(desktop.mediaAvailable, isTrue);
  });

  test(
    'desktop setting writes recover after disk failure and preserve newest values',
    () async {
      desktop.dispose();
      final settings = MemoryStore()..failWrite = true;
      desktop = DesktopIntegration(
        player,
        channel: channel,
        settings: settings,
      );
      await desktop.initialize();
      desktop.configureOverlay(enabled: true);
      await desktop.flushed;
      expect(desktop.error, contains('保存失败'));
      settings.failWrite = false;
      desktop.configureOverlay(size: 40);
      desktop.configureOverlay(size: 50, alpha: .5);
      await desktop.flushed;
      final saved = jsonDecode(settings.value!);
      expect(saved['fontSize'], 50);
      expect(saved['opacity'], .5);
      expect(saved['overlay'], isTrue);
    },
  );

  test('dragged lyrics position is saved and restored', () async {
    desktop.dispose();
    final settings = MemoryStore();
    desktop = DesktopIntegration(player, channel: channel, settings: settings);
    await desktop.initialize();
    await send('overlayPosition', {'x': 120.5, 'y': 340.25});
    expect(desktop.overlayX, 120.5);
    expect(desktop.overlayY, 340.25);
    expect(desktop.state()['lyricsX'], 120.5);
    expect(desktop.state()['lyricsY'], 340.25);

    await Future<void>.delayed(const Duration(milliseconds: 400));
    await desktop.flushed;
    final saved = jsonDecode(settings.value!);
    expect(saved['overlayX'], 120.5);
    expect(saved['overlayY'], 340.25);

    desktop.dispose();
    desktop = DesktopIntegration(player, channel: channel, settings: settings);
    await desktop.initialize();
    expect(desktop.overlayX, 120.5);
    expect(desktop.overlayY, 340.25);
  });

  test('以前存的设置接着用，字号换算成现在的算法；位置能放回默认', () async {
    desktop.dispose();
    final settings = MemoryStore()
      ..value = jsonEncode({
        'version': 1, 'overlay': false, 'locked': false, 'fontSize': 30, 'opacity': .8, 'overlayX': 5, 'overlayY': 6, //
      });
    desktop = DesktopIntegration(player, channel: channel, settings: settings);
    await desktop.initialize();
    expect(desktop.fontSize, Platform.isLinux ? 40 : 30);
    expect(desktop.overlayStyle, const OverlayStyle());
    expect(desktop.overlayX, 5);
    await desktop.resetOverlayPosition();
    expect(desktop.overlayX, 5, reason: '这个环境不能定位');
    desktop.positioningAvailable = true;
    await desktop.resetOverlayPosition();
    await desktop.flushed;
    expect(desktop.state().containsKey('lyricsX'), isFalse);
    expect(jsonDecode(settings.value!).containsKey('overlayX'), isFalse);
    expect(calls.last.method, 'overlayReset');
  });

  test('tray menu items can be toggled and are persisted', () async {
    desktop.dispose();
    final settings = MemoryStore();
    desktop = DesktopIntegration(player, channel: channel, settings: settings);
    await desktop.initialize();
    await Future<void>.delayed(Duration.zero);
    calls.clear();
    await desktop.setTrayOptions(show: false, volume: false, lyrics: false);
    final config = calls.lastWhere((call) => call.method == 'configureTray');
    final items = config.arguments['items'] as Map;
    expect(items['show'], isFalse);
    expect(items['playback'], isTrue);
    expect(items['volume'], isFalse);
    expect(items['lyrics'], isFalse);

    await desktop.flushed;
    final saved = jsonDecode(settings.value!);
    expect(saved['trayShow'], isFalse);
    expect(saved['trayPlayback'], isTrue);
    expect(saved['trayVolume'], isFalse);
    expect(saved['trayLyrics'], isFalse);
  });

  test('底部显示的是视频时，媒体键和系统面板控制视频；换回音乐就控制音乐', () async {
    await loadSong();
    final events = ValueNotifier(0);
    final video = FakeVideo();
    VideoRemote? shown;
    desktop.connectVideo(events, () => shown);
    expect(desktop.state()['title'], 'Night');

    shown = video;
    events.value++;
    expect(desktop.state(), containsPair('title', '一个视频'));
    expect(desktop.state(), containsPair('artist', '某个 UP'));
    expect(desktop.state(), containsPair('position', 30000000));
    expect(desktop.state(), containsPair('duration', 300000000));
    expect(desktop.state()['trackId'], startsWith('/top/nekoh2o/track/t'));
    for (final action in ['pause', 'play', 'toggle', 'next', 'previous', 'stop']) {
      await send('action', {'action': action});
    }
    await send('action', {'action': 'seek', 'value': 90000000});
    await send('action', {'action': 'seekRelative', 'value': -99000000});
    await send('action', {'action': 'seek', 'value': double.nan});
    await send('action', {'action': 'volume', 'value': .5});
    await send('action', {'action': 'rate', 'value': 1.5});
    expect(video.asked, [
      'pause', 'play', 'toggle', 'next', 'previous', 'pause', //
      'seek 90', 'seek 0', 'volume 50.0', 'rate 1.5',
    ]);
    expect(engine.playing, isTrue, reason: '音乐没有被碰');
    expect(engine.nextCalls, 0);

    // 进度走动也要告诉系统，但不用每次都说
    await Future<void>.delayed(Duration.zero);
    calls.clear();
    for (var step = 0; step < 20; step++) {
      video.position += const Duration(milliseconds: 50);
      video.progress.value++;
      await Future<void>.delayed(Duration.zero);
    }
    expect(calls.where((call) => call.method == 'state'), hasLength(2));

    shown = null;
    events.value++;
    expect(desktop.state()['title'], 'Night');
    await send('action', {'action': 'pause'});
    expect(engine.playing, isFalse);
    expect(video.asked, hasLength(10));
  });

  test('可以把窗口叫出来', () async {
    calls.clear();
    await desktop.showWindow();
    expect(calls.map((call) => call.method), ['show']);
  });
}
