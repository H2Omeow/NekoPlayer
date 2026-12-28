import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/music_plugin.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/search_controller.dart' as online;
import 'package:nekoplayer_desktop/ui/neko_theme.dart';
import 'package:nekoplayer_desktop/ui/online_search_page.dart';

class TestCatalog implements MusicCatalog {
  final pages = <int>[];
  bool fail = false;

  @override
  Future<SearchPage> search(
    MusicProvider provider,
    String keyword,
    int page,
  ) async {
    pages.add(page);
    if (fail) throw const MusicSearchException('网络错误，请重试。');
    return SearchPage(
      songs: [
        OnlineSong(
          provider: provider,
          id: '$page',
          title: '$keyword $page',
          artist: '歌手',
        ),
      ],
      hasMore: page == 1,
    );
  }
}

class RecommendationCatalog extends TestCatalog
    implements SearchRecommendations {
  final suggestionRequests = <String>[];

  @override
  Future<List<String>> hotSearches(
    MusicProvider provider, {
    MusicPluginSource? source,
  }) async => const ['周深', '夜曲', '大鱼', '光亮', '若梦', '花开忘忧'];

  @override
  Future<List<String>> searchSuggestions(
    MusicProvider provider,
    String keyword, {
    MusicPluginSource? source,
  }) async {
    suggestionRequests.add(keyword);
    return ['$keyword 大鱼'];
  }
}

void main() {
  testWidgets(
    'online results expose favorite toggle and local playlist actions without playing',
    (tester) async {
      final controller = online.SearchController(TestCatalog());
      addTearDown(controller.dispose);
      final favorites = <String>{};
      OnlineSong? selected;
      var plays = 0;
      await controller.search('Neko');
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: OnlineSearchPage(
              controller: controller,
              onPlay: (_, _) => plays++,
              isFavorite: (song) => favorites.contains(song.key),
              onFavorite: (song) {
                if (!favorites.remove(song.key)) favorites.add(song.key);
              },
              onPlaylist: (song) => selected = song,
            ),
          ),
        ),
      );
      for (final action in ['收藏', '取消收藏', '添加到歌单…']) {
        await tester.tap(find.byTooltip('歌曲操作'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(action));
        await tester.pumpAndSettle();
      }
      expect(favorites, isEmpty);
      expect(selected?.id, '1');
      expect(plays, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('submit, paginate and switch sources without network access', (
    tester,
  ) async {
    final catalog = TestCatalog();
    final controller = online.SearchController(catalog);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: nekoTheme(),
        home: Scaffold(body: OnlineSearchPage(controller: controller)),
      ),
    );
    await tester.enterText(find.byType(TextField), '夜晚');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('夜晚 1'), findsOneWidget);
    await tester.tap(find.text('加载更多'));
    await tester.pumpAndSettle();
    expect(catalog.pages, [1, 2]);
    expect(find.text('夜晚 2'), findsOneWidget);
    await tester.tap(find.text('选择源'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('酷狗'));
    await tester.pumpAndSettle();
    expect(find.text('夜晚 1'), findsNothing);
    catalog.fail = true;
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('网络错误，请重试。'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact discovery page fits large system text', (tester) async {
    tester.view.physicalSize = const Size(360, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = online.SearchController(RecommendationCatalog());
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: nekoTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(2)),
          child: child!,
        ),
        home: Scaffold(body: OnlineSearchPage(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('热门搜索'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('hot searches and typing suggestions fill the search field', (
    tester,
  ) async {
    final catalog = RecommendationCatalog();
    final controller = online.SearchController(catalog);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: nekoTheme(),
        home: Scaffold(body: OnlineSearchPage(controller: controller)),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('热门搜索'), findsOneWidget);
    expect(find.text('夜曲'), findsOneWidget);
    await tester.tap(find.widgetWithText(ActionChip, '周深'));
    await tester.pumpAndSettle();
    expect(controller.keyword, '周深');
    expect(find.text('周深 1'), findsOneWidget);

    await tester.enterText(find.byType(TextField), '大');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(catalog.suggestionRequests, ['大']);
    expect(find.text('搜索建议'), findsOneWidget);
    expect(find.text('大 大鱼'), findsOneWidget);
    await tester.tap(find.widgetWithText(ActionChip, '大 大鱼'));
    await tester.pumpAndSettle();
    expect(controller.keyword, '大 大鱼');
    expect(find.text('大 大鱼 1'), findsOneWidget);
    expect(find.text('搜索建议'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
