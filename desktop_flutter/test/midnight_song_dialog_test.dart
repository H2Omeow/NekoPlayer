import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/festival/festival_clock.dart';
import 'package:nekoplayer_desktop/festival/midnight_plan.dart';
import 'package:nekoplayer_desktop/player_controller.dart';
import 'package:nekoplayer_desktop/ui/festival/midnight_song_dialog.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'fakes.dart';
import 'festival_fakes.dart';
import 'local_fakes.dart';
import 'social_fakes.dart';

/// 能搜歌、能取歌词的音乐平台。
class SongSource extends QueueSource implements MusicCatalog {
  final searches = <String>[];
  String lyric = '';

  @override
  Future<SearchPage> search(MusicProvider provider, String keyword, int page) async {
    searches.add(keyword);
    return SearchPage(
      songs: [
        OnlineSong(provider: provider, id: '9', title: '$keyword（现场）', artist: '搜到的歌手'),
      ],
      hasMore: false,
    );
  }

  @override
  Future<String> lyrics(OnlineSong song) async => lyric;
}

void main() {
  late SongSource source;
  late PlayerController player;
  late FestivalClock clock;
  MidnightPlan? plan;

  setUp(() => SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty());

  Future<void> open(WidgetTester tester, {Size size = const Size(900, 800)}) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    plan = null;
    source = SongSource();
    player = PlayerController(engine: FakeEngine(), store: MemoryStore(), onlineSource: source);
    await player.initialize();
    player.setFadePlayback(enabled: false);
    final mine = [socialTrack('1', '夜曲', '周杰伦'), socialTrack('2', '晴天', '周杰伦'), socialTrack('3', '平凡之路', '朴树')];
    await player.importPlaybackQueue(
      mine,
      PlaybackSession(paths: [for (final track in mine) track.path], index: 0, position: Duration.zero),
    );
    player.toggleFavorite(mine[1]);
    final list = player.createPlaylist('通勤路上')!;
    player.addToPlaylist(list, mine[2]);
    clock = FestivalRig(tester, beijing(2026, 12, 28, 20)).clock();
    await clock.start();
    await tester.pumpWidget(MaterialApp(theme: nekoTheme(), home: const Scaffold()));
    showMidnightSongDialog(tester.element(find.byType(Scaffold)), clock: clock, player: player)
        .then((value) => plan = value);
    await tester.pumpAndSettle();
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    clock.dispose();
    player.dispose();
    await tester.pump(const Duration(seconds: 1));
  }

  testWidgets('先列推荐的视频、正在放的和收藏，歌单可以切换', (tester) async {
    await open(tester);
    expect(find.text('刘德华《恭喜发财》'), findsOneWidget);
    expect(find.textContaining('正在放的这首'), findsOneWidget);
    expect(find.text('晴天'), findsOneWidget);
    expect(find.text('平凡之路'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, '通勤路上'));
    await tester.pumpAndSettle();
    expect(find.text('平凡之路'), findsOneWidget);
    await tester.tap(find.text('刘德华《恭喜发财》'));
    await tester.pumpAndSettle();
    expect((plan!.video, plan!.year), (true, 2027));
    await close(tester);
  });

  testWidgets('自己的歌边输边找，按搜索键去网上找', (tester) async {
    await open(tester);
    await tester.enterText(find.byType(TextField), '平凡');
    await tester.pumpAndSettle();
    expect(find.text('平凡之路'), findsOneWidget);
    expect(find.text('晴天'), findsNothing);
    expect(source.searches, isEmpty, reason: '没按搜索不联网');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(source.searches, ['平凡']);
    expect(find.text('平凡（现场）'), findsOneWidget);
    await close(tester);
  });

  testWidgets('选一句歌词，算出几点开始', (tester) async {
    await open(tester);
    source.lyric = '[00:20.00]故事的小黄花\n[00:26.00]\n[01:10.00]刮风这天\n[01:33.00]我试过握着你手\n[02:00.00]但偏偏雨渐渐';
    await tester.tap(find.text('晴天'));
    await tester.pumpAndSettle();
    expect(find.text('点一句，零点正好唱到它。'), findsOneWidget);
    expect(find.byType(ListTile), findsNWidgets(4), reason: '空行不列出来');
    // 默认停在后半段的一句
    expect(find.text('23:58:27 开始，零点正好唱到「我试过握着你手」'), findsOneWidget);
    await tester.tap(find.text('刮风这天'));
    await tester.pumpAndSettle();
    expect(find.text('23:58:50 开始，零点正好唱到「刮风这天」'), findsOneWidget);
    await tester.tap(find.text('就这样'));
    await tester.pumpAndSettle();
    expect((plan!.track!.title, plan!.at, plan!.line, plan!.year), ('晴天', const Duration(seconds: 70), '刮风这天', 2027));
    await close(tester);
  });

  testWidgets('没有歌词就在进度条上选；返回可以换一首；关掉什么也不选', (tester) async {
    await open(tester);
    await tester.tap(find.text('晴天'));
    await tester.pumpAndSettle();
    expect(find.text('这首歌没有歌词，拖到想在零点听到的地方。'), findsOneWidget);
    expect(find.text('02:30'), findsOneWidget);
    await tester.tapAt(tester.getTopLeft(find.byType(Slider)) + const Offset(40, 24));
    await tester.pumpAndSettle();
    expect(find.text('02:30'), findsNothing);
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.byType(CloseButton));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    expect(plan, isNull);
    await close(tester);
  });

  testWidgets('本地歌曲用旁边的歌词文件', (tester) async {
    await open(tester);
    final folder = Directory.systemTemp.createTempSync('neko-midnight');
    addTearDown(() => folder.deleteSync(recursive: true));
    File('${folder.path}/歌.lrc').writeAsStringSync('[00:12.50]第一句');
    final lines = await tester.runAsync(
      () => lyricsOf(player, Track(path: '${folder.path}/歌.flac', title: '歌', artist: '')),
    );
    expect([for (final line in lines!) (line.time, line.text)], [(const Duration(milliseconds: 12500), '第一句')]);
    final none = await tester.runAsync(() => lyricsOf(player, Track(path: '${folder.path}/没有.flac', title: '没有', artist: '')));
    expect(none, isEmpty);
    await close(tester);
  });

  testWidgets('扫描到的歌也认旁边的歌词；不在这台电脑上的不给选', (tester) async {
    await open(tester);
    final folder = Directory.systemTemp.createTempSync('neko-midnight');
    addTearDown(() => folder.deleteSync(recursive: true));
    File('${folder.path}/歌.flac').writeAsStringSync('x');
    File('${folder.path}/歌.lrc').writeAsStringSync('[00:12.50]第一句');
    final here = Track.fromLocal(localSong(1, title: '屋顶上的夏天'));
    final away = Track.fromLocal(localSong(2, title: '海边录音'));
    player.locate = (fingerprint) => fingerprint == here.local!.fingerprint ? '${folder.path}/歌.flac' : null;
    final lines = await tester.runAsync(() => lyricsOf(player, here));
    expect([for (final line in lines!) line.text], ['第一句']);
    final list = player.playlists.single.id;
    for (final track in [here, away]) {
      player.toggleFavorite(track);
      player.addToPlaylist(list, track);
    }
    await tester.pumpAndSettle();
    expect(find.text('屋顶上的夏天'), findsOneWidget);
    expect(find.text('海边录音'), findsNothing);
    await tester.tap(find.widgetWithText(ChoiceChip, '通勤路上'));
    await tester.pumpAndSettle();
    expect(find.text('屋顶上的夏天'), findsOneWidget);
    expect(find.text('海边录音'), findsNothing);
    await tester.enterText(find.byType(TextField), '猫耳机');
    await tester.pumpAndSettle();
    expect(find.text('屋顶上的夏天'), findsOneWidget);
    expect(find.text('海边录音'), findsNothing);
    await close(tester);
  });

  testWidgets('窄窗口和放大的文字都不溢出', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester, size: const Size(360, 560));
    source.lyric = [for (var index = 10; index < 50; index++) '[00:$index.00]第 $index 句歌词，写得长一点看看会不会挤出去'].join('\n');
    await tester.tap(find.text('晴天'));
    await tester.pumpAndSettle();
    expect(find.textContaining('第 34 句'), findsWidgets, reason: '默认的那句一打开就看得到');
    expect(tester.takeException(), isNull);
    await close(tester);
  });
}
