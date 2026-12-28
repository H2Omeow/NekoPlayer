import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/cloud_library.dart';
import 'data/social_community_repository.dart';
import 'data/social_repository.dart';
import 'domain/library.dart';
import 'domain/social.dart';
import 'domain/social_community.dart';
import 'i18n/tr.dart';
import 'social_controller.dart';
import 'social_pictures.dart';

/// 还没发出去的动态。关掉窗口也留着，下次打开接着写。
class PostDraft {
  PostDraft(Future<SocialImage> Function(Uint8List jpeg) upload) : pictures = PictureUploads(upload);

  final PictureUploads pictures;
  String text = '';
  Track? song;

  /// 没选过时是 null，用上次发动态选的。
  String? audience;

  /// 上次交上去的内容和编号。原样再交时用同一个编号，上次其实发成了也不会变成两条。
  String _sent = '';
  String _clientId = '';

  bool get isEmpty => text.trim().isEmpty && song == null && pictures.isEmpty;
}

/// 社区的互动：点赞、回复、发动态、通知、发现和举报。改变时由 [SocialController] 一起通知。
class SocialCommunity {
  SocialCommunity(this._social);

  static const _audienceKey = 'nekoplayer.flutter.post-audience.v1';

  final SocialController _social;
  SocialRepository get _repository => _social.repository;

  // ---------- 点赞和数目 ----------

  /// 已知的点赞数和回复数：同一条会出现在动态、主页和详情里，在哪里点都一起变。
  final _marks = <String, ItemMarks>{};
  final _liking = <String>{};
  final _removed = <String>{};

  ItemMarks marksOf(SocialFeedItem item) =>
      _marks[item.id] ?? (likes: item.likes, replies: item.replies, liked: item.liked);

  /// 在哪里删掉的都不再显示。
  bool isRemoved(String id) => _removed.contains(id);

  /// 刚从服务器拿到的数目最准；正在点赞的那条等它自己的结果。
  void learn(Iterable<SocialFeedItem> items) {
    for (final item in items) {
      if (item.reactable && !_liking.contains(item.id)) {
        _marks[item.id] = (likes: item.likes, replies: item.replies, liked: item.liked);
      }
    }
  }

  /// 点赞或取消。先变过来，没成再变回去。
  Future<void> toggleLike(SocialFeedItem item) async {
    if (!_liking.add(item.id)) return;
    final before = marksOf(item);
    final liked = !before.liked;
    _marks[item.id] = (
      likes: (before.likes + (liked ? 1 : -1)).clamp(0, 1 << 40),
      replies: before.replies,
      liked: liked,
    );
    _social.changed();
    ItemMarks? after;
    final done = await _social.act(() async => after = await _repository.like(item.id, liked));
    // 等的时候换了账号，标记已经清空了
    if (!_liking.remove(item.id)) return;
    _marks[item.id] = done ? after! : before;
    _social.changed();
  }

  void _countReply(String id, int change) {
    final marks = _marks[id];
    if (marks == null) return;
    _marks[id] = (likes: marks.likes, replies: (marks.replies + change).clamp(0, 1 << 40), liked: marks.liked);
  }

  // ---------- 动态和回复 ----------

  Future<SocialFeedItem> loadItem(String id) async {
    final result = await _repository.item(id);
    learn([result]);
    return result;
  }

  /// 没发出去的回复（内容 → 编号），重发时用同一个编号。
  final _unsent = <String, String>{};

  Future<SocialReply?> reply(String id, String text, {SocialReply? to}) async {
    final key = '$id\n${to?.id}\n$text';
    final clientId = _unsent[key] ??= _social.newClientId();
    SocialReply? result;
    final done = await _social.act(() async {
      result = await _repository.reply(id, text, replyTo: to?.id ?? '', clientId: clientId);
    });
    if (!done) return null;
    _unsent.remove(key);
    _countReply(id, 1);
    _social.changed();
    return result;
  }

  Future<bool> deleteReply(String itemId, SocialReply reply) async {
    if (!await _social.act(() => _repository.deleteReply(reply.id))) return false;
    _countReply(itemId, -1);
    _social.onSnack?.call(tr('回复已删除'));
    _social.changed();
    return true;
  }

  Future<bool> deletePost(SocialFeedItem item) async {
    if (!await _social.act(() => _repository.deletePost(item.id))) return false;
    _removed.add(item.id);
    _social.onSnack?.call(tr('动态已删除'));
    _social.changed();
    return true;
  }

  // ---------- 发动态 ----------

  late PostDraft draft = _newDraft();
  String _lastAudience = postAudiences.first;

  PostDraft _newDraft() => PostDraft(_repository.uploadImage);

  /// 草稿现在会给谁看。
  String get audience => draft.audience ?? _lastAudience;

  /// 发出草稿。成了返回 null，没成返回原因，草稿还在。
  Future<String?> publish() async {
    final draft = this.draft;
    final song = draft.song;
    final chosen = audience;
    final post = <String, dynamic>{
      'text': draft.text.trim(),
      'images': draft.pictures.keys,
      if (song != null) 'song': CloudLibrary.encodeSong(song),
      if (song != null) 'platform': platformLabel(song),
      'audience': chosen,
    };
    final content = jsonEncode(post);
    if (draft._sent != content) {
      draft._sent = content;
      draft._clientId = _social.newClientId();
    }
    String? failure;
    final item = await _social.ask(
      () => _repository.createPost({...post, 'clientId': draft._clientId}),
      onError: (reason) => failure = reason,
    );
    if (item == null) return failure ?? tr('操作未完成，请稍后重试。');
    if (identical(this.draft, draft)) this.draft = _newDraft();
    learn([item]);
    _lastAudience = chosen;
    unawaited(_saveAudience(chosen));
    _social.addToFeed(item);
    _social.onSnack?.call(tr('动态已发布'));
    return null;
  }

  Future<void> _loadAudience() async {
    try {
      final saved = await SharedPreferencesAsync().getString(_audienceKey);
      if (postAudiences.contains(saved)) _lastAudience = saved!;
    } catch (_) {
      // 读不出来就从「所有人」选起
    }
  }

  static Future<void> _saveAudience(String value) async {
    try {
      await SharedPreferencesAsync().setString(_audienceKey, value);
    } catch (_) {
      // 存不下来只是下次要重选
    }
  }

  // ---------- 通知 ----------

  List<CommunityNotice> notices = const [];
  bool noticesLoaded = false;
  bool loadingNotices = false;
  bool moreNotices = false;
  String? noticesError;
  int unread = 0;

  /// 服务器有没有通知中心。有的话新粉丝也从那里来，旧的「有新粉丝」推送就不用再说一遍。
  bool supported = false;
  int _noticeCursor = 0;
  int _readUpTo = 0;
  int _pushes = 0;
  bool _watching = false;

  /// 通知列表是不是摆在用户眼前，由列表自己报告。这时来的通知直接算看过。
  set watching(bool value) {
    if (_watching == value) return;
    _watching = value;
    if (value) unawaited(_markRead());
  }

  Future<void> refreshUnread() async {
    final pushes = _pushes;
    final count = await _social.ask(_repository.unreadNotices);
    // 等的时候推送来了新的：那边更新
    if (count == null || pushes != _pushes) return;
    supported = true;
    if (unread == count) return;
    unread = count;
    _social.changed();
  }

  /// 读最新的一页；[more] 为真时接着往前读。
  Future<void> loadNotices({bool more = false}) async {
    if (loadingNotices || (more && !moreNotices)) return;
    loadingNotices = true;
    noticesError = null;
    _social.changed();
    final pushes = _pushes;
    String? failure;
    final page = await _social.ask(
      () => _repository.notices(before: more ? _noticeCursor : 0),
      onError: (reason) => failure = reason,
    );
    loadingNotices = false;
    noticesError = failure;
    if (page != null) {
      supported = true;
      noticesLoaded = true;
      final newest = page.notices.firstOrNull?.id ?? 0;
      // 重读时，等的那会儿推送来的比这一页还新，要留着
      final kept = more ? notices : notices.where((notice) => notice.id > newest);
      final known = {for (final notice in kept) notice.id};
      notices = [...kept, ...page.notices.where((notice) => known.add(notice.id))];
      _noticeCursor = page.last;
      moreNotices = page.more;
      if (pushes == _pushes) unread = page.unread;
      unawaited(_markRead());
    }
    _social.changed();
  }

  Future<void> _markRead() async {
    if (!_watching || notices.isEmpty) return;
    final last = notices.first.id;
    if (last <= _readUpTo) return;
    _readUpTo = last;
    final left = await _social.ask(
      () => _repository.readNotices(last),
      onError: (_) {
        if (_readUpTo == last) _readUpTo = 0;
      },
    );
    if (left == null) return;
    unread = left;
    _social.changed();
  }

  /// 推送来的一条。
  void onNotice(Map<String, dynamic> body) {
    supported = true;
    _pushes += 1;
    unread = (body['unread'] as num?)?.toInt() ?? unread + 1;
    final notice = CommunityNotice.parse(body['notice']);
    if (notice != null) {
      notices = [notice, ...notices.where((item) => item.id != notice.id)];
      if (_watching) {
        unawaited(_markRead());
      } else {
        final detail = notice.detail.isNotEmpty ? notice.detail : notice.about?.summary ?? '';
        _social.onSnack?.call([notice.title, if (detail.isNotEmpty) detail].join('：'));
        _social.onNotify?.call(notice.title, detail, 'nekoplayer://notices');
      }
    }
    _social.changed();
  }

  // ---------- 发现 ----------

  SocialDiscovery? discovery;
  bool loadingDiscovery = false;
  String? discoveryError;

  Future<void> discover() async {
    if (loadingDiscovery) return;
    loadingDiscovery = true;
    discoveryError = null;
    _social.changed();
    String? failure;
    final result = await _social.ask(_repository.discover, onError: (reason) => failure = reason);
    loadingDiscovery = false;
    discoveryError = failure;
    if (result != null) {
      discovery = result;
      _social.learnFollows(result.people);
    } else if (failure != null && discovery != null) {
      // 旧的还显示着，只说一声
      _social.onSnack?.call(failure!);
    }
    _social.changed();
  }

  // ---------- 开始和结束 ----------

  void start() {
    unawaited(_loadAudience());
    unawaited(refreshUnread());
  }

  /// 退出登录或换人：上一个人的都不留。
  void reset() {
    _marks.clear();
    _liking.clear();
    _removed.clear();
    _unsent.clear();
    draft = _newDraft();
    notices = const [];
    noticesLoaded = false;
    loadingNotices = false;
    moreNotices = false;
    noticesError = null;
    unread = 0;
    supported = false;
    _noticeCursor = 0;
    _readUpTo = 0;
    discovery = null;
    loadingDiscovery = false;
    discoveryError = null;
  }
}
