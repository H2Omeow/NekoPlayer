import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/appearance_controller.dart';
import 'package:nekoplayer_desktop/data/site_client.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/ui/appearance_page.dart';
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/player_background.dart';
import 'package:nekoplayer_desktop/ui/widgets/blurred_image.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('custom font loads, applies to the theme and clears', () async {
    final appearance = AppearanceController()..readable = false;
    await appearance.setCustomFont(
      'assets/fonts/NotoSansCJKsc-Regular.otf',
    );
    expect(appearance.fontPath, endsWith('.otf'));
    expect(appearance.fontFamily, startsWith('NekoCustom'));
    final theme = nekoTheme(customFont: appearance.fontFamily);
    expect(theme.textTheme.bodyLarge?.fontFamily, appearance.fontFamily);
    appearance.clearCustomFont();
    expect(appearance.fontPath, isNull);
    expect(appearance.fontFamily, isNull);
    appearance.dispose();
  });

  test('unsupported font files are rejected without changing the font', () async {
    final appearance = AppearanceController()..readable = false;
    await expectLater(
      appearance.setCustomFont('assets/fonts/OFL.txt'),
      throwsA(isA<MusicSearchException>()),
    );
    expect(appearance.fontFamily, isNull);
    appearance.dispose();
  });

  test(
    'late random wallpaper response cannot replace a newer local choice',
    () async {
      final response = Completer<Map<String, dynamic>>();
      final appearance = AppearanceController()..readable = false;
      final pending = appearance.randomWallpaper(
        site: SiteClient(transport: (_) => response.future),
      );
      appearance.update(wallpaperPath: '/new/local.png', showWallpaper: true);
      response.complete({
        'code': 200,
        'data': [
          {'url': '/local/wallpaper/a.png'},
        ],
      });
      await pending;
      expect(appearance.wallpaper, '/new/local.png');
      expect(appearance.wallpaperEnabled, isTrue);
      expect(appearance.busy, isFalse);
      expect(appearance.error, isNull);
      appearance.dispose();
    },
  );

  test('disposed wallpaper request never applies a late response', () async {
    final response = Completer<Map<String, dynamic>>();
    final appearance = AppearanceController()..readable = false;
    final pending = appearance.randomWallpaper(
      site: SiteClient(transport: (_) => response.future),
    );
    appearance.dispose();
    response.complete({'code': 200, 'data': []});
    await pending;
    expect(appearance.wallpaper, isNull);
  });

  test(
    'appearance constrains resource-heavy effects and ignores nonfinite values',
    () {
      final appearance = AppearanceController()..readable = false;
      appearance.update(
        textScale: 20,
        darkness: 0,
        blurRadius: 200,
        controlAlpha: 0,
      );
      expect(appearance.scale, 1.4);
      expect(appearance.mask, .35);
      expect(appearance.blur, 20);
      expect(appearance.controls, .2);
      appearance.update(
        playerMode: PlayerBackground.wallpaper,
        playerDarkness: 0,
        playerBlurRadius: 500,
      );
      expect(appearance.playerBackground, PlayerBackground.wallpaper);
      expect(appearance.playerMask, .35);
      expect(appearance.playerBlur, 20);
      appearance.update(
        playerDarkness: double.nan,
        playerBlurRadius: double.infinity,
      );
      expect(appearance.playerMask, .35);
      expect(appearance.playerBlur, 20);
      appearance.update(textScale: double.nan, blurRadius: double.infinity);
      expect(appearance.scale, 1.4);
      expect(appearance.blur, 20);
      appearance.update(
        wallpaperPath: '/local/image.png',
        showWallpaper: true,
        downloads: '/local/music',
      );
      expect(appearance.wallpaperEnabled, isTrue);
      appearance.update(clearWallpaper: true, resetDownloads: true);
      expect(appearance.wallpaperEnabled, isFalse);
      expect(appearance.wallpaper, isNull);
      expect(appearance.downloadDirectory, isNull);
      appearance.dispose();
    },
  );

  test(
    'wallpaper list never sends auth or accepts external and traversal URLs',
    () async {
      final site = SiteClient(
        transport: (request) async {
          expect(request.token, isEmpty);
          expect(request.uri.path, '/local/wallpaper/list');
          expect(request.uri.queryParameters['orientation'], 'horizontal');
          return {
            'code': 200,
            'data': [
              {'url': '/local/wallpaper/a.png'},
              {'url': '/data/wallpaper/%E4%B8%BB%E5%9B%BE013.png'},
              {
                'url': '/data/wallpaper/huge.jpg',
                'width': 11004,
                'height': 6196,
              },
              {'url': 'https://evil.example/image.png'},
              {'url': 'http://player.nekoh2o.top/local/wallpaper/insecure.png'},
              {'url': '/local/wallpaper/../../secret'},
              {'url': 'https://user@player.nekoh2o.top/local/wallpaper/b.png'},
            ],
          };
        },
      );
      expect((await site.wallpapers()).map((uri) => uri.path), [
        '/local/wallpaper/a.png',
        '/data/wallpaper/%E4%B8%BB%E5%9B%BE013.png',
      ]);
    },
  );

  testWidgets(
    'player backdrop rejects unsafe artwork and falls back without network',
    (tester) async {
      final appearance = AppearanceController()..readable = false;
      for (final artwork in [
        'file:///secret',
        'https://token@host/art.jpg',
        'data:image/png;base64,123',
      ]) {
        await tester.pumpWidget(
          MaterialApp(
            home: PlayerBackdrop(
              appearance: appearance,
              track: Track.fromOnline(
                OnlineSong(
                  provider: MusicProvider.netease,
                  id: '1',
                  title: 'Test',
                  artist: 'Neko',
                  artwork: artwork,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(Image), findsNothing);
        expect(find.byType(BlurredImage), findsNothing);
        expect(tester.takeException(), isNull);
      }
      for (final mode in PlayerBackground.values) {
        appearance.update(playerMode: mode);
        await tester.pumpWidget(
          MaterialApp(
            home: PlayerBackdrop(appearance: appearance, track: null),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      await tester.pumpWidget(const SizedBox());
      appearance.dispose();
    },
  );

  testWidgets(
    'appearance controls fit compact windows with large system text',
    (tester) async {
      tester.view.physicalSize = const Size(480, 760);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final appearance = AppearanceController()..readable = false;
      await tester.pumpWidget(
        MaterialApp(
          theme: nekoTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(1.3)),
            child: child!,
          ),
          home: AppearancePage(controller: appearance),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('浅色'));
      expect(appearance.theme, ThemeMode.light);
      await tester.pumpWidget(const SizedBox());
      appearance.dispose();
    },
  );

  test('节日主题记得住；以前的设置里没有这一项，按自动来', () async {
    final store = InMemorySharedPreferencesAsync.empty();
    SharedPreferencesAsyncPlatform.instance = store;
    final appearance = AppearanceController();
    await appearance.initialize();
    expect(appearance.festivalTheme, FestivalTheme.auto);
    appearance.update(festivalMode: FestivalTheme.off);
    await pumpEventQueue();
    appearance.dispose();

    final later = AppearanceController();
    await later.initialize();
    expect(later.festivalTheme, FestivalTheme.off);
    later.dispose();

    const key = 'nekoplayer.flutter.appearance.v1';
    final prefs = SharedPreferencesAsync();
    final saved = jsonDecode((await prefs.getString(key))!) as Map<String, dynamic>;
    await prefs.setString(key, jsonEncode(saved..remove('festivalTheme')));
    final old = AppearanceController();
    await old.initialize();
    expect((old.festivalTheme, old.readable), (FestivalTheme.auto, true));
    old.dispose();
  });

  testWidgets('外观页选节日主题，说明跟着换', (tester) async {
    final appearance = AppearanceController()..readable = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: nekoTheme(),
        home: Scaffold(body: AppearancePage(controller: appearance)),
      ),
    );
    expect(find.textContaining('12 月 24 日到 1 月 3 日换上红金配色'), findsOneWidget);
    for (final (label, mode, about) in const [
      ('一直打开', FestivalTheme.on, '一直用红金配色，倒计时只在元旦前后显示'),
      ('关闭', FestivalTheme.off, '元旦前后也不换颜色，不显示倒计时'),
    ]) {
      await tester.tap(find.widgetWithText(ChoiceChip, label).first);
      await tester.pump();
      expect(appearance.festivalTheme, mode);
      expect(find.text(about), findsOneWidget);
      expect(appearance.festive, mode == FestivalTheme.on);
    }
    await tester.pumpWidget(const SizedBox());
    appearance.dispose();
  });

  test('节日配色只换颜色；平时的播放按钮还是原来那样', () {
    for (final brightness in Brightness.values) {
      final plain = nekoTheme(brightness: brightness);
      final festive = nekoTheme(brightness: brightness, festive: true);
      final palette = plain.extension<NekoPalette>()!;
      expect((palette.play, palette.onPlay), (plain.colorScheme.onSurface, plain.colorScheme.surface));
      final red = festive.extension<NekoPalette>()!;
      expect((red.play, red.onPlay), (festive.colorScheme.primary, festive.colorScheme.onPrimary));
      expect(festive.colorScheme.primary, isNot(plain.colorScheme.primary));
      expect(festive.brightness, brightness);
      expect(festive.textTheme.bodyMedium!.fontSize, plain.textTheme.bodyMedium!.fontSize);
    }
  });
}
