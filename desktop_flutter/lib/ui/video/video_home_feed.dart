import 'dart:async';

import 'package:flutter/widgets.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import 'live/live_feed.dart';

/// 视频首页的内容。跟着软件走，不跟着页面走：切到别的页面再回来，还是原来那些视频和位置；
/// 重新打开软件，或者窗口收起来半小时以上再打开，才换一批新的。
class VideoHomeFeed extends ChangeNotifier {
  VideoHomeFeed(this.client) {
    _window = AppLifecycleListener(onHide: () => _hidden = now(), onShow: _onShow);
  }

  static const _away = Duration(minutes: 30);

  final BiliClient client;

  /// 「直播」分区的内容。
  late final live = LiveFeed(client);
  late final AppLifecycleListener _window;
  DateTime? _hidden;

  /// 测试里换成自己拨的时间。
  @visibleForTesting
  DateTime Function() now = DateTime.now;

  /// 首页分区。'live' 早就是「音乐现场」了，直播只好另起一个名字。
  static const kinds = <String, String>{
    'recommend': '推荐',
    'stream': '直播',
    'live': '音乐现场',
    'mv': 'MV',
    'knowledge': '知识',
    'following': '关注',
  };
  String kind = 'recommend';
  bool get streaming => kind == 'stream';
  List<BiliVideo> items = const [];
  bool loading = false;
  bool hasMore = true;
  String? error;

  /// 滚到哪里了，回来时接着看。
  double offset = 0;

  int _page = 1;
  bool _opened = false;
  bool _disposed = false;

  /// 每次「重新加载」都换一个代号；旧请求回来时发现代号对不上就丢弃，
  /// 这样加载途中切换分区不会被忽略，旧分区的结果也不会落到新分区下面。
  int _generation = 0;

  /// 首页显示出来时调用：已经有内容就什么也不做。
  void open() {
    if (_opened) return;
    _opened = true;
    unawaited(load(reset: true));
  }

  void _onShow() {
    final hidden = _hidden;
    _hidden = null;
    if (!_opened || hidden == null || now().difference(hidden) < _away) return;
    refresh();
  }

  void show(String next) {
    kind = next;
    if (!streaming) {
      unawaited(load(reset: true));
      return;
    }
    _generation++;
    loading = false;
    error = null;
    items = const [];
    offset = 0;
    live.open();
    notifyListeners();
  }

  void refresh() => streaming ? live.refresh() : unawaited(load(reset: true));

  Future<void> load({required bool reset}) async {
    if (loading && !reset) return;
    final generation = reset ? ++_generation : _generation;
    loading = true;
    error = null;
    if (reset) {
      _page = 1;
      hasMore = true;
      items = const [];
      offset = 0;
    }
    notifyListeners();
    try {
      final next = switch (kind) {
        'live' => await client.search('音乐现场', page: _page),
        'mv' => await client.search('MV 音乐', page: _page),
        'knowledge' => await client.search('知识', page: _page),
        'following' => await client.followingVideos(page: _page),
        _ => await client.popular(page: _page),
      };
      if (_disposed || generation != _generation) return;
      final before = items.length;
      items = {for (final item in [...items, ...next]) item.bvid: item}.values.toList(growable: false);
      // 没有带来任何新视频就是到底了，否则滚动到底会无限请求同一页
      hasMore = items.length > before;
      _page++;
    } catch (failure) {
      if (_disposed || generation != _generation) return;
      error = failure is BiliException && failure.restricted
          ? tr('B 站暂时限制了访问，登录后再试')
          : tr('加载失败：') + failure.toString();
    }
    loading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    live.dispose();
    _window.dispose();
    super.dispose();
  }
}
