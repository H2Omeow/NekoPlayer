import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/appearance_controller.dart';
import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/festival/festival_clock.dart';
import 'package:nekoplayer_desktop/i18n/app_language.dart';
import 'package:nekoplayer_desktop/ui/festival/countdown_card.dart';
import 'package:nekoplayer_desktop/ui/festival/midnight_overlay.dart';
import 'package:nekoplayer_desktop/ui/festival/red_envelope_dialog.dart';
import 'package:nekoplayer_desktop/ui/video/video_fullscreen.dart';
import 'package:nekoplayer_desktop/ui/video/video_player_page.dart';
import 'package:nekoplayer_desktop/ui/video/video_stage.dart';
import 'package:nekoplayer_desktop/video/bili_client.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import 'cloud_fakes.dart';
import 'festival_fakes.dart';
import 'festival_stage.dart';
import 'social_fakes.dart';

void main() {
  final midnight = DateTime.utc(2027);
  final overlay = find.byType(MidnightOverlay);
  final songs = [socialTrack('1', '夜曲', '周杰伦'), socialTrack('2', '晴天', '周杰伦')];

  setUp(() {
    SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() => videoFullscreen.value = false);

  Finder within(String text) => find.descendant(of: overlay, matching: find.text(text));

  group('零点那一刻', () {
    testWidgets('最后十秒盖上大数字，零点放烟花，没人动就自己收起', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2026, 12, 31, 23, 59, 40), playing: songs);
      final focus = FocusManager.instance.primaryFocus;
      await stage.until(midnight.subtract(const Duration(seconds: 11)));
      expect(overlay, findsNothing);
      await stage.until(midnight.subtract(const Duration(seconds: 10)));
      expect(within('10'), findsOneWidget);
      await stage.until(midnight.subtract(const Duration(seconds: 1)));
      expect(within('1'), findsOneWidget);
      expect(find.byType(Fireworks), findsNothing);

      await stage.until(midnight);
      expect(within('2027，新年快乐'), findsOneWidget);
      expect(find.byType(Fireworks), findsOneWidget);
      expect(find.text('看刘德华《恭喜发财》'), findsWidgets);
      expect(find.byType(RedEnvelopeDialog), findsNothing, reason: '红包等它收起来');
      expect((stage.engine.playing, FocusManager.instance.primaryFocus), (true, focus), reason: '不停歌，不抢键盘');

      await tester.pump(const Duration(seconds: 14));
      expect(overlay, findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(overlay, findsNothing);
      await stage.settle();
      expect(find.byType(RedEnvelopeDialog), findsOneWidget);
      await stage.close();
    });

    testWidgets('点一下或按 Esc 就关，关了不再来；别的键照常给下面', (tester) async {
      for (final close in [
        () => tester.tapAt(const Offset(30, 30)),
        () => tester.sendKeyEvent(LogicalKeyboardKey.escape),
      ]) {
        final stage = FestivalStage(tester);
        await stage.open(beijing(2026, 12, 31, 23, 59, 52));
        expect(overlay, findsOneWidget);
        await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
        await tester.pump();
        expect(overlay, findsOneWidget);
        await close();
        await tester.pump();
        expect(overlay, findsNothing);
        await stage.until(midnight.subtract(const Duration(seconds: 3)));
        hideWindow(tester);
        showWindow(tester);
        await stage.until(midnight.add(const Duration(seconds: 1)));
        expect(overlay, findsNothing);
        await stage.close();
      }
    });

    testWidgets('窗口收起来时什么都不做，零点前回来接着数，过了就算了', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2026, 12, 31, 23, 59, 30));
      showWindow(tester);
      hideWindow(tester);
      await stage.until(midnight.subtract(const Duration(seconds: 6)));
      expect(overlay, findsNothing);
      showWindow(tester);
      await tester.pump();
      await tester.pump();
      expect(within('6'), findsOneWidget);
      hideWindow(tester);
      await stage.until(midnight.add(const Duration(seconds: 2)));
      showWindow(tester);
      await tester.pump();
      await tester.pump();
      expect(overlay, findsNothing);
      await stage.close();
    });

    testWidgets('全屏看视频时不盖住，到点说一声；退出全屏就接着数', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2026, 12, 31, 23, 59, 40));
      videoFullscreen.value = true;
      await stage.until(midnight.subtract(const Duration(seconds: 2)));
      expect(overlay, findsNothing);
      await stage.until(midnight);
      expect(overlay, findsNothing);
      expect(find.text('2027，新年快乐'), findsOneWidget);
      await stage.close();

      videoFullscreen.value = false;
      final again = FestivalStage(tester);
      await again.open(beijing(2026, 12, 31, 23, 59, 40));
      videoFullscreen.value = true;
      await again.until(midnight.subtract(const Duration(seconds: 7)));
      videoFullscreen.value = false;
      await tester.pump();
      await tester.pump();
      expect(within('7'), findsOneWidget);
      await again.close();
    });

    testWidgets('性能模式和减少动画时只有字；关了节日主题就都没有', (tester) async {
      final stage = FestivalStage(tester);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await stage.open(beijing(2026, 12, 31, 23, 59, 55));
      await stage.until(midnight);
      expect(within('2027，新年快乐'), findsOneWidget);
      expect(find.byType(Fireworks), findsNothing);
      await stage.close();
      tester.platformDispatcher.clearAccessibilityFeaturesTestValue();

      final off = FestivalStage(tester);
      await off.open(beijing(2026, 12, 31, 23, 59, 30));
      off.appearance.update(festivalMode: FestivalTheme.off);
      await off.until(midnight.subtract(const Duration(seconds: 5)));
      expect(overlay, findsNothing);
      await off.close();
    });

    testWidgets('按钮打开视频，从头放，红包不来抢', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2026, 12, 31, 23, 59, 55));
      await stage.until(midnight);
      await tester.tap(find.descendant(of: overlay, matching: find.text('看刘德华《恭喜发财》')));
      await stage.settle();
      expect(overlay, findsNothing);
      expect(find.byType(VideoPlayerPage), findsOneWidget);
      expect(stage.hub.session!.video!.bvid, MidnightVideo.builtIn.bvid);
      expect(find.byType(RedEnvelopeDialog), findsNothing);
      stage.core.emit(duration: const Duration(seconds: 215), position: const Duration(seconds: 40));
      await stage.settle();

      // 回主页弹红包；关掉以后从卡片上再放一遍，又是从头
      stage.content.currentState!.pop();
      await stage.settle();
      expect(find.byType(RedEnvelopeDialog), findsOneWidget);
      await tester.tap(find.byTooltip('关闭'));
      await stage.settle();
      await tester.tap(find.text('看刘德华《恭喜发财》'));
      await stage.settle();
      expect(find.byType(VideoPlayerPage), findsOneWidget);
      expect(stage.core.isPlaying, isTrue);
      expect(stage.core.seeks.lastOrNull ?? stage.core.sources.last.start ?? Duration.zero, Duration.zero);
      await stage.close();
    });
  });

  group('踩点跨年', () {
    testWidgets('31 日打开开关：到点放视频，数字盖在画面上，不挡点按', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2026, 12, 31, 23, 50));
      expect(find.text('零点看刘德华《恭喜发财》'), findsOneWidget);
      expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse, reason: '默认关着');
      await tester.tap(find.byType(Switch));
      await stage.settle();
      expect(find.text('23:59:34 开始，零点正好唱到「恭喜」'), findsOneWidget);
      expect(find.text('到时候让软件开着就行'), findsOneWidget);

      await stage.until(midnight.subtract(const Duration(seconds: 28)));
      await stage.settle();
      expect(find.byType(VideoPlayerPage), findsOneWidget);
      stage.core.emit(duration: const Duration(seconds: 215), position: const Duration(milliseconds: 100));
      await stage.until(midnight.subtract(const Duration(seconds: 9)));
      expect(tester.widget<MidnightOverlay>(overlay).overVideo, isTrue);
      expect(find.descendant(of: overlay, matching: find.byType(IgnorePointer)), findsWidgets);
      expect(stage.core.isPlaying, isTrue);

      // 数字在画面里，进出全屏都跟着
      final picture = find.byType(VideoStage);
      Matcher inside() => isA<Rect>().having(
        (rect) => tester.getRect(picture).expandToInclude(rect),
        '和画面合起来',
        tester.getRect(picture),
      );
      expect(tester.getRect(within('9')), inside());
      expect(tester.getCenter(within('9')).dx, moreOrLessEquals(tester.getCenter(picture).dx));
      tester.widget<VideoStage>(picture).onToggleFullscreen();
      await tester.pump();
      await tester.pump();
      expect(tester.getSize(picture), const Size(1100, 900));
      expect(tester.getCenter(within('9')).dx, moreOrLessEquals(550));
      tester.widget<VideoStage>(picture).onToggleFullscreen();
      await tester.pump();
      await tester.pump();
      expect(tester.getRect(within('9')), inside());

      await stage.until(midnight);
      expect(within('2027，新年快乐'), findsOneWidget);
      expect(tester.getRect(within('2027，新年快乐')), inside());
      expect(find.descendant(of: overlay, matching: find.text('看刘德华《恭喜发财》')), findsNothing, reason: '已经在看了');
      await tester.pump(const Duration(seconds: 9));
      await tester.pump();
      expect(overlay, findsNothing);
      await stage.close();
    });

    testWidgets('窗口收起来也照样开始放，回来就看得到', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2026, 12, 31, 23, 58), playing: songs);
      await tester.tap(find.byType(Switch));
      await stage.settle();
      showWindow(tester);
      hideWindow(tester);
      await stage.until(midnight.subtract(const Duration(seconds: 25)));
      await stage.settle();
      expect((stage.core.opened, stage.core.isPlaying), (1, true));
      stage.core.emit(duration: const Duration(seconds: 215), position: const Duration(milliseconds: 100));
      await stage.until(midnight.subtract(const Duration(seconds: 15)));
      showWindow(tester);
      await stage.settle();
      expect(find.byType(VideoPlayerPage), findsOneWidget);
      await stage.close();
    });

    testWidgets('提前几天选好一首歌和一句，可以换，可以取消', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2026, 12, 28, 20), playing: songs);
      expect(find.byType(Switch), findsNothing);
      await tester.tap(find.text('踩点跨年'));
      await stage.settle();
      expect(find.text('刘德华《恭喜发财》'), findsOneWidget);
      await tester.tap(find.textContaining('正在放的这首'));
      await stage.settle();
      expect(find.text('这首歌没有歌词，拖到想在零点听到的地方。'), findsOneWidget);
      await tester.tap(find.text('就这样'));
      await stage.settle();
      // 三分钟的歌，默认停在中间
      expect(find.text('23:58:30 开始，和零点正好对上'), findsOneWidget);
      expect(find.text('换一首'), findsOneWidget);
      await tester.tap(find.byTooltip('取消'));
      await stage.settle();
      expect(find.text('踩点跨年'), findsOneWidget);
      await stage.close();
    });

    testWidgets('放不了就说一声，正在放的歌不受影响', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2026, 12, 31, 23, 58), playing: songs);
      final host = stage.host;
      stage.client.detailFailure = const BiliException('视频不见了', -404);
      await tester.tap(find.byType(Switch));
      await stage.until(midnight.subtract(const Duration(seconds: 20)));
      await stage.settle();
      expect(find.text('零点的视频没能放出来'), findsOneWidget);
      expect(host.show!.plan, isNull);
      await stage.close();
    });

    testWidgets('服务器说没有推荐的视频，相关的入口都不出现', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2026, 12, 31, 20), video: null);
      expect(find.byType(Switch), findsNothing);
      expect(find.text('踩点跨年'), findsOneWidget);
      await tester.tap(find.text('踩点跨年'));
      await stage.settle();
      expect(find.text('推荐的视频'), findsNothing);
      await stage.close();
    });
  });

  group('红包和歌签', () {
    testWidgets('第一次打开主页弹一次，拆开写清楚每样在哪用', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2027, 1, 1, 9), frames: const ['newyear2027']);
      await stage.settle();
      expect(find.text('2027 年新年红包'), findsOneWidget);
      expect(find.text('元旦头像框'), findsNothing, reason: '还没拆');
      await tester.tap(find.text('拆'));
      await stage.settle();
      for (final gift in ['元旦头像框', '5 小时重置卡', '每周重置卡']) {
        expect(find.text(gift), findsOneWidget);
      }
      expect(find.textContaining('还没有送到'), findsNothing);
      expect(find.text('去看看'), findsNWidgets(3));
      await tester.tap(find.text('去看看').first);
      await stage.settle();
      expect(stage.profiles, ['me']);
      expect(find.byType(RedEnvelopeDialog), findsNothing);
      expect(find.text('拆红包'), findsNothing);
      await stage.close();

      final later = FestivalStage(tester);
      await later.open(beijing(2027, 1, 2, 9));
      await later.settle();
      expect(find.byType(RedEnvelopeDialog), findsNothing, reason: '每年只弹一次');
      await later.close();
    });

    testWidgets('没拆就关掉，卡片上留个入口；没到手的不说已经到手', (tester) async {
      final stage = FestivalStage(tester)..cards = () async => FakeCloudClient().current;
      await stage.open(beijing(2027, 1, 1, 9));
      await stage.settle();
      await tester.tap(find.byTooltip('关闭'));
      await stage.settle();
      await tester.tap(find.text('拆红包'));
      await stage.settle();
      await tester.tap(find.text('拆'));
      await stage.settle();
      expect(find.text('还没有送到，过一会儿再来看看'), findsOneWidget);
      expect(find.text('已经用掉了，或者还没有送到'), findsNWidgets(2));
      await tester.tap(find.text('收下了'));
      await stage.settle();
      expect(find.text('拆红包'), findsNothing);
      await stage.close();
    });

    testWidgets('服务器说得清的时候，用掉了和没送到分开说', (tester) async {
      for (final (received, words) in [({'newyear2027'}, '已经用掉了'), ({'newyear2026'}, '还没有送到，过一会儿再来看看')]) {
        SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
        final stage = FestivalStage(tester)
          ..cards = () async => (FakeCloudClient()
                ..gifts = const {'week'}
                ..received = received)
              .current;
        await stage.open(beijing(2027, 1, 1, 9));
        await stage.settle();
        await tester.tap(find.text('拆'));
        await stage.settle();
        // 头像框也还没送到
        expect(find.text(words), findsNWidgets(words == '已经用掉了' ? 1 : 2));
        expect(find.text('已经用掉了，或者还没有送到'), findsNothing);
        await tester.tap(find.text('收下了'));
        await stage.settle();
        await stage.close();
      }
    });

    testWidgets('没登录给登录按钮，登录以后还能拆；没绑云存储和连不上分开说', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2027, 1, 1, 9), signedIn: false);
      await stage.settle();
      await tester.tap(find.text('拆'));
      await stage.settle();
      expect(find.text('登录后可以领'), findsOneWidget);
      expect(find.textContaining('送到'), findsNothing);
      await tester.tap(find.text('登录'));
      await stage.settle();
      expect(stage.logins, 1);

      stage.social.social.start('me');
      for (final (trouble, words) in [
        (const CloudException(403, '', needSkland: true), '开通云存储后就有'),
        (const CloudException(503, ''), '现在看不到有没有送到，过一会儿去云存储里看看'),
      ]) {
        stage.cards = () async => throw trouble;
        final host = stage.host;
        host.openEnvelope(2027);
        await stage.settle();
        await tester.tap(find.text('拆'));
        await stage.settle();
        expect(find.text(words), findsNWidgets(2));
        await tester.tap(find.text('收下了'));
        await stage.settle();
      }
      await stage.close();
    });

    testWidgets('31 日收到头像框说一声；1 日红包里有，不说两遍', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2026, 12, 31, 12));
      stage.social.social.newFrame = 'newyear2027';
      stage.social.push('ready', {});
      stage.social.site.answer = (request) => request.uri.path == '/social/preferences'
          ? {'preferences': stage.social.site.prefs, 'frameNew': 'newyear2027'}
          : null;
      await stage.social.social.loadPreferences();
      await stage.settle();
      expect(find.text('收到一个元旦头像框，已经戴上了'), findsOneWidget);
      await tester.tap(find.text('去看看'));
      await stage.settle();
      expect(stage.profiles, ['me']);
      expect(stage.social.social.newFrame, isNull);
      await stage.close();

      final next = FestivalStage(tester);
      await next.open(beijing(2027, 1, 1, 9), signedIn: false);
      next.social.site.answer = (request) => request.uri.path == '/social/preferences'
          ? {'preferences': next.social.site.prefs, 'frameNew': 'newyear2027'}
          : null;
      next.social.social.start('me');
      await next.settle();
      expect(find.text('收到一个元旦头像框，已经戴上了'), findsNothing);
      expect(find.byType(RedEnvelopeDialog), findsOneWidget);
      await next.close();
    });

    testWidgets('一天一签，配一首自己的歌，可以直接放', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2027, 1, 2, 9), playing: songs);
      await stage.settle();
      await tester.tap(find.byTooltip('关闭'));
      await stage.settle();
      await tester.tap(find.text('抽一签'));
      await stage.settle();
      final host = stage.host;
      final drawn = host.fortunes.of(stage.appearance.festival.local)!;
      expect(find.text(drawn.words), findsOneWidget);
      expect(songs.map((song) => song.path), contains(drawn.track!.path));
      await tester.tap(find.text('播放'));
      await stage.settle();
      expect(stage.social.player.current!.path, drawn.track!.path);
      await tester.tap(find.text('今日歌签：${drawn.level}'));
      await stage.settle();
      expect(find.text(drawn.words), findsOneWidget, reason: '同一天不变');
      await tester.tap(find.text('关闭'));
      await stage.settle();
      await stage.close();

      final later = FestivalStage(tester);
      await later.open(beijing(2027, 1, 2, 20));
      await later.settle();
      expect(find.text('今日歌签：${drawn.level}'), findsOneWidget, reason: '重新打开软件也不变');
      await later.until(DateTime.utc(2027, 1, 3));
      expect(find.text('抽一签'), findsOneWidget);
      await later.close();
    });

    testWidgets('一首歌也没有时只给签文', (tester) async {
      final stage = FestivalStage(tester);
      await stage.open(beijing(2027, 1, 2, 9), video: null);
      await stage.settle();
      await tester.tap(find.byTooltip('关闭'));
      await stage.settle();
      expect(find.textContaining('恭喜发财'), findsNothing);
      await tester.tap(find.text('抽一签'));
      await stage.settle();
      expect(find.text('今日歌签'), findsOneWidget);
      expect(find.text('播放'), findsNothing);
      await stage.close();
    });
  });

  testWidgets('窄窗口、放大的文字、别的语言，每一天的卡片都不溢出', (tester) async {
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final usual = AppLanguage.debugOverride;
    addTearDown(() => AppLanguage.debugOverride = usual);
    for (final (start, size, scale, language) in [
      (beijing(2026, 12, 31, 12), const Size(360, 700), 1.4, 'zh-CN'),
      (beijing(2026, 12, 31, 12), const Size(760, 700), 1.0, 'en'),
      (beijing(2026, 12, 31, 12), const Size(360, 700), 1.0, 'ja'),
      (beijing(2027, 1, 1, 12), const Size(360, 700), 1.4, 'zh-CN'),
      (beijing(2027, 1, 1, 12), const Size(360, 700), 1.0, 'en'),
    ]) {
      AppLanguage.debugOverride = language;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      final stage = FestivalStage(tester);
      await stage.open(start, size: size);
      await stage.settle();
      if (find.byType(Switch).evaluate().isNotEmpty) {
        await tester.tap(find.byType(Switch));
        await stage.settle();
        expect(stage.host.show!.plan!.video, isTrue);
      }
      if (find.byType(RedEnvelopeDialog).evaluate().isNotEmpty) {
        await tester.tap(find.byType(RedEnvelopeDialog));
        await stage.settle();
        expect(find.byType(AlertDialog), findsOneWidget);
      }
      expect(find.byType(CountdownCard, skipOffstage: false), findsOneWidget);
      expect(tester.takeException(), isNull, reason: '$start $size $language');
      await stage.close();
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
    }
  });
}
