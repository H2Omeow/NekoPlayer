import 'dart:async';
import 'dart:convert';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';

import '../../i18n/tr.dart';
import '../../video/bili_client.dart';
import '../../video/bili_messages.dart';
import '../../video/bili_upload.dart';
import 'comment_pictures.dart';

/// 开着页面时多久看一次新消息。私信没有推送接口，太勤会被限制。
const sessionsPoll = Duration(seconds: 30);
const chatPoll = Duration(seconds: 8);

/// 页面关掉以后还回来的请求不能再通知界面。
abstract class _Notifier extends ChangeNotifier {
  bool gone = false;

  void changed() {
    if (!gone) notifyListeners();
  }

  @override
  void dispose() {
    gone = true;
    super.dispose();
  }
}

/// 私信会话列表。
class MessageListState extends _Notifier {
  MessageListState(this.client);

  final BiliClient client;
  List<MessageSession> sessions = const [];
  bool loading = false;
  bool loaded = false;
  bool hasMore = false;
  Object? failure;

  Future<void> refresh() => _load(0);

  Future<void> loadMore() async {
    if (!hasMore || failure != null) return;
    final times = [
      for (final session in sessions)
        if (!session.pinned) session.time,
    ];
    if (times.isNotEmpty) await _load(times.reduce((a, b) => a < b ? a : b));
  }

  Future<void> retry() {
    failure = null;
    return sessions.isEmpty ? refresh() : loadMore();
  }

  Future<void> _load(int before) async {
    if (loading) return;
    loading = true;
    changed();
    try {
      final page = await client.messageSessions(before: before);
      final merged = arrange(page.items, sessions);
      // 刷新第一页时，后面已经翻出来的不动
      if (before > 0 || !loaded) hasMore = page.hasMore && (before == 0 || merged.length > sessions.length);
      sessions = merged;
      loaded = true;
      failure = null;
    } catch (error) {
      // 列表已经有了，后台刷新失败就不打扰
      if (sessions.isEmpty || before > 0) failure = error;
    }
    loading = false;
    changed();
  }

  /// 点开以后本机先当成看过了。
  void opened(MessageSession session) => _replace(session.copyWith(unread: 0));

  Future<void> pin(MessageSession session) => _toggle(
    session,
    session.copyWith(pinned: !session.pinned),
    () => client.pinMessageSession(session, pinned: !session.pinned),
  );

  Future<void> mute(MessageSession session) => _toggle(
    session,
    session.copyWith(muted: !session.muted),
    () => client.muteMessageSession(session, muted: !session.muted),
  );

  /// 先改界面，失败改回去再抛出。
  Future<void> _toggle(MessageSession old, MessageSession next, Future<void> Function() action) async {
    _replace(next);
    try {
      await action();
    } catch (_) {
      _replace(old);
      rethrow;
    }
  }

  void _replace(MessageSession session) {
    if (!sessions.any((item) => item.id == session.id)) return;
    sessions = arrange([session], sessions);
    changed();
  }

  /// 新的盖过旧的；置顶在前，其余按时间。
  static List<MessageSession> arrange(List<MessageSession> fresh, List<MessageSession> old) {
    final known = <(int, int)>{};
    return [
      for (final session in [...fresh, ...old])
        if (known.add(session.id)) session,
    ]..sort((a, b) => a.pinned != b.pinned ? (a.pinned ? -1 : 1) : b.time.compareTo(a.time));
  }
}

/// 和一个人的聊天。离开页面就没了，不留在本机。
class ChatState extends _Notifier {
  ChatState(this.client, this.session);

  final BiliClient client;
  MessageSession session;
  List<ChatMessage> messages = const [];
  Map<String, String> emotes = const {};
  bool loading = false;
  bool loaded = false;
  bool hasMore = false;
  bool sending = false;
  Object? failure;
  int _minSeq = 0;
  int _readSeq = 0;

  void _merge(MessagePage page) {
    messages = mergeMessages(messages, page.items);
    if (page.emotes.isNotEmpty) emotes = {...emotes, ...page.emotes};
  }

  Future<void> open() async {
    if (loading) return;
    loading = true;
    failure = null;
    changed();
    try {
      if (session.name.isEmpty) session = await client.messageSession(session.peer);
      final page = await client.messages(session);
      _merge(page);
      _minSeq = page.minSeq;
      hasMore = page.hasMore;
      loaded = true;
    } catch (error) {
      failure = error;
    }
    loading = false;
    changed();
    if (loaded) await _markRead();
  }

  Future<void> loadOlder() async {
    if (loading || !hasMore || _minSeq <= 0) return;
    loading = true;
    failure = null;
    changed();
    try {
      final page = await client.messages(session, before: _minSeq);
      _merge(page);
      // 序号没往前走就当到头了，免得空转
      hasMore = page.hasMore && page.minSeq > 0 && page.minSeq < _minSeq;
      if (page.minSeq > 0) _minSeq = page.minSeq;
    } catch (error) {
      failure = error;
    }
    loading = false;
    changed();
  }

  int get _newest => messages.fold(0, (seq, message) => message.seq > seq ? message.seq : seq);

  /// 看有没有新消息；失败不打扰，下次再看。
  Future<void> poll() async {
    if (!loaded || loading || gone) return;
    try {
      final page = await client.messages(session, after: _newest);
      if (page.items.isEmpty) return;
      _merge(page);
      changed();
      await _markRead();
    } catch (_) {}
  }

  Future<void> _markRead() async {
    final newest = _newest;
    if (newest <= _readSeq || gone) return;
    _readSeq = newest;
    try {
      await client.markMessagesRead(session, newest);
    } catch (_) {
      // 标记不成功只是别的设备上还显示未读
    }
  }

  Future<void> sendText(String text) {
    if (utf8.encode(text).length > messageMaxBytes) throw BiliException(tr('消息太长了，删掉一些再发'));
    return _send(() async => OutgoingText(text));
  }

  Future<void> sendPicture(XFile file) => _send(() async {
    final bytes = await readPicture(file);
    return OutgoingPicture(await client.uploadPicture(bytes, purpose: 'im'), pictureKind(bytes)?.name ?? 'jpeg');
  });

  Future<void> _send(Future<OutgoingMessage> Function() build) async {
    if (sending) return;
    sending = true;
    changed();
    try {
      await client.sendMessage(session.peer, await build());
    } finally {
      sending = false;
      changed();
    }
    // 发出去的消息由服务器排序号，取一次就有了；没取到时下一轮也会来
    await poll();
  }

  bool canRecall(ChatMessage message, {DateTime? now}) =>
      message.sender == client.session.account.mid &&
      !message.recalled &&
      message.key.isNotEmpty &&
      (now ?? DateTime.now()).millisecondsSinceEpoch ~/ 1000 - message.time < messageRecallSeconds;

  Future<void> recall(ChatMessage message) async {
    await client.sendMessage(session.peer, OutgoingRecall(message.key));
    messages = [for (final item in messages) item.key == message.key ? item.asRecalled : item];
    changed();
  }
}
