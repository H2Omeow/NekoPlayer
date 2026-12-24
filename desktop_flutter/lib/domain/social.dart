import '../i18n/tr.dart';
import '../data/cloud_library.dart';
import '../domain/library.dart';

class SocialProfile {
  const SocialProfile({
    required this.id,
    this.username = '',
    this.nickname = '',
    this.avatar = '',
    this.frame = '',
    this.bio = '',
    this.followers = 0,
    this.following = 0,
    this.isFollowing = false,
    this.followsYou = false,
    this.isSelf = false,
    this.blocked = false,
    this.blockedByMe = false,
    this.listeningHidden = false,
    this.activityHidden = false,
    this.playlistsHidden = false,
    this.listening,
    this.recentSongs = const [],
    this.topSongs = const [],
    this.activities = const [],
    this.playlists = const [],
  });

  factory SocialProfile.fromJson(Map<String, dynamic> json) => SocialProfile(
    id: json['id']?.toString() ?? '',
    username: json['username']?.toString() ?? '',
    nickname: json['nickname']?.toString() ?? '',
    avatar: json['avatar']?.toString() ?? '',
    frame: json['frame']?.toString() ?? '',
    bio: json['bio']?.toString() ?? '',
    followers: (json['followers'] as num?)?.toInt() ?? 0,
    following: (json['following'] as num?)?.toInt() ?? 0,
    isFollowing: json['isFollowing'] == true,
    followsYou: json['followsYou'] == true,
    isSelf: json['isSelf'] == true,
    blocked: json['blocked'] == true,
    // 旧服务器只说有没有拉黑关系，不说是谁拉黑谁
    blockedByMe: (json['blockedByMe'] ?? json['blocked']) == true,
    listeningHidden: json['listeningHidden'] == true,
    activityHidden: json['activityHidden'] == true,
    playlistsHidden: json['playlistsHidden'] == true,
    listening: json['listening'] is Map<String, dynamic>
        ? SocialListening.fromJson(json['listening'] as Map<String, dynamic>)
        : null,
    recentSongs: [for (final row in socialMaps(json['recentSongs'])) SocialPlay.fromJson(row)],
    topSongs: [for (final row in socialMaps(json['topSongs'])) SocialPlay.fromJson(row)],
    activities: [for (final row in socialMaps(json['activities'])) SocialFeedItem.fromJson(row)],
    playlists: [for (final row in socialMaps(json['playlists'])) SocialPlaylist.fromJson(row)],
  );

  final String id;
  final String username;
  final String nickname;
  final String avatar;

  /// 戴着的头像框，没戴是空。
  final String frame;
  final String bio;
  final int followers;
  final int following;
  final bool isFollowing;
  final bool followsYou;
  final bool isSelf;

  /// 双方有一方拉黑了另一方；[blockedByMe] 是我拉黑了对方，这时才能「取消拉黑」。
  final bool blocked;
  final bool blockedByMe;

  /// 对方没有对你公开听歌记录 / 动态 / 歌单。
  final bool listeningHidden;
  final bool activityHidden;
  final bool playlistsHidden;
  final SocialListening? listening;
  final List<SocialPlay> recentSongs;
  final List<SocialPlay> topSongs;
  final List<SocialFeedItem> activities;
  final List<SocialPlaylist> playlists;

  String get displayName => nickname.isNotEmpty
      ? nickname
      : username.isNotEmpty
      ? username
      : tr('用户');

}

/// 一个公开的歌单。列表里只有概况，[songs] 要打开歌单才有。
class SocialPlaylist {
  const SocialPlaylist({
    required this.id,
    this.owner,
    this.localId = '',
    this.name = '',
    this.description = '',
    this.cover = '',
    this.count = 0,
    this.createdAt = 0,
    this.updatedAt = 0,
    this.owned = false,
    this.songs = const [],
  });

  factory SocialPlaylist.fromJson(Map<String, dynamic> json) => SocialPlaylist(
    id: json['id']?.toString() ?? '',
    owner: json['owner'] is Map<String, dynamic>
        ? SocialProfile.fromJson(json['owner'] as Map<String, dynamic>)
        : null,
    localId: json['localId']?.toString() ?? '',
    name: json['name']?.toString() ?? '',
    description: json['description']?.toString() ?? '',
    cover: json['cover']?.toString() ?? '',
    count: (json['count'] as num?)?.toInt() ?? 0,
    createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
    owned: json['owned'] == true,
    songs: socialMaps(json['songs']),
  );

  final String id;
  final SocialProfile? owner;

  /// 自己公开的才有：对应本机的哪个歌单。
  final String localId;
  final String name;
  final String description;
  final String cover;
  final int count;
  final int createdAt;
  final int updatedAt;
  final bool owned;
  final List<Map<String, dynamic>> songs;

  /// 当前版本放得了的歌。
  List<Track> get tracks => songs.map(CloudLibrary.decodeSong).nonNulls.toList();
}

Map<String, dynamic> _songMap(Object? value) => value is Map<String, dynamic> ? value : const {};
Track? _track(Map<String, dynamic> song) => song.isEmpty ? null : CloudLibrary.decodeSong(song);

/// 某人正在听的歌；[positionMs] 是 [updatedAt] 那一刻的进度。
class SocialListening {
  const SocialListening({
    this.user,
    this.song = const {},
    this.platform = '',
    this.positionMs = 0,
    this.durationMs = 0,
    this.updatedAt = 0,
  });

  factory SocialListening.fromJson(Map<String, dynamic> json) => SocialListening(
    user: json['user'] is Map<String, dynamic>
        ? SocialProfile.fromJson(json['user'] as Map<String, dynamic>)
        : null,
    song: _songMap(json['song']),
    platform: json['platform']?.toString() ?? '',
    positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
    durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
    updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
  );

  final SocialProfile? user;
  final Map<String, dynamic> song;
  final String platform;
  final int positionMs;
  final int durationMs;
  final int updatedAt;

  Track? get track => _track(song);

  /// 按报告后过去的时间推算现在放到哪；不知道总长时不推算。
  Duration positionAt(int now) {
    if (durationMs <= 0) return Duration(milliseconds: positionMs);
    final elapsed = (now - updatedAt).clamp(0, 1 << 40);
    return Duration(milliseconds: (positionMs + elapsed).clamp(0, durationMs));
  }
}

class SocialPlay {
  const SocialPlay({this.song = const {}, this.platform = '', this.count = 0, this.lastAt = 0});

  factory SocialPlay.fromJson(Map<String, dynamic> json) => SocialPlay(
    song: _songMap(json['song']),
    platform: json['platform']?.toString() ?? '',
    count: (json['count'] as num?)?.toInt() ?? 0,
    lastAt: (json['lastAt'] as num?)?.toInt() ?? 0,
  );

  final Map<String, dynamic> song;
  final String platform;
  final int count;
  final int lastAt;

  Track? get track => _track(song);
}

/// 动态里的一条：分享（[share]），收藏、评论了一首歌（[song]、[text]），或公开了一个歌单（[playlist]）。
class SocialFeedItem {
  const SocialFeedItem({
    required this.type,
    required this.id,
    this.user,
    this.share,
    this.playlist,
    this.song = const {},
    this.text = '',
    this.createdAt = 0,
  });

  factory SocialFeedItem.fromJson(Map<String, dynamic> json) => SocialFeedItem(
    type: json['type']?.toString() ?? 'share',
    id: json['id']?.toString() ?? '',
    user: json['user'] is Map<String, dynamic>
        ? SocialProfile.fromJson(json['user'] as Map<String, dynamic>)
        : null,
    share: json['share'] is Map<String, dynamic>
        ? SocialShare.fromJson(json['share'] as Map<String, dynamic>)
        : null,
    playlist: json['playlist'] is Map<String, dynamic>
        ? SocialPlaylist.fromJson(json['playlist'] as Map<String, dynamic>)
        : null,
    song: _songMap(json['song']),
    text: json['text']?.toString() ?? '',
    createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
  );

  /// 旧服务器只给分享列表。
  factory SocialFeedItem.ofShare(SocialShare share) => SocialFeedItem(
    type: 'share',
    id: 's${share.token}',
    user: share.sharer,
    share: share,
    song: share.song,
    createdAt: share.createdAt,
  );

  final String type;
  final String id;
  final SocialProfile? user;
  final SocialShare? share;
  final SocialPlaylist? playlist;
  final Map<String, dynamic> song;
  final String text;
  final int createdAt;

  Map<String, dynamic> get anySong => share?.song ?? song;
  Track? get track => share?.track ?? _track(song);
}

/// 能选的公开范围。
const socialVisibilities = ['none', 'mutual', 'followers', 'everyone'];

/// 分别设置公开范围的几类：正在听、听歌记录、收藏动态、评论动态、公开歌单。
const socialScopes = ['listening', 'history', 'favorites', 'comments', 'playlists'];

class SocialProgress {
  const SocialProgress({this.positionMs = 0, this.durationMs = 0});
  factory SocialProgress.fromJson(Map<String, dynamic> json) => SocialProgress(
    positionMs: (json['positionMs'] as num?)?.toInt() ?? 0,
    durationMs: (json['durationMs'] as num?)?.toInt() ?? 0,
  );
  final int positionMs;
  final int durationMs;
  Duration get position => Duration(milliseconds: positionMs);
}

class ShareOptions {
  const ShareOptions({
    this.showSharer = true,
    this.cover = true,
    this.album = false,
    this.lyric = false,
    this.progress = false,
  });
  final bool showSharer;
  final bool cover;
  final bool album;
  final bool lyric;
  final bool progress;

  Map<String, dynamic> toJson() => {
    'showSharer': showSharer,
    'cover': cover,
    'album': album,
    'lyric': lyric,
    'progress': progress,
  };
}

class SocialShare {
        SocialShare({
    required this.token,
    this.url = '',
    this.appUrl = '',
    this.platform = '音乐',
    this.song = const {},
    this.message = '',
    this.lyricSnippet = '',
    this.progress,
    this.sharer,
    this.createdAt = 0,
    this.revoked = false,
    this.owned = false,
  });

  factory SocialShare.fromJson(Map<String, dynamic> json) {
    final song = json['song'];
    return SocialShare(
      token: json['token']?.toString() ?? '',
      url: json['url']?.toString() ?? '',
      appUrl: json['appUrl']?.toString() ?? '',
      platform: json['platform']?.toString() ?? '音乐',
      song: song is Map<String, dynamic> ? song : const {},
      message: json['message']?.toString() ?? '',
      lyricSnippet: json['lyricSnippet']?.toString() ?? '',
      progress: json['progress'] is Map<String, dynamic>
          ? SocialProgress.fromJson(json['progress'] as Map<String, dynamic>)
          : null,
      sharer: json['sharer'] is Map<String, dynamic>
          ? SocialProfile.fromJson(json['sharer'] as Map<String, dynamic>)
          : null,
      createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      revoked: json['revoked'] == true,
      owned: json['owned'] == true,
    );
  }

  final String token;
  final String url;
  final String appUrl;
  final String platform;
  final Map<String, dynamic> song;
  final String message;
  final String lyricSnippet;
  final SocialProgress? progress;
  final SocialProfile? sharer;
  final int createdAt;
  final bool revoked;
  final bool owned;

  Track? get track => song.isEmpty ? null : CloudLibrary.decodeSong(song);
}

class SocialMessage {
  const SocialMessage({
    required this.id,
    required this.conversationId,
    this.seq = 0,
    this.sender,
    this.senderId = '',
    this.kind = 'text',
    this.text = '',
    this.song = const {},
    this.shareToken,
    this.createdAt = 0,
    this.deleted = false,
    this.owned = false,
  });

  factory SocialMessage.fromJson(Map<String, dynamic> json) => SocialMessage(
    id: json['id']?.toString() ?? '',
    conversationId: json['conversationId']?.toString() ?? '',
    seq: (json['seq'] as num?)?.toInt() ?? 0,
    sender: json['sender'] is Map<String, dynamic>
        ? SocialProfile.fromJson(json['sender'] as Map<String, dynamic>)
        : null,
    senderId: json['senderId']?.toString() ?? '',
    kind: json['kind']?.toString() ?? 'text',
    text: json['text']?.toString() ?? '',
    song: json['song'] is Map<String, dynamic>
        ? json['song'] as Map<String, dynamic>
        : const {},
    shareToken: json['shareToken']?.toString(),
    createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
    deleted: json['deleted'] == true,
    owned: json['owned'] == true,
  );

  final String id;
  final String conversationId;
  final int seq;
  final SocialProfile? sender;
  final String senderId;
  final String kind;
  final String text;
  final Map<String, dynamic> song;
  final String? shareToken;
  final int createdAt;
  final bool deleted;
  final bool owned;

  Track? get track => song.isEmpty ? null : CloudLibrary.decodeSong(song);

  /// 撤回以后：只剩一条「撤回了」。
  SocialMessage get withdrawn => SocialMessage(
    id: id,
    conversationId: conversationId,
    seq: seq,
    sender: sender,
    senderId: senderId,
    kind: kind,
    createdAt: createdAt,
    deleted: true,
    owned: owned,
  );
}

class SocialConversation {
  const SocialConversation({
    required this.id,
    this.peer,
    this.peerId = '',
    this.lastMessage,
    this.unread = 0,
    this.updatedAt = 0,
    this.createdAt = 0,
  });

  factory SocialConversation.fromJson(Map<String, dynamic> json) =>
      SocialConversation(
        id: json['id']?.toString() ?? '',
        peer: json['peer'] is Map<String, dynamic>
            ? SocialProfile.fromJson(json['peer'] as Map<String, dynamic>)
            : null,
        peerId: json['peerId']?.toString() ?? '',
        lastMessage: json['lastMessage'] is Map<String, dynamic>
            ? SocialMessage.fromJson(json['lastMessage'] as Map<String, dynamic>)
            : null,
        unread: (json['unread'] as num?)?.toInt() ?? 0,
        updatedAt: (json['updatedAt'] as num?)?.toInt() ?? 0,
        createdAt: (json['createdAt'] as num?)?.toInt() ?? 0,
      );

  final String id;
  final SocialProfile? peer;
  final String peerId;
  final SocialMessage? lastMessage;
  final int unread;
  final int updatedAt;
  final int createdAt;

  SocialConversation withUnread(int value) => SocialConversation(
    id: id,
    peer: peer,
    peerId: peerId,
    lastMessage: lastMessage,
    unread: value,
    updatedAt: updatedAt,
    createdAt: createdAt,
  );
}

class SocialPreferences {
  const SocialPreferences({
    this.dmPolicy = 'everyone',
    this.scopes = const {},
    this.frame = '',
    this.frames = const [],
  });

  factory SocialPreferences.fromJson(Map<String, dynamic> json) {
    // 旧服务器只有两项：「听歌」管正在听和听歌记录，「动态」管收藏和评论
    const older = {'history': 'listening', 'favorites': 'activity', 'comments': 'activity'};
    return SocialPreferences(
      dmPolicy: json['dmPolicy']?.toString() ?? 'everyone',
      scopes: {
        for (final scope in socialScopes)
          if (socialVisibilities.contains(json[scope] ?? json[older[scope]]))
            scope: (json[scope] ?? json[older[scope]]) as String,
      },
      frame: json['frame']?.toString() ?? '',
      frames: [
        if (json['frames'] case final List<Object?> frames)
          for (final frame in frames)
            if (frame is String && frame.isNotEmpty) frame,
      ],
    );
  }

  final String dmPolicy;
  final Map<String, String> scopes;

  /// 正戴着的头像框，没戴是空；[frames] 是已经有的。
  final String frame;
  final List<String> frames;

  /// [scope] 这一类给谁看，默认只给互相关注的人。
  String of(String scope) => scopes[scope] ?? 'mutual';
}

List<Map<String, dynamic>> socialMaps(Object? value) => value is List
    ? value.whereType<Map<String, dynamic>>().toList()
    : const [];
