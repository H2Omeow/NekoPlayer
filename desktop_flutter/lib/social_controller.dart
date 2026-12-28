import './i18n/tr.dart';
import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../data/account_store.dart';
import '../data/cloud_library.dart';
import '../data/site_client.dart';
import '../data/social_events.dart';
import '../data/social_repository.dart';
import '../domain/library.dart';
import '../domain/online_music.dart';
import '../domain/social.dart';
import '../domain/social_listening.dart';
import '../player_controller.dart';
import '../playlist_publisher.dart';
import '../social_community.dart';

/// 社区请求失败时给用户看的原因。
String socialFailure(Object error) =>
    error is MusicSearchException ? error.message : tr('操作未完成，请稍后重试。');

/// 社区：私信、动态、关注关系和隐私设置。
///
/// 用户自己点的操作失败了，用 [onSnack] 说一声；列表读不出来，原因留在列表的位置上；
/// 后台定时刷新失败不出声。
class SocialController extends ChangeNotifier {
  SocialController({
    required AccountStore accounts,
    required SiteClient client,
    required PlayerController player,
    SocialEventSource? events,
    PublishedStore? published,
    this.onSnack,
    this.onNotify,
    this.onOpenComments,
  }) : repository = SocialRepository(client: client, accounts: accounts),
       _accounts = accounts,
       _player = player {
    _events = SocialEvents(source: events, onEvent: _onEvent, onConnection: _onConnection);
    playlists = PlaylistPublisher(
      repository: repository,
      player: player,
      store: published ?? PreferencesPublishedStore(SharedPreferencesAsync()),
    );
  }

  final AccountStore _accounts;
  final PlayerController _player;
  final SocialRepository repository;
  final void Function(String message)? onSnack;
  final void Function(String title, String body, String uri)? onNotify;

  /// 打开一首歌的评论，由外壳负责。
  final void Function(OnlineSong song)? onOpenComments;
  late final SocialEvents _events;

  /// 点赞、回复、发动态、通知、发现和举报。
  late final community = SocialCommunity(this);

  /// 自己公开的歌单。
  late final PlaylistPublisher playlists;

  List<SocialConversation> conversations = const [];
  bool conversationsLoaded = false;
  String? conversationsError;
  int unread = 0;

  List<SocialFeedItem> feed = const [];
  bool loadingFeed = false;
  String? feedError;

  /// 往下还有没有更早的。
  bool feedMore = false;
  bool loadingMoreFeed = false;
  String? feedMoreError;

  /// 关注的人里正在听歌的。
  List<SocialListening> listening = const [];

  List<SocialProfile> searchResults = const [];
  bool searching = false;

  /// 没有搜索结果时要说的话。
  String? searchNote;

  SocialConversation? active;
  List<SocialMessage> messages = const [];
  bool loadingMessages = false;
  String? chatError;

  /// 自己的隐私设置；读到之前是 null，不能拿默认值充数。
  SocialPreferences? preferences;
  String? preferencesError;
  bool savingPreferences = false;

  /// 自己戴着的头像框，没戴是空；[frames] 是已经有的，一个也没有时不显示选择。
  String frame = '';
  List<String> frames = const [];

  /// 刚送到、还没告诉用户的头像框。
  String? newFrame;
  bool savingFrame = false;

  Set<String> online = <String>{};

  /// 实时推送连着没有。
  bool get live => _events.connected;

  /// 社区入口上的数字：没读的私信和没看的通知。
  int get badge => unread + community.unread;

  /// 登录着的人，没登录是空。
  String get userId => _started ? _userId : '';

  bool _started = false;
  bool _disposed = false;
  String _userId = '';
  int _generation = 0;
  int _listRequest = 0;
  int _chatRequest = 0;
  int _searchRequest = 0;
  int _readSeq = 0;
  bool _pageVisible = false;

  /// 已知的关注关系：同一个人会出现在好几个列表里，在哪里关注都一起变。
  final _follows = <String, bool>{};

  /// 没发出去的私信（内容 → 编号）。原样再发时用同一个编号，上次其实送到了也不会变成两条。
  final _unsent = <String, String>{};

  Timer? _poll;
  final _listeningReporter = SocialListeningReporter();
  Timer? _listeningTimer;

  /// [userId] 是登录的人；换了人就从头来。
  void start([String userId = '']) {
    if (_disposed || _accounts.siteToken.isEmpty) return;
    if (_started && userId == _userId) return;
    stop();
    _started = true;
    _userId = userId;
    _generation += 1;
    unawaited(refreshConversations());
    var ticks = 0;
    _poll = Timer.periodic(const Duration(seconds: 10), (_) {
      // 推送连着的时候，一分钟对一次就够了
      if (live && ++ticks % 6 != 0) return;
      unawaited(refreshConversations());
      unawaited(_loadNewMessages());
      unawaited(community.refreshUnread());
    });
    _events.start(() => _accounts.siteToken);
    unawaited(playlists.start(userId).catchError((Object _) {}));
    unawaited(_loadFrames());
    community.start();
    _player.addListener(_tickListening);
    _player.engine.status.addListener(_tickListening);
    _listeningTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _tickListening(),
    );
    _tickListening();
    changed();
  }

  void stop() {
    if (!_started) return;
    _started = false;
    _generation += 1;
    _chatRequest += 1;
    _searchRequest += 1;
    _poll?.cancel();
    _poll = null;
    _listeningTimer?.cancel();
    _listeningTimer = null;
    _player.removeListener(_tickListening);
    _player.engine.status.removeListener(_tickListening);
    _listeningReporter.reset();
    _events.stop();
    playlists.stop();
    conversations = const [];
    conversationsLoaded = false;
    conversationsError = null;
    unread = 0;
    feed = const [];
    feedError = null;
    feedMore = false;
    loadingMoreFeed = false;
    feedMoreError = null;
    listening = const [];
    searchResults = const [];
    searching = false;
    searchNote = null;
    active = null;
    messages = const [];
    loadingMessages = false;
    chatError = null;
    preferences = null;
    preferencesError = null;
    frame = '';
    frames = const [];
    newFrame = null;
    online = <String>{};
    _follows.clear();
    _unsent.clear();
    community.reset();
    changed();
  }

  /// 告诉社区正在听什么；什么时候该说由 [SocialListeningReporter] 决定。
  void _tickListening() {
    if (!_started || _disposed) return;
    final track = _player.current;
    final online = track?.online != null;
    final action = _listeningReporter.update(
      DateTime.now(),
      online ? track!.path : null,
      online && _player.playing && !_player.engine.loading,
    );
    if (action == 'report') {
      final position = _player.position;
      final duration = _player.duration;
      unawaited(
        repository
            .reportListening(
              CloudLibrary.encodeSong(track!),
              platformLabel(track),
              position,
              duration,
            )
            .catchError((Object _) => _listeningReporter.reset()),
      );
    } else if (action == 'stop') {
      unawaited(repository.stopListening().catchError((Object _) {}));
    }
  }

  /// 收藏、取消收藏在线歌曲后调用；别人能不能在动态里看到，按你的公开设置。
  void recordFavorite(Track track, bool favorite) {
    if (!_started || track.online == null) return;
    unawaited(
      repository
          .recordActivity(
            'favorite',
            CloudLibrary.encodeSong(track),
            platformLabel(track),
            removed: !favorite,
          )
          .catchError((Object _) {}),
    );
  }

  /// 发了本站评论后调用。
  void recordComment(Track track, String commentId) {
    if (!_started || track.online == null || commentId.isEmpty) return;
    unawaited(
      repository
          .recordActivity(
            'comment',
            CloudLibrary.encodeSong(track),
            platformLabel(track),
            ref: commentId,
          )
          .catchError((Object _) {}),
    );
  }

  /// 做一次请求，失败时返回 null 并把原因交给 [onError]。
  /// 等的时候退出了登录或换了人，结果和原因都不要了。
  Future<T?> ask<T>(Future<T> Function() work, {void Function(String reason)? onError}) async {
    final generation = _generation;
    try {
      final result = await work();
      return generation == _generation && !_disposed ? result : null;
    } catch (error) {
      if (generation == _generation && !_disposed) onError?.call(socialFailure(error));
      return null;
    }
  }

  /// 用户点出来的操作：成了返回真，没成就告诉用户为什么。
  Future<bool> act(Future<void> Function() work) async =>
      await ask(() async {
        await work();
        return true;
      }, onError: onSnack) ??
      false;

  void _setConversations(List<SocialConversation> next) {
    conversations = next;
    unread = next.fold(0, (sum, item) => sum + item.unread);
    active = next.where((item) => item.id == active?.id).firstOrNull ?? active;
  }

  Future<void> refreshConversations() async {
    if (!_started) return;
    final request = ++_listRequest;
    final result = await ask(
      repository.conversations,
      onError: (reason) {
        conversationsError = reason;
        changed();
      },
    );
    // 等的时候推送来了新消息：那边更新，这份旧的不要了
    if (result == null || request != _listRequest) return;
    conversationsLoaded = true;
    conversationsError = null;
    _setConversations(result);
    changed();
    final present = await ask(
      () => repository.presence(result.map((item) => item.peerId).toList()),
    );
    if (present == null) return;
    online = present;
    changed();
  }

  /// 聊天正摆在用户眼前，这时收到的消息才算看过了。
  bool get _watching => active != null && _pageVisible;

  /// 社区页面是不是看得见（没被别的页面盖住，窗口也没收起来），由页面自己报告。
  set pageVisible(bool value) {
    if (_pageVisible == value) return;
    _pageVisible = value;
    if (value) unawaited(_loadNewMessages());
  }

  Future<void> openChat(String peerId, {SocialConversation? conversation}) async {
    if (peerId.isEmpty && conversation == null) return;
    final request = ++_chatRequest;
    final known = conversation ?? conversations.where((item) => item.peerId == peerId).firstOrNull;
    active = known;
    messages = const [];
    chatError = null;
    loadingMessages = true;
    _readSeq = 0;
    changed();
    String? failure;
    final opened = await ask(() async {
      final target = known ?? await repository.openConversation(peerId);
      return (target, await repository.messages(target.id));
    }, onError: (reason) => failure = reason);
    // 等的时候又打开了别的聊天，或者已经返回了
    if (_disposed || request != _chatRequest) return;
    loadingMessages = false;
    if (opened == null) {
      if (known != null) {
        chatError = failure;
      } else if (failure != null) {
        onSnack?.call(failure!);
      }
      changed();
      return;
    }
    active = opened.$1;
    _mergeMessages(opened.$2);
    changed();
    await _markRead();
  }

  void closeChat() {
    _chatRequest += 1;
    active = null;
    messages = const [];
    chatError = null;
    loadingMessages = false;
    changed();
  }

  /// 补上打开的聊天里还没有的消息。[all] 为真时重新取最近一页，用来填断线期间的空缺。
  Future<void> _loadNewMessages({bool all = false}) async {
    final current = active;
    if (current == null || loadingMessages) return;
    final after = all || messages.isEmpty ? 0 : messages.last.seq;
    final rows = await ask(() => repository.messages(current.id, afterSeq: after));
    if (rows == null || active?.id != current.id) return;
    if (rows.isNotEmpty || chatError != null) {
      chatError = null;
      _mergeMessages(rows);
      changed();
    }
    await _markRead();
  }

  void _mergeMessages(List<SocialMessage> rows) {
    final known = {for (final message in messages) message.id: message};
    for (final message in rows) {
      known[message.id] = message;
    }
    messages = known.values.toList()..sort((a, b) => a.seq.compareTo(b.seq));
  }

  Future<void> _markRead() async {
    final current = active;
    if (current == null || messages.isEmpty || !_watching) return;
    final seq = messages.last.seq;
    if (seq <= _readSeq) return;
    _readSeq = seq;
    final remaining = await ask(
      () => repository.markRead(current.id, seq),
      onError: (_) {
        if (_readSeq == seq) _readSeq = 0;
      },
    );
    if (remaining == null) return;
    _setConversations([
      for (final item in conversations) item.id == current.id ? item.withUnread(remaining) : item,
    ]);
    changed();
  }

  /// [replyTo] 是引用的那条消息。
  Future<bool> sendText(String text, {String replyTo = ''}) async {
    final body = text.trim();
    if (body.isEmpty) return false;
    return _send(
      '$replyTo\n$body',
      (to, clientId) =>
          repository.sendMessage(to: to, kind: 'text', text: body, replyTo: replyTo, clientId: clientId),
    );
  }

  /// 发传好的图片，[text] 是附言。
  Future<bool> sendImages(List<String> images, {String text = '', String replyTo = ''}) {
    final body = text.trim();
    return _send(
      'images\n$images\n$replyTo\n$body',
      (to, clientId) => repository.sendMessage(
        to: to,
        kind: 'images',
        text: body,
        images: images,
        replyTo: replyTo,
        clientId: clientId,
      ),
    );
  }

  Future<bool> sendPlaylist(LocalPlaylist playlist, {String replyTo = ''}) {
    final content = playlists.contentOf(playlist);
    return _send(
      'playlist\n${jsonEncode(content)}\n$replyTo',
      (to, clientId) => repository.sendMessage(
        to: to,
        kind: 'playlist',
        playlist: content,
        replyTo: replyTo,
        clientId: clientId,
      ),
    );
  }

  Future<bool> sendSong(Track track) async {
    if (track.online == null) return false;
    return _send(
      track.path,
      (to, clientId) => repository.sendMessage(
        to: to,
        kind: 'song',
        song: CloudLibrary.encodeSong(track),
        platform: platformLabel(track),
        clientId: clientId,
      ),
    );
  }

  Future<bool> _send(
    String content,
    Future<SocialMessage> Function(String to, String clientId) send,
  ) async {
    final current = active;
    if (current == null) return false;
    final key = '${current.peerId}\n$content';
    final clientId = _unsent.remove(key) ?? newClientId();
    final done = await act(() async {
      final sent = await send(current.peerId, clientId);
      // 发送途中可能已经换到别的聊天
      if (active?.id == current.id) _mergeMessages([sent]);
    });
    if (!done) {
      _unsent[key] = clientId;
      return false;
    }
    changed();
    unawaited(refreshConversations());
    return true;
  }

  Future<void> deleteMessage(SocialMessage message) async {
    if (!message.owned) return;
    if (await act(() => repository.deleteMessage(message.id))) _withdraw(message.id);
  }

  void _withdraw(String id) {
    messages = [
      for (final item in messages)
        item.id == id
            ? item.withdrawn
            : item.quote?.id == id
            ? item.withQuoteDeleted
            : item,
    ];
    changed();
    unawaited(refreshConversations());
  }

  Future<void> loadFeed() async {
    if (loadingFeed) return;
    loadingFeed = true;
    feedError = null;
    changed();
    // 正在听是锦上添花，取不到不影响动态
    final friends = ask(repository.friendsListening);
    final result = await ask(repository.feed, onError: (reason) => feedError = reason);
    listening = await friends ?? listening;
    if (result != null) {
      feed = result;
      feedMore = result.isNotEmpty;
      feedMoreError = null;
      community.learn(result);
    }
    loadingFeed = false;
    if (feedError != null && feed.isNotEmpty) onSnack?.call(feedError!);
    changed();
  }

  /// 接着往前读一页动态。
  Future<void> loadMoreFeed() async {
    if (loadingFeed || loadingMoreFeed || !feedMore || feed.isEmpty) return;
    final last = feed.last;
    loadingMoreFeed = true;
    feedMoreError = null;
    changed();
    final rows = await ask(
      () => repository.feed(before: last.createdAt),
      onError: (reason) => feedMoreError = reason,
    );
    loadingMoreFeed = false;
    // 等的时候刷新过，这一页接不上了
    if (rows != null && identical(feed.lastOrNull, last)) {
      final known = {for (final item in feed) item.id};
      final older = rows.where((item) => known.add(item.id)).toList();
      // 旧服务器不认识 before，每次都给最新的一页，没有新东西就是到底了
      feedMore = older.isNotEmpty;
      feed = [...feed, ...older];
      community.learn(older);
    }
    changed();
  }

  /// 刚发出去的动态，直接放到最上面。
  void addToFeed(SocialFeedItem item) {
    feed = [item, ...feed.where((other) => other.id != item.id)];
    changed();
  }

  /// 一起听：放对方正在听的歌，从对方现在的进度开始。
  Future<void> listenTogether(SocialListening entry) async {
    final track = entry.track;
    if (track == null) return;
    var position = entry.positionAt(DateTime.now().millisecondsSinceEpoch);
    // 对方这首快放完了，跳到末尾等于没放，不如从头听
    if (entry.durationMs > 0 && position.inMilliseconds > entry.durationMs - 3000) position = Duration.zero;
    await _player.playFrom([track], 0, position);
    if (_player.current?.path != track.path || _player.error != null) return;
    onSnack?.call(
      tr('正在和 {name} 一起听', {'name': entry.user?.displayName ?? tr('好友')}),
    );
  }

  Future<void> playTrack(Track track, {SocialProgress? progress}) =>
      _player.playFrom([track], 0, progress?.position ?? Duration.zero);

  /// 从 [index] 开始放一串歌；不给就从头放，放不了的跳过。
  Future<void> playAll(List<Track> tracks, [int? index]) =>
      _player.play(tracks, index ?? 0, skip: index == null);

  /// 把别人公开的歌单存一份到自己的歌单里，以后和原来的互不影响。
  void keepPlaylist(SocialPlaylist playlist) {
    _player.createPlaylist(playlist.name, songs: playlist.tracks);
    onSnack?.call(tr('已存到我的歌单'));
  }

  /// 从自己的公开歌单页取消公开。
  Future<bool> unpublish(SocialPlaylist playlist) async {
    final done = await act(() => playlists.unpublish(playlist.localId));
    if (done) onSnack?.call(tr('已取消公开'));
    return done;
  }

  Future<void> search(String query) async {
    final clean = query.trim();
    final request = ++_searchRequest;
    searchResults = const [];
    searching = clean.length >= 2;
    searchNote = searching ? null : tr('至少输入 2 个字符。');
    changed();
    if (!searching) return;
    String? failure;
    final result = await ask(() => repository.search(clean), onError: (reason) => failure = reason);
    if (_disposed || request != _searchRequest) return;
    searching = false;
    searchResults = result ?? const [];
    searchNote = failure ?? (searchResults.isEmpty ? tr('没有找到用户') : null);
    learnFollows(searchResults);
    changed();
  }

  /// 搜索框清空了，回到发现页。
  void clearSearch() {
    _searchRequest += 1;
    searchResults = const [];
    searching = false;
    searchNote = null;
    changed();
  }

  /// 刚从服务器拿到的关注关系最准，各处都照它显示。
  void learnFollows(Iterable<SocialProfile> people) {
    for (final person in people) {
      _follows[person.id] = person.isFollowing;
    }
  }

  bool isFollowing(SocialProfile person) => _follows[person.id] ?? person.isFollowing;

  Future<SocialProfile> loadProfile(String id) async {
    final result = await repository.profile(id);
    learnFollows([result]);
    community
      ..learn(result.posts)
      ..learn(result.activities);
    return result;
  }

  /// [id] 的粉丝或关注的人，从第 [offset] 个开始的一页。
  Future<({List<SocialProfile> users, bool more})> loadPeople(
    String id, {
    required bool followers,
    int offset = 0,
  }) async {
    final result = await repository.people(id, followers: followers, offset: offset);
    learnFollows(result.users);
    return result;
  }

  Future<void> toggleFollow(SocialProfile target) async {
    final done = await act(() async {
      _follows[target.id] = await repository.follow(target.id, !isFollowing(target));
    });
    if (!done) return;
    onSnack?.call(isFollowing(target) ? tr('已关注') : tr('已取消关注'));
    changed();
  }

  Future<void> toggleBlock(SocialProfile target) async {
    final blocked = !target.blockedByMe;
    if (!await act(() => repository.block(target.id, blocked))) return;
    // 拉黑会同时解除双方的关注
    _follows[target.id] = false;
    onSnack?.call(blocked ? tr('已拉黑') : tr('已取消拉黑'));
    changed();
  }

  /// 启动时问一次：节日里登录过就会送头像框。
  Future<void> _loadFrames() async {
    final result = await _askPreferences();
    if (result != null) changed();
  }

  Future<SocialPreferences?> _askPreferences({void Function(String reason)? onError}) async {
    String? fresh;
    final result = await ask(
      () => repository.preferences(onFrame: (frame) => fresh = frame),
      onError: onError,
    );
    if (result == null) return null;
    _keepFrames(result);
    newFrame = fresh ?? newFrame;
    return result;
  }

  void _keepFrames(SocialPreferences value) {
    frame = value.frame;
    frames = value.frames;
  }

  /// 换一个头像框，空的是摘下。
  Future<void> wearFrame(String name) async {
    if (savingFrame || name == frame) return;
    savingFrame = true;
    changed();
    final done = await act(() async => _keepFrames(await repository.savePreference('frame', name)));
    savingFrame = false;
    if (done) onSnack?.call(name.isEmpty ? tr('头像框已摘下') : tr('头像框已戴上'));
    changed();
  }

  Future<void> loadPreferences() async {
    preferencesError = null;
    final result = await _askPreferences(onError: (reason) => preferencesError = reason);
    if (result != null) preferences = result;
    changed();
  }

  /// 改一项隐私设置：[key] 是 `dmPolicy`、`discoverable` 或 [socialScopes] 里的一类。
  Future<void> setPreference(String key, Object value) async {
    if (savingPreferences) return;
    savingPreferences = true;
    changed();
    final done = await act(() async {
      preferences = await repository.savePreference(key, value);
    });
    savingPreferences = false;
    if (done) onSnack?.call(tr('隐私设置已保存'));
    changed();
  }

  /// 生成分享链接，不成功就抛出原因（分享窗口自己显示）。
  Future<SocialShare> createShare(
    Track track, {
    required String message,
    required ShareOptions options,
    required String lyric,
    SocialProgress? progress,
  }) => repository.createShare(
    song: CloudLibrary.encodeSong(track),
    platform: platformLabel(track),
    message: message,
    options: options,
    lyric: options.lyric ? lyric : '',
    progress: options.progress ? progress : null,
  );

  Future<void> openShareToken(String token) => act(() async {
    final result = await repository.share(token);
    if (result.revoked) throw MusicSearchException(tr('分享已失效。'));
    final track = result.track;
    if (track == null) throw MusicSearchException(tr('分享中的歌曲无法在当前版本播放。'));
    await playTrack(track, progress: result.progress);
  });

  /// 有的系统时钟走得粗，同一刻发的两条靠它区分。
  int _serial = 0;

  String newClientId() =>
      '${DateTime.now().microsecondsSinceEpoch}-${_player.hashCode}-$_generation-${_serial++}';

  void _onConnection(bool connected) {
    if (_disposed || !_started) return;
    changed();
    if (!connected) return;
    // 断线期间错过的都补上
    unawaited(refreshConversations());
    unawaited(_loadNewMessages(all: true));
    unawaited(community.refreshUnread());
    if (playlists.published == null) unawaited(playlists.reload().catchError((Object _) {}));
  }

  void _onEvent(String event, String data) {
    if (_disposed || !_started) return;
    final Object? body;
    try {
      body = jsonDecode(data);
    } on FormatException {
      return;
    }
    if (body is! Map<String, dynamic>) return;
    switch (event) {
      case 'follow':
        if (!community.supported) onSnack?.call(tr('有新粉丝关注了你'));
      case 'notice':
        community.onNotice(body);
      case 'message':
        _onMessage(body);
      case 'messageDeleted':
        _withdraw(body['messageId']?.toString() ?? '');
    }
  }

  void _onMessage(Map<String, dynamic> body) {
    if (body['message'] is! Map<String, dynamic>) return;
    final message = SocialMessage.fromJson(body['message'] as Map<String, dynamic>);
    if (body['conversation'] case final Map<String, dynamic> row) {
      final updated = SocialConversation.fromJson(row);
      _listRequest += 1;
      _setConversations([updated, ...conversations.where((item) => item.id != updated.id)]);
    } else {
      unawaited(refreshConversations());
    }
    final open = active?.id == message.conversationId;
    if (open) _mergeMessages([message]);
    changed();
    if (message.owned) return;
    if (open && _watching) {
      unawaited(_markRead());
      return;
    }
    final sender = message.sender?.displayName ?? tr('新消息');
    final text = message.preview;
    onSnack?.call('$sender：$text');
    onNotify?.call(
      sender,
      text.isEmpty ? tr('发来一条消息') : text,
      'nekoplayer://chat?peer=${Uri.encodeComponent(body['peerId']?.toString() ?? message.senderId)}',
    );
  }

  /// 告诉界面有变化。
  void changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    playlists.dispose();
    super.dispose();
  }
}

String platformLabel(Track track) {
  final provider = track.online?.provider;
  if (provider == null) return tr('音乐');
  return provider.label;
}
