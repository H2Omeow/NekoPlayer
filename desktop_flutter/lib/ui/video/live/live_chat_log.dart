import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../../video/bili_client.dart';
import '../../../video/bili_live_chat.dart';
import '../../../video/video_settings.dart';

/// 聊天列表里的一行；[id] 只增不减，列表靠它认出谁是谁。
typedef LiveChatLine = ({int id, LiveEvent event});

/// 聊天列表的内容，只留最近的一段。
class LiveChatLog extends ChangeNotifier {
  static const keep = 200;

  List<LiveChatLine> lines = const [];

  /// 还在置顶时间里的醒目留言。
  List<LiveSuperChat> pinned = const [];

  /// 最近进来的人，只占一行，不进列表。
  String entered = '';

  /// 停在底部，跟着新消息走。
  bool get following => _following;
  bool _following = true;
  set following(bool value) {
    if (_following == value) return;
    _following = value;
    notifyListeners();
  }

  int _nextId = 0;

  void pin(Iterable<LiveSuperChat> chats) {
    final all = {
      for (final chat in [...pinned, ...chats]) chat.id: chat,
    };
    pinned = all.values.toList()..sort((a, b) => b.price - a.price);
    notifyListeners();
  }

  void unpinExpired(int nowSec) {
    bool over(LiveSuperChat chat) => chat.endsAt > 0 && chat.endsAt <= nowSec;
    if (!pinned.any(over)) return;
    pinned = pinned.where((chat) => !over(chat)).toList();
    notifyListeners();
  }

  void add(Iterable<LiveEvent> events, {List<String> blockWords = const []}) {
    final blocked = [
      for (final word in blockWords)
        if (word.isNotEmpty) word.toLowerCase(),
    ];
    final fresh = <LiveChatLine>[];
    var changed = false;
    void put(LiveEvent event) => fresh.add((id: _nextId++, event: event));
    for (final event in events) {
      switch (event) {
        case LiveDanmaku():
          final text = event.text.toLowerCase();
          if (!blocked.any(text.contains)) put(event);
        case LiveSuperChat():
          pin([event]);
          put(event);
        case LiveSuperChatRemoved(:final ids):
          pinned = pinned.where((chat) => !ids.contains(chat.id)).toList();
          bool gone(LiveChatLine line) => switch (line.event) {
            LiveSuperChat(:final id) => ids.contains(id),
            _ => false,
          };
          lines = lines.where((line) => !gone(line)).toList();
          fresh.removeWhere(gone);
          changed = true;
        case LiveGift():
          // 同一个人连着送的并成一行
          final last = fresh.lastOrNull;
          if (last?.event case LiveGift(:final name, :final gift, :final count)
              when name == event.name && gift == event.gift) {
            fresh.last = (id: last!.id, event: LiveGift(name, gift, count + event.count));
          } else {
            put(event);
          }
        case LiveGuard() || LiveNotice():
          put(event);
        case LiveEnter(:final name):
          entered = name;
          changed = true;
        default:
          break;
      }
    }
    if (fresh.isNotEmpty) {
      final all = [...lines, ...fresh];
      lines = all.length > keep ? all.sublist(all.length - keep) : all;
    }
    if (changed || fresh.isNotEmpty) notifyListeners();
  }
}

/// 等着上屏的弹幕。来得太快时只留最新的，屏幕反正放不下。
class LiveDanmakuQueue {
  static const maxWaiting = 60;

  final _waiting = Queue<({BiliDanmaku item, int at})>();
  final _clock = Stopwatch()..start();

  /// 有新弹幕时叫醒画弹幕的那一层；没有画面在显示弹幕时是 null，也就不攒。
  VoidCallback? onArrive;

  int get now => _clock.elapsedMilliseconds;
  int get length => _waiting.length;

  void offer(LiveDanmaku event, DanmakuSettings settings, {int? at}) {
    final wake = onArrive;
    if (wake == null || !_allowed(event, settings)) return;
    final time = at ?? now;
    if (_waiting.length >= maxWaiting) _waiting.removeFirst();
    _waiting.add((
      item: BiliDanmaku(
        progressMs: time,
        mode: event.mode,
        fontSize: event.fontSize,
        color: event.color,
        content: event.text.replaceAll('\n', ' '),
      ),
      at: time,
    ));
    wake();
  }

  /// 和点播同一套开关：滚动、顶部、底部、彩色和屏蔽词。
  static bool _allowed(LiveDanmaku event, DanmakuSettings settings) {
    if (!settings.enabled) return false;
    if (event.mode == 5 ? !settings.showTop : event.mode == 4 ? !settings.showBottom : !settings.showScroll) return false;
    if (!settings.keepColor && event.color != 0xFFFFFF) return false;
    final text = event.text.toLowerCase();
    return !settings.blockWords.any((word) => word.isNotEmpty && text.contains(word.toLowerCase()));
  }

  ({BiliDanmaku item, int at})? get first => _waiting.firstOrNull;
  void take() => _waiting.removeFirst();
  void clear() => _waiting.clear();
}
