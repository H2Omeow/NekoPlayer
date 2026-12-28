import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../video/bili_client.dart';
import '../../../video/bili_live.dart';
import '../video_paging.dart';

/// 视频首页「直播」分区的内容。和别的分区一样跟着软件走，切到别的页面再回来不重新加载。
class LiveFeed extends ChangeNotifier {
  LiveFeed(this.client);

  final BiliClient client;

  List<LiveArea> areas = const [];

  /// 选中的大分区，null 是推荐；[child] 是下面的小分区，null 是全部。
  LiveArea? parent;
  LiveArea? child;

  /// 关注的人里正在直播的；还没问到时是 null。
  List<LiveCard>? following;
  late bool member = client.session.account.isLogin;
  StreamSubscription<BiliAccount>? _accounts;
  late final rooms = PagedLoader<LiveCard>(_load, keyOf: (room) => room.roomId)..addListener(notifyListeners);

  /// 滚到哪里了，回来时接着看。
  double offset = 0;
  bool _disposed = false;

  /// 显示出来时调用：已经有内容就什么也不做。
  void open() {
    if (_accounts != null) return;
    _accounts = client.session.changes.listen((account) {
      if (account.isLogin == member) return;
      member = account.isLogin;
      following = null;
      notifyListeners();
      unawaited(_loadFollowing());
    });
    refresh();
  }

  void refresh() {
    if (areas.isEmpty) unawaited(_loadAreas());
    unawaited(_loadFollowing());
    unawaited(rooms.refresh());
  }

  void choose(LiveArea? next, {LiveArea? sub}) {
    if (next?.id == parent?.id && sub?.id == child?.id) return;
    parent = next;
    child = sub;
    unawaited(rooms.refresh());
  }

  Future<PageResult<LiveCard>> _load(int page) async {
    final chosen = parent;
    if (chosen != null) return client.live.rooms(parentArea: chosen.id, area: child?.id ?? 0, page: page);
    if (page > 1) return client.live.rooms(page: page);
    // 推荐的放前面，一次只给十几个，后面接着放人气高的。有一边能用就行
    final picks = client.live.recommend().then<List<LiveCard>?>((value) => value, onError: (_) => null);
    try {
      final popular = await client.live.rooms();
      return (items: [...?await picks, ...popular.items], hasMore: popular.hasMore);
    } catch (_) {
      final first = await picks;
      if (first == null || first.isEmpty) rethrow;
      return (items: first, hasMore: true);
    }
  }

  Future<void> _loadAreas() async {
    try {
      final found = await client.live.areas();
      if (_disposed) return;
      areas = found;
      notifyListeners();
    } catch (_) {
      // 分区取不到时照样能看推荐
    }
  }

  Future<void> _loadFollowing() async {
    if (!client.session.account.isLogin) return;
    try {
      final found = await client.live.following();
      if (_disposed) return;
      following = found;
      notifyListeners();
    } catch (_) {
      // 留着原来的
    }
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_accounts?.cancel());
    rooms.dispose();
    super.dispose();
  }
}
