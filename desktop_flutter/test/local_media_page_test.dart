import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/local_media.dart';
import 'package:nekoplayer_desktop/local/local_library.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/ui/neko_app.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fakes.dart';
import 'local_fakes.dart';

void main() {
  late PlayerController player;
  late FakeEngine engine;
  late LocalLibrary library;

  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    SharedPreferences.setMockInitialValues({});
  });

  Future<void> open(
    WidgetTester tester, {
    List<LocalMedia>? media,
    List<String> folders = const ['/home/neko/音乐'],
    List<Track> synced = const [],
    Size size = const Size(1280, 800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    engine = FakeEngine();
    player = PlayerController(engine: engine, store: MemoryStore());
    await player.initialize();
    player.setFadePlayback(enabled: false);
    player.tracks = synced;
    if (synced.isNotEmpty) {
      player.playlists = [LocalPlaylist(id: 'p', name: '通勤路上', paths: [for (final track in synced) track.path])];
    }
    library = fakeLocal(media ?? sampleLocal, folders: folders);
    await tester.pumpWidget(
      MaterialApp(
        theme: nekoTheme(),
        home: PlayerShell(controller: player, localLibrary: library),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    player.dispose();
  }

  Future<void> go(WidgetTester tester, String label) async {
    await tester.tap(find.text(label).first);
    await tester.pumpAndSettle();
  }

  testWidgets('lists music and videos, finds by name', (tester) async {
    await open(tester);
    await go(tester, '本地媒体');
    expect(find.text('4 首音乐 · 2 个视频'), findsOneWidget);
    expect(find.text('屋顶上的夏天'), findsOneWidget);
    expect(find.textContaining('48 kHz · 24 bit · 912 kbps'), findsWidgets);
    expect(find.text('猫的一天'), findsNothing);

    await tester.enterText(find.byType(TextField).last, '雨');
    await tester.pumpAndSettle();
    expect(find.text('雨声'), findsOneWidget);
    expect(find.text('屋顶上的夏天'), findsNothing);
    await tester.enterText(find.byType(TextField).last, '');

    await tester.tap(find.byIcon(Icons.movie_outlined));
    await tester.pumpAndSettle();
    expect(find.text('猫的一天'), findsOneWidget);
    expect(find.text('1:24:10'), findsOneWidget);
    expect(find.textContaining('1920×1080'), findsWidgets);
    expect(find.text('雨声'), findsNothing);
    await close(tester);
  });

  testWidgets('nothing yet: offers a folder or the whole disk', (tester) async {
    await open(tester, media: const [], folders: const []);
    await go(tester, '本地媒体');
    expect(find.text('还没有本地媒体'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '选择文件夹'), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, '全盘扫描'), findsOneWidget);
    expect(find.text('重新扫描'), findsNothing);
    await close(tester);
  });

  testWidgets('file info shows everything that was read', (tester) async {
    await open(tester);
    await go(tester, '本地媒体');
    await tester.tap(find.byTooltip('歌曲操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('文件信息'));
    await tester.pumpAndSettle();
    for (final label in ['文件名', '歌手', '专辑', '音质', '格式', '时长', '大小', '位置', '云存储']) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();
    await close(tester);
  });

  testWidgets('a new device asks once whether to scan', (tester) async {
    await open(
      tester,
      media: const [],
      folders: const [],
      synced: [missingSong(21, title: '家里的歌'), missingSong(22, title: '云存储里也有', cloudId: 'c22')],
    );
    expect(find.text('有 2 首本地歌曲不在这台电脑上'), findsOneWidget);
    expect(find.text('家里的歌 · 猫耳机研究所'), findsOneWidget);
    expect(find.text('从云存储下载其中 1 首'), findsOneWidget);
    await tester.tap(find.text('以后再说'));
    await tester.pumpAndSettle();
    player.onCloudApplied!();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    // 歌单里还能再找
    await go(tester, '通勤路上');
    expect(find.text('有 2 首本地歌曲不在这台电脑上，播放时会跳过。'), findsOneWidget);
    expect(find.textContaining('不在这台电脑上'), findsNWidgets(3));
    await tester.tap(find.text('找回来'));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.tap(find.text('以后再说'));
    await tester.pumpAndSettle();
    await close(tester);
  });

  testWidgets('the player shows the file being played', (tester) async {
    await open(tester);
    await go(tester, '本地媒体');
    await player.play([library.trackOf(library.music.firstWhere((file) => file.media.title == '屋顶上的夏天'))], 0, skip: true);
    await tester.pumpAndSettle();
    await tester.tap(find.text('屋顶上的夏天').last);
    await tester.pumpAndSettle();
    expect(find.text('猫耳机研究所 - 屋顶上的夏天.flac'), findsOneWidget);
    expect(find.textContaining('FLAC · 48 kHz · 24 bit · 912 kbps · 03:06'), findsOneWidget);
    expect(find.byTooltip('文件信息'), findsOneWidget);
    await close(tester);
  });
}
