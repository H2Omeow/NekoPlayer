import 'dart:convert';

import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/local_media.dart';
import 'package:nekoplayer_desktop/local/local_library.dart';

import 'fakes.dart';

LocalMedia localSong(
  int number, {
  String title = '',
  String artist = '猫耳机研究所',
  String album = '',
  bool video = false,
  String cloudId = '',
}) => LocalMedia(
  fingerprint: '$number'.padLeft(32, '0'),
  name: '$artist - ${title.isEmpty ? '歌曲$number' : title}.${video ? 'mkv' : 'flac'}',
  size: 32000000 + number * 1234567,
  video: video,
  title: title.isEmpty ? '歌曲$number' : title,
  artist: artist,
  album: album,
  duration: Duration(minutes: video ? 84 : 3, seconds: 5 + number),
  format: video ? 'MKV' : 'FLAC',
  bitrate: video ? 4200000 : 912000,
  sampleRate: 48000,
  bitDepth: video ? 0 : 24,
  width: video ? 1920 : 0,
  height: video ? 1080 : 0,
  cloudId: cloudId,
);

final sampleLocal = [
  localSong(1, title: '屋顶上的夏天', album: '晚安，城市'),
  localSong(2, title: '海边录音', artist: '', album: ''),
  localSong(3, title: '一首名字特别长的歌用来看看列表放不下的时候会不会把别的东西挤出去', album: '很长很长的专辑名称第一张'),
  localSong(4, title: '雨声', album: '晚安，城市', cloudId: 'c4'),
  localSong(5, title: '猫的一天', artist: '家庭录像', video: true),
  localSong(6, title: '毕业典礼', artist: '', video: true),
];

/// 已经扫描过的本地媒体库，不碰真实的文件。
LocalLibrary fakeLocal(List<LocalMedia> media, {List<String> folders = const ['/home/neko/音乐']}) => LocalLibrary(
  store: MemoryStore()
    ..value = jsonEncode({
      'folders': folders,
      'wholeDisk': false,
      'short': <String, String>{},
      'renamed': <String, String>{},
      'asked': <String>[],
      'files': [
        for (final item in media)
          LocalFile(path: '/home/neko/音乐/${item.name}', modified: 1, media: item).toJson(),
      ],
    }),
  probe: (path, size) async => throw StateError('should not read files here'),
  diskRoots: () => const [],
);

/// 别的设备同步来、这台电脑上没有的歌。
Track missingSong(int number, {String title = '', String cloudId = ''}) =>
    Track.fromLocal(localSong(number, title: title, cloudId: cloudId), synced: true);
