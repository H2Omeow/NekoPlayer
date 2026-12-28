import 'dart:async';

import 'package:flutter/material.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_find.dart';
import '../../video/bili_suggest.dart';
import '../neko_theme.dart';
import 'video_badges.dart';
import 'video_hub.dart';
import 'video_paging.dart';
import 'video_search_results.dart';
import 'video_widgets.dart';

/// 独立的搜索结果页：关键词、搜索推荐、排序、热搜、分页都在这里。
class VideoSearchPage extends StatefulWidget {
  const VideoSearchPage({
    super.key,
    required this.hub,
    this.initialQuery = '',
  });

  final VideoHub hub;
  final String initialQuery;

  @override
  State<VideoSearchPage> createState() => _VideoSearchPageState();
}

class _VideoSearchPageState extends State<VideoSearchPage> {
  BiliClient get client => widget.hub.client;
  late final TextEditingController controller;
  final inputFocus = FocusNode();
  final scrollController = ScrollController();

  String query = '';

  /// 正在看哪一类结果。每一类的内容、排序和滚动位置各管各的，换过去才加载。
  SearchKind kind = SearchKind.video;
  final _orders = <SearchKind, String>{};
  String get order => _orderOf(kind);
  String _orderOf(SearchKind kind) => _orders[kind] ?? kind.orders.firstOrNull?.$1 ?? '';
  int duration = 0;

  /// 看过的其他类；搜新词就全部重来。
  final _finders = <SearchKind, PagedLoader<Object>>{};

  /// 现在这些视频是搜哪个词得到的。
  String? _videosFor;
  List<BiliVideo> results = const [];
  List<String> hotWords = const [];
  bool loading = false;
  bool loadingMore = false;
  bool hasMore = true;
  String? error;
  int page = 0;
  int _searchToken = 0;

  /// 正在打字：有推荐词时盖住下面的内容。搜索之后收起来。
  bool suggesting = false;
  List<BiliSuggestion> suggestions = const [];
  Timer? _debounce;
  int _suggestToken = 0;

  @override
  void initState() {
    super.initState();
    query = widget.initialQuery.trim();
    controller = TextEditingController(text: query);
    scrollController.addListener(_onScroll);
    unawaited(_loadHotWords());
    if (query.isNotEmpty) unawaited(_search(reset: true));
  }

  @override
  void dispose() {
    _dropFinders();
    _debounce?.cancel();
    inputFocus.dispose();
    controller.dispose();
    scrollController.dispose();
    super.dispose();
  }

  void _dropFinders() {
    for (final loader in _finders.values) {
      loader.dispose();
    }
    _finders.clear();
  }

  /// 搜的词变了，或者换到了还没加载的一类。
  void _show(SearchKind next) {
    setState(() {
      kind = next;
      if (next != SearchKind.video && query.trim().isNotEmpty) {
        _finders[next] ??= SearchResultList.loaderFor(client, next, query.trim(), () => _orderOf(next));
      }
    });
    if (next == SearchKind.video && query.trim().isNotEmpty && _videosFor != query) unawaited(_search(reset: true));
  }

  void _sortBy(String next) {
    if (order == next) return;
    setState(() => _orders[kind] = next);
    if (query.trim().isEmpty) return;
    kind == SearchKind.video ? unawaited(_search(reset: true)) : unawaited(_finders[kind]?.refresh());
  }

  Future<void> _loadHotWords() async {
    final words = await client.hotSearchWords();
    if (!mounted) return;
    setState(() => hotWords = words);
  }

  void _onScroll() {
    // 出错后不随滚动自动重试，由列表底部的「重试」触发
    if (!mounted || !scrollController.hasClients || !hasMore || loading || loadingMore || error != null) return;
    if (scrollController.position.pixels >= scrollController.position.maxScrollExtent - 240) {
      unawaited(_search(reset: false));
    }
  }

  Future<void> _search({required bool reset}) async {
    final keyword = query.trim();
    if (keyword.isEmpty) return;
    // 换了关键词或排序之后，先前那次的结果不算数
    final token = reset ? ++_searchToken : _searchToken;
    setState(() {
      if (reset) {
        loadingMore = false;
        loading = true;
        error = null;
        results = const [];
        page = 0;
        hasMore = true;
        _videosFor = query;
      } else {
        loadingMore = true;
      }
    });
    try {
      final next = reset ? 1 : page + 1;
      final list = await client.search(
        keyword,
        page: next,
        order: _orderOf(SearchKind.video),
        duration: duration,
      );
      if (!mounted || token != _searchToken) return;
      setState(() {
        page = next;
        final before = reset ? 0 : results.length;
        results = reset ? list : [...results, ...list.where((e) => !results.any((x) => x.bvid == e.bvid))];
        // 没带来新结果也算到底，避免反复请求同一页
        hasMore = list.isNotEmpty && results.length > before;
        loading = false;
        loadingMore = false;
      });
      // 窗口很高时一页填不满，滚动条不会动，要主动接着加载
      WidgetsBinding.instance.addPostFrameCallback((_) => _onScroll());
    } catch (err) {
      if (!mounted || token != _searchToken) return;
      setState(() {
        error = biliErrorText(err);
        loading = false;
        loadingMore = false;
      });
    }
  }

  // ==================== 搜索推荐 ====================

  void _onInput(String value) {
    _debounce?.cancel();
    final token = ++_suggestToken;
    final word = value.trim();
    setState(() {
      suggesting = word.isNotEmpty;
      if (word.isEmpty) {
        suggestions = const [];
        query = '';
      }
    });
    if (word.isEmpty) return;
    _debounce = Timer(const Duration(milliseconds: 150), () => unawaited(_loadSuggestions(word, token)));
  }

  /// 只认最后一次输入的结果；失败就不显示推荐，不打扰。
  Future<void> _loadSuggestions(String word, int token) async {
    var next = const <BiliSuggestion>[];
    try {
      next = await client.suggest(word);
    } catch (_) {
      // 推荐词取不到不影响搜索
    }
    if (!mounted || token != _suggestToken) return;
    setState(() => suggestions = next);
  }

  void _closeSuggestions() {
    _debounce?.cancel();
    _suggestToken++;
    suggesting = false;
    suggestions = const [];
  }

  /// 把推荐词填进输入框继续改，不搜索。
  void _fill(String word) {
    controller.value = TextEditingValue(text: word, selection: TextSelection.collapsed(offset: word.length));
    inputFocus.requestFocus();
    _onInput(word);
  }

  void _submit() {
    final word = controller.text.trim();
    if (word.isEmpty) return;
    setState(_closeSuggestions);
    query = word;
    _dropFinders();
    _videosFor = null;
    _show(kind);
  }

  void _pickWord(String word) {
    controller.text = word;
    _submit();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: NekoPalette.of(context).canvas,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildSearchBar(context, colors),
            _buildSortRow(context, colors),
            Expanded(child: _buildBody(context, colors)),
          ],
        ),
      ),
    );
  }

  Widget _buildSearchBar(BuildContext context, ColorScheme colors) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.md, NekoSpace.lg, NekoSpace.sm),
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.arrow_back),
            tooltip: tr('返回'),
          ),
          Expanded(
            child: TextField(
              controller: controller,
              focusNode: inputFocus,
              autofocus: widget.initialQuery.isEmpty,
              textInputAction: TextInputAction.search,
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: tr('搜索视频、直播、用户和专栏'),
                prefixIcon: const Icon(Icons.search, size: 20),
                suffixIcon: controller.text.isEmpty
                    ? null
                    : IconButton(
                        icon: const Icon(Icons.close, size: 18),
                        onPressed: () {
                          controller.clear();
                          _onInput('');
                        },
                      ),
                isDense: true,
                filled: true,
                fillColor: colors.surfaceContainerHigh,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(NekoRadius.control),
                  borderSide: BorderSide.none,
                ),
              ),
              onChanged: _onInput,
            ),
          ),
          const SizedBox(width: 8),
          FilledButton(onPressed: _submit, child: Text(tr('搜索'))),
        ],
      ),
    );
  }

  /// 分类一行，排序和时长一行。窗口变窄时横向滚动，不溢出。
  Widget _buildSortRow(BuildContext context, ColorScheme colors) {
    Widget row(List<Widget> children) => SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: NekoSpace.lg),
      child: Row(children: children),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        row([
          for (final item in SearchKind.values)
            Padding(
              padding: const EdgeInsets.only(right: NekoSpace.sm),
              child: ChoiceChip(
                label: Text(tr(item.label)),
                selected: kind == item,
                onSelected: (_) => _show(item),
                visualDensity: VisualDensity.compact,
                showCheckmark: false,
              ),
            ),
        ]),
        if (kind.orders.isNotEmpty)
          row([
            for (final (value, label) in kind.orders)
              TextButton(
                onPressed: () => _sortBy(value),
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  foregroundColor: order == value ? colors.primary : colors.onSurfaceVariant,
                ),
                child: Text(tr(label)),
              ),
            if (kind == SearchKind.video)
              PopupMenuButton<int>(
                tooltip: tr('视频时长'),
                initialValue: duration,
                onSelected: (value) {
                  if (value == duration) return;
                  setState(() => duration = value);
                  if (query.trim().isNotEmpty) unawaited(_search(reset: true));
                },
                itemBuilder: (_) => [
                  for (final (value, label) in searchDurations) PopupMenuItem(value: value, child: Text(tr(label))),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: NekoSpace.sm, vertical: 6),
                  child: Row(
                    children: [
                      Text(
                        tr(searchDurations.firstWhere((item) => item.$1 == duration).$2),
                        style: Theme.of(context).textTheme.labelLarge?.copyWith(
                          color: duration == 0 ? colors.onSurfaceVariant : colors.primary,
                        ),
                      ),
                      Icon(Icons.arrow_drop_down, size: 20, color: colors.onSurfaceVariant),
                    ],
                  ),
                ),
              ),
          ]),
      ],
    );
  }

  Widget _buildSuggestions(BuildContext context, ColorScheme colors) {
    final style = Theme.of(context).textTheme.bodyLarge;
    return ListView.builder(
      key: const ValueKey('suggestions'),
      padding: const EdgeInsets.symmetric(vertical: NekoSpace.sm),
      itemCount: suggestions.length,
      itemBuilder: (context, index) {
        final item = suggestions[index];
        return InkWell(
          onTap: () => _pickWord(item.value),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(NekoSpace.xl, 2, NekoSpace.lg, 2),
            child: Row(
              children: [
                Icon(Icons.search, size: 18, color: colors.onSurfaceVariant),
                const SizedBox(width: NekoSpace.md),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        for (final part in item.parts)
                          TextSpan(text: part.text, style: part.hit ? TextStyle(color: colors.primary) : null),
                      ],
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: style,
                  ),
                ),
                IconButton(
                  onPressed: () => _fill(item.value),
                  icon: const Icon(Icons.north_west, size: 16),
                  tooltip: tr('填入搜索框'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildBody(BuildContext context, ColorScheme colors) {
    if (suggesting && suggestions.isNotEmpty) return _buildSuggestions(context, colors);
    if (query.trim().isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(NekoSpace.lg),
        children: [
          Text(tr('大家都在搜'), style: Theme.of(context).textTheme.titleSmall),
          const SizedBox(height: NekoSpace.sm),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final word in hotWords)
                ActionChip(
                  label: Text(word),
                  onPressed: () => _pickWord(word),
                ),
            ],
          ),
        ],
      );
    }
    return IndexedStack(
      index: kind.index,
      sizing: StackFit.expand,
      children: [
        for (final item in SearchKind.values)
          if (item == SearchKind.video)
            _buildVideos(context, colors)
          else if (_finders[item] case final loader?)
            SearchResultList(key: ValueKey(item), kind: item, loader: loader, hub: widget.hub)
          else
            const SizedBox.shrink(),
      ],
    );
  }

  Widget _buildVideos(BuildContext context, ColorScheme colors) {
    if (loading || _videosFor == null) return const Center(child: CircularProgressIndicator());
    if (error != null && results.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(error!, style: TextStyle(color: colors.onSurfaceVariant)),
            const SizedBox(height: NekoSpace.md),
            OutlinedButton(onPressed: () => unawaited(_search(reset: true)), child: Text(tr('重试'))),
          ],
        ),
      );
    }
    if (results.isEmpty) {
      return Center(child: Text(tr('没有找到相关视频'), style: TextStyle(color: colors.onSurfaceVariant)));
    }
    return NotificationListener<ScrollMetricsNotification>(
      // 窗口变大以后一页又填不满了
      onNotification: (_) {
        _onScroll();
        return false;
      },
      child: CustomScrollView(
        controller: scrollController,
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(NekoSpace.xl, NekoSpace.md, NekoSpace.xl, 0),
            sliver: SliverLayoutBuilder(
              builder: (context, constraints) => SliverGrid.builder(
                gridDelegate: videoGridDelegate(context, constraints.crossAxisExtent),
                itemCount: results.length,
                itemBuilder: (context, index) =>
                    VideoGridCard(
                      video: results[index],
                      hub: widget.hub,
                      onTap: () => widget.hub.openVideo(context, results[index]),
                    ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(NekoSpace.lg, NekoSpace.lg, NekoSpace.lg, NekoSpace.xxl),
              child: Center(
                child: loadingMore
                    ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2))
                    : error != null
                        ? TextButton.icon(
                            onPressed: () {
                              setState(() => error = null);
                              unawaited(_search(reset: false));
                            },
                            icon: const Icon(Icons.refresh, size: 16),
                            label: Text(tr('加载失败，点击重试')),
                          )
                        : !hasMore
                            ? Text(
                                tr('— 已经到底啦 —'),
                                style: Theme.of(context).textTheme.labelSmall?.copyWith(color: colors.onSurfaceVariant),
                              )
                            : const SizedBox(height: 22),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
