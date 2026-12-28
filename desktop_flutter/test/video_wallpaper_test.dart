import 'dart:async';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as pictures;
import 'package:nekoplayer_desktop/wallpaper/video_wallpaper.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper_library.dart';
import 'package:nekoplayer_desktop/wallpaper/wallpaper_probe.dart';

class _Playback implements WallpaperPlayback {
  _Playback(this.path, this.size, this.fps, this.onFailed);
  final String path;
  final Size size;
  final int fps;
  final VoidCallback onFailed;
  final frame = Completer<void>();
  bool playing = true;
  bool closed = false;
  @override
  Widget get view => const ColoredBox(key: ValueKey('video'), color: Colors.blue);
  @override
  Future<void> get started => frame.future;
  @override
  void play() => playing = true;
  @override
  void pause() => playing = false;
  @override
  void dispose() => closed = true;
}

void main() {
  late List<_Playback> made;
  late ValueNotifier<bool> covered;
  late bool quiet;
  setUp(() {
    made = [];
    covered = ValueNotifier(false);
    quiet = false;
    watchingVideo.value = false;
  });

  Future<void> show(
    WidgetTester tester, {
    String path = '/a.mp4',
    WallpaperVideoOptions options = const WallpaperVideoOptions(),
  }) => tester.pumpWidget(
    Directionality(
      textDirection: TextDirection.ltr,
      child: VideoWallpaper(
        path: path,
        width: 3840,
        height: 2160,
        options: options,
        covers: covered,
        covered: () => covered.value,
        quiet: () => quiet,
        still: const ColoredBox(key: ValueKey('still'), color: Colors.red),
        overlay: Colors.black45,
        create: (path, {required size, required fps, required onFailed}) {
          final playback = _Playback(path, size, fps, onFailed);
          made.add(playback);
          return playback;
        },
      ),
    ),
  );

  double opacity(WidgetTester tester) => tester.widget<Opacity>(find.byType(Opacity)).opacity;

  testWidgets('第一帧出来之前只有静止的画面；按设置限制大小和帧率', (tester) async {
    await show(tester);
    expect((made.single.size, made.single.fps), (const Size(1280, 720), 24));
    expect(find.byKey(const ValueKey('still')), findsOneWidget);
    expect(opacity(tester), 0);
    made.single.frame.complete();
    await tester.pumpAndSettle();
    expect(opacity(tester), 1);

    await show(tester, options: const WallpaperVideoOptions(fps: 15, height: 540));
    expect(made.first.closed, isTrue);
    expect((made.last.size, made.last.fps), (const Size(960, 540), 15));
    await tester.pumpWidget(const SizedBox());
    expect(made.last.closed, isTrue);
  });

  testWidgets('窗口看不见、被盖住、正在看视频、省电时都停，好了再接着放', (tester) async {
    await show(tester);
    final playback = made.single;
    expect(playback.playing, isTrue);

    covered.value = true;
    await tester.pump();
    expect(playback.playing, isFalse);
    covered.value = false;
    await tester.pump();
    expect(playback.playing, isTrue);

    watchingVideo.value = true;
    await tester.pump();
    expect(playback.playing, isFalse);
    watchingVideo.value = false;
    await tester.pump();
    expect(playback.playing, isTrue);

    for (final state in [AppLifecycleState.inactive, AppLifecycleState.hidden]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(playback.playing, isFalse);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    expect(playback.playing, isTrue);

    quiet = true;
    await tester.pump(const Duration(seconds: 10));
    expect(playback.playing, isFalse);
    quiet = false;
    await tester.pump(const Duration(seconds: 10));
    expect(playback.playing, isTrue);
    expect(made, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('一开始就不该放时不打开播放器，能放了才打开', (tester) async {
    quiet = true;
    await show(tester);
    expect(made, isEmpty);
    quiet = false;
    await tester.pump(const Duration(seconds: 10));
    expect(made, hasLength(1));
    expect(find.byKey(const ValueKey('video')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('放不了就一直显示静止的画面，换了视频再试', (tester) async {
    await show(tester);
    made.single.onFailed();
    await tester.pump();
    expect(find.byKey(const ValueKey('video')), findsNothing);
    expect(find.byKey(const ValueKey('still')), findsOneWidget);
    expect(made.single.closed, isTrue);
    covered.value = true;
    covered.value = false;
    await tester.pump();
    expect(made, hasLength(1));
    await show(tester, path: '/b.mp4');
    expect(made.last.path, '/b.mp4');
    await tester.pumpWidget(const SizedBox());
  });

  test('只缩小不放大，两边都是偶数', () {
    expect(VideoWallpaper.fit(1920, 1080, 720), const Size(1280, 720));
    expect(VideoWallpaper.fit(1080, 1920, 720), const Size(720, 1280));
    expect(VideoWallpaper.fit(640, 361, 720), const Size(640, 362));
    expect(VideoWallpaper.fit(0, 0, 720), const Size(1280, 720));
  });

  test('小图不超过 64KB，再花的图也一样', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final random = Random(1);
    final noise = pictures.Image(width: 1200, height: 800);
    for (final pixel in noise) {
      pixel
        ..r = random.nextInt(256)
        ..g = random.nextInt(256)
        ..b = random.nextInt(256);
    }
    final small = await smallPicture(Uint8List.fromList(pictures.encodePng(noise)));
    expect(small!.length, lessThanOrEqualTo(maxWallpaperThumb));
    final codec = await ui.instantiateImageCodec(small);
    final image = (await codec.getNextFrame()).image;
    expect((image.width, image.height), (480, 320));
  });
}
