import '../i18n/tr.dart';
import 'library.dart';
import 'social.dart';

/// 文字动态能给谁看，从宽到严。
const postAudiences = ['everyone', 'followers', 'mutual'];

/// 举报的原因。
const reportReasons = ['spam', 'abuse', 'porn', 'illegal', 'copyright', 'other'];

int _number(Object? value) => (value as num?)?.toInt() ?? 0;

/// 禁言到什么时候、为什么，一行一条。[until] 是时间戳，0 是没有期限。
List<String> muteDetails(Object? until, Object? reason) {
  final end = int.tryParse('${until ?? ''}') ?? 0;
  final date = DateTime.fromMillisecondsSinceEpoch(end);
  String two(int value) => value.toString().padLeft(2, '0');
  return [
    if (end > 0)
      tr('到 {time} 解除', {
        'time': '${date.year}-${two(date.month)}-${two(date.day)} ${two(date.hour)}:${two(date.minute)}',
      }),
    if (reason is String && reason.isNotEmpty) tr('原因：{reason}', {'reason': reason}),
  ];
}

/// 动态和私信里的一张图。
class SocialImage {
  const SocialImage({required this.key, this.url = '', this.width = 0, this.height = 0});

  factory SocialImage.fromJson(Map<String, dynamic> json) => SocialImage(
    key: json['key']?.toString() ?? '',
    url: json['url']?.toString() ?? '',
    width: _number(json['width']),
    height: _number(json['height']),
  );

  static List<SocialImage> list(Object? value) => [
    for (final row in socialMaps(value))
      if (row['url'] is String) SocialImage.fromJson(row),
  ];

  final String key;
  final String url;
  final int width;
  final int height;

  double get aspect => width > 0 && height > 0 ? width / height : 1;
}

/// 私信里带的图片（[images]）或歌单（[playlist]，只有概况）。
class MessageAttachment {
  const MessageAttachment({this.caption = '', this.images = const [], this.playlist});

  /// 不认识的种类是 null，那条消息就按普通文字显示。
  static MessageAttachment? parse(Object? value) {
    if (value is! Map<String, dynamic>) return null;
    final caption = value['caption']?.toString() ?? '';
    return switch (value['type']) {
      'images' => MessageAttachment(caption: caption, images: SocialImage.list(value['images'])),
      'playlist' when value['playlist'] is Map<String, dynamic> => MessageAttachment(
        caption: caption,
        playlist: SocialPlaylist.fromJson(value['playlist'] as Map<String, dynamic>),
      ),
      _ => null,
    };
  }

  final String caption;
  final List<SocialImage> images;
  final SocialPlaylist? playlist;
}

/// 消息里引用的那一条。
class MessageQuote {
  const MessageQuote({
    required this.id,
    this.senderId = '',
    this.name = '',
    this.kind = 'text',
    this.text = '',
    this.deleted = false,
  });

  static MessageQuote? parse(Object? value) => value is! Map<String, dynamic>
      ? null
      : MessageQuote(
          id: value['id']?.toString() ?? '',
          senderId: value['senderId']?.toString() ?? '',
          name: value['name']?.toString() ?? '',
          kind: value['kind']?.toString() ?? 'text',
          text: value['text']?.toString() ?? '',
          deleted: value['deleted'] == true,
        );

  final String id;
  final String senderId;
  final String name;
  final String kind;
  final String text;
  final bool deleted;

  MessageQuote get withdrawn => MessageQuote(id: id, senderId: senderId, name: name, kind: kind, deleted: true);

  String get preview => deleted
      ? tr('[消息已撤回]')
      : switch (kind) {
          'song' => tr('[歌曲] {title}', {'title': text}),
          'playlist' => tr('[歌单] {name}', {'name': text}),
          'images' => '${tr('[图片]')} $text'.trim(),
          _ => text,
        };
}

/// 动态下面的一条回复。
class SocialReply {
  const SocialReply({
    required this.id,
    this.user,
    this.text = '',
    this.replyTo,
    this.createdAt = 0,
    this.owned = false,
    this.hidden = false,
  });

  factory SocialReply.fromJson(Map<String, dynamic> json) => SocialReply(
    id: json['id']?.toString() ?? '',
    user: json['user'] is Map<String, dynamic> ? SocialProfile.fromJson(json['user'] as Map<String, dynamic>) : null,
    text: json['text']?.toString() ?? '',
    replyTo: json['replyTo'] is Map<String, dynamic>
        ? SocialReply.fromJson(json['replyTo'] as Map<String, dynamic>)
        : null,
    createdAt: _number(json['createdAt']),
    owned: json['owned'] == true,
    hidden: json['hidden'] == true,
  );

  final String id;
  final SocialProfile? user;
  final String text;

  /// 回复的是哪一条，只有编号、谁和开头几个字；字是空的表示那条已经删了。
  final SocialReply? replyTo;
  final int createdAt;
  final bool owned;
  final bool hidden;
}

/// 通知中心里的一条。
class CommunityNotice {
  const CommunityNotice({
    required this.id,
    required this.kind,
    this.actor,
    this.target = '',
    this.ref = '',
    this.text = '',
    this.about,
    this.createdAt = 0,
    this.read = false,
  });

  static const kinds = {
    'like',
    'reply',
    'follow',
    'commentLike',
    'commentReply',
    'removed',
    'muted',
    'unmuted',
    'reportDone',
  };

  /// 不认识的种类（以后的服务器才有的）是 null，不显示。
  static CommunityNotice? parse(Object? value) {
    if (value is! Map<String, dynamic> || !kinds.contains(value['kind'])) return null;
    return CommunityNotice(
      id: _number(value['id']),
      kind: value['kind'] as String,
      actor: value['actor'] is Map<String, dynamic>
          ? SocialProfile.fromJson(value['actor'] as Map<String, dynamic>)
          : null,
      target: value['target']?.toString() ?? '',
      ref: value['ref']?.toString() ?? '',
      text: value['text']?.toString() ?? '',
      about: value['about'] is Map<String, dynamic>
          ? NoticeSubject.fromJson(value['about'] as Map<String, dynamic>)
          : null,
      createdAt: _number(value['createdAt']),
      read: value['read'] == true,
    );
  }

  final int id;
  final String kind;
  final SocialProfile? actor;
  final String target;
  final String ref;
  final String text;

  /// 说的是哪条内容；没有了是 null。
  final NoticeSubject? about;
  final int createdAt;
  final bool read;

  String get title {
    final name = {'name': actor?.displayName ?? tr('用户')};
    return switch (kind) {
      'like' => tr('{name} 赞了你的动态', name),
      'reply' => tr('{name} 回复了你', name),
      'follow' => tr('{name} 关注了你', name),
      'commentLike' => tr('{name} 赞了你的歌曲评论', name),
      'commentReply' => tr('{name} 回复了你的歌曲评论', name),
      'removed' => tr('你的内容被管理员删除了'),
      'muted' => tr('你被禁言了，现在不能发内容'),
      'unmuted' => tr('禁言解除了，可以发内容了'),
      _ => tr('你举报的内容处理好了'),
    };
  }

  /// 标题下面的话：回复的内容，或者处理的原因。
  String get detail => kind == 'muted' ? muteDetails(ref, text).join('\n') : text;
}

/// 通知里说的那条内容的概况。
class NoticeSubject {
  const NoticeSubject({this.type = '', this.text = '', this.song = const {}, this.image = ''});

  factory NoticeSubject.fromJson(Map<String, dynamic> json) => NoticeSubject(
    type: json['type']?.toString() ?? '',
    text: json['text']?.toString() ?? '',
    song: songFields(json['song']),
    image: json['image']?.toString() ?? '',
  );

  final String type;
  final String text;
  final Map<String, dynamic> song;
  final String image;

  Track? get track => songTrack(song);

  /// 一句话说清是哪条；没写字的就说歌名。
  String get summary => text.isNotEmpty
      ? text
      : song.isNotEmpty
      ? tr('[歌曲] {title}', {'title': song['nm'] ?? tr('未知歌曲')})
      : image.isNotEmpty
      ? tr('[图片]')
      : '';
}

/// 发现页里大家最近在听的一首歌。
class HotSong {
  const HotSong({required this.track, this.listeners = 0, this.plays = 0});
  final Track track;
  final int listeners;
  final int plays;
}

class SocialDiscovery {
  const SocialDiscovery({this.songs = const [], this.playlists = const [], this.people = const []});

  factory SocialDiscovery.fromJson(Map<String, dynamic> json) => SocialDiscovery(
    songs: [
      for (final row in socialMaps(json['songs']))
        // 当前版本放不了的不推荐
        if (songTrack(songFields(row['song'])) case final track?)
          HotSong(track: track, listeners: _number(row['listeners']), plays: _number(row['plays'])),
    ],
    playlists: [for (final row in socialMaps(json['playlists'])) SocialPlaylist.fromJson(row)],
    people: [for (final row in socialMaps(json['people'])) SocialProfile.fromJson(row)],
  );

  final List<HotSong> songs;
  final List<SocialPlaylist> playlists;
  final List<SocialProfile> people;

  bool get isEmpty => songs.isEmpty && playlists.isEmpty && people.isEmpty;
}
