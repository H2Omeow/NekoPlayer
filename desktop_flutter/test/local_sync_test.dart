import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/cloud_library.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/local_media.dart';

const hash = 'f4565e7f8c4ef5bd3123413ded998454';
const media = LocalMedia(
  fingerprint: hash,
  name: '猫 - 夜曲.flac',
  size: 98300000,
  title: '夜曲',
  artist: '猫',
  album: '十一月',
  duration: Duration(milliseconds: 225400),
  format: 'FLAC',
  bitrate: 2800123,
  sampleRate: 96000,
  bitDepth: 24,
);

/// 一首歌在云端歌单里的样子；安卓的 SyncCodecTest 用的是同一份。
const entry = {
  'id': 'local:$hash',
  'nm': '夜曲',
  'ar': '猫',
  'source': 'local',
  'hash': hash,
  'local': {
    'name': '猫 - 夜曲.flac',
    'size': 98300000,
    'kind': 'audio',
    'album': '十一月',
    'duration': 225400,
    'format': 'FLAC',
    'bitrate': 2800123,
    'sampleRate': 96000,
    'bitDepth': 24,
  },
};

Map<String, dynamic> copy(Object value) => jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

LibraryData withSong(Track track, {List<Track> others = const []}) => LibraryData(
  tracks: [track, ...others],
  favorites: {track.path},
  history: [track.path],
  playlists: [
    LocalPlaylist(id: 'p', name: '歌单', paths: [track.path, ...others.map((track) => track.path)]),
  ],
);

void main() {
  test('a local song is written the way both apps agreed on, without its path', () {
    final imported = Track(path: '/home/me/秘密/夜曲.flac', title: '夜曲', artist: '猫', local: media);
    for (final track in [Track.fromLocal(media), imported]) {
      expect(CloudLibrary.encodeSong(track), entry);
    }
    // 旧的安卓版只原样保留编号不是数字的歌
    expect(int.tryParse('${entry['id']}'), isNull);
    expect(CloudLibrary.songKey(copy(entry)), 'local:$hash');
  });

  test('a playlist survives the trip to another device', () {
    final uploaded = CloudLibrary.encode(withSong(Track.fromLocal(media)), {});
    final other = CloudLibrary.decode(copy(uploaded));
    final track = other.tracks.single;
    expect((track.path, track.title, track.artist, track.synced), ('local:$hash', '夜曲', '猫', true));
    expect(track.local!.toJson(), media.toJson());
    expect(other.favorites, {track.path});
    expect(other.playlists.single.paths, [track.path]);
    expect(LibraryData.decode(LibraryData(tracks: other.tracks).encode()).tracks.single.synced, isTrue);
  });

  test('damaged local entries are kept as they are', () {
    final odd = copy(entry)..['hash'] = 'nope';
    expect(CloudLibrary.decodeSong(odd), isNull);
    expect(CloudLibrary.decodeSong(copy(entry)..remove('local')), isNull);
    final song = Track.fromLocal(media);
    final next = CloudLibrary.overwriteSongs([CloudLibrary.encodeSong(song)], [odd]);
    expect(next, [entry, odd]);
  });

  test('unknown fields inside the local part are kept', () {
    final remote = copy(entry);
    (remote['local'] as Map)['lyricId'] = 'x';
    (remote['local'] as Map)['cloudId'] = 'c1';
    final result = CloudLibrary.overwriteSongs([CloudLibrary.encodeSong(Track.fromLocal(media))], [remote]);
    expect((result.single['local'] as Map)['lyricId'], 'x');
    expect((result.single['local'] as Map)['cloudId'], 'c1');
  });

  test('pulling matches the imported file and learns the cloud copy', () {
    const path = '/music/夜曲.flac';
    final local = withSong(Track(path: path, title: '夜曲', artist: '猫', local: media, synced: true));
    final remote = copy(entry);
    (remote['local'] as Map)['cloudId'] = 'c1';
    final pulled = CloudLibrary.replaceSections(
      local,
      CloudLibrary.decode({
        'favorites': [remote],
        'history': [remote],
        'playlists': [
          {'id': 'p', 'name': '歌单', 'songs': [remote]},
        ],
      }),
      {'favorites', 'history', 'playlists'},
    );
    expect(pulled.tracks.map((track) => track.path), [path]);
    expect(pulled.tracks.single.local!.cloudId, 'c1');
    expect(pulled.favorites, {path});
    expect(pulled.history, [path]);
    expect(pulled.playlists.single.paths, [path]);
  });

  test('a song deleted elsewhere goes away, one never uploaded stays', () {
    final synced = Track.fromLocal(media, synced: true);
    const fresh = Track(path: '/music/新的.mp3', title: '新的', artist: '');
    final local = withSong(synced, others: [fresh]);
    final pulled = CloudLibrary.replaceSections(
      local,
      CloudLibrary.decode({
        'favorites': <Object>[],
        'playlists': [
          {'id': 'p', 'name': '歌单', 'songs': <Object>[]},
        ],
      }),
      {'favorites', 'playlists'},
    );
    expect(pulled.favorites, isEmpty);
    expect(pulled.playlists.single.paths, [fresh.path]);
  });

  test('merging does not double a song both sides have', () {
    const path = '/music/夜曲.flac';
    final merged = CloudLibrary.merge(
      withSong(Track(path: path, title: '夜曲', artist: '猫', local: media)),
      CloudLibrary.decode({
        'favorites': [copy(entry)],
        'playlists': [
          {'id': 'p', 'name': '歌单', 'songs': [copy(entry)]},
        ],
      }),
    );
    expect(merged.favorites, {path});
    expect(merged.playlists.single.paths, [path]);
    expect(merged.tracks.single.synced, isTrue);
  });
}
