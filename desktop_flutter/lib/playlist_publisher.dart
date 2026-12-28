import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'data/cloud_library.dart';
import 'data/social_repository.dart';
import 'domain/library.dart';
import 'domain/social.dart';
import 'player_controller.dart';

/// 记着每个公开歌单上次传上去的内容（只存指纹），没变就不用再传。
abstract interface class PublishedStore {
  Future<Map<String, String>> load();
  Future<void> save(Map<String, String> value);
}

class PreferencesPublishedStore implements PublishedStore {
  PreferencesPublishedStore(this.preferences);
  final SharedPreferencesAsync preferences;
  static const key = 'nekoplayer.flutter.published-playlists.v1';

  @override
  Future<Map<String, String>> load() async {
    try {
      final value = jsonDecode(await preferences.getString(key) ?? '{}');
      return {
        if (value is Map<String, dynamic>)
          for (final entry in value.entries)
            if (entry.value is String) entry.key: entry.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  @override
  Future<void> save(Map<String, String> value) => preferences.setString(key, jsonEncode(value));
}

/// 自己公开的歌单：公开、取消，以及本机改了以后自动更新上去。
class PlaylistPublisher extends ChangeNotifier {
  PlaylistPublisher({required this.repository, required this.player, required this.store});
  final SocialRepository repository;
  final PlayerController player;
  final PublishedStore store;

  /// 和服务器说好的上限。
  static const maxSongs = 1000;

  /// 改完歌单等这么久再传，连着加几首歌只传一次。
  static const settle = Duration(seconds: 3);

  Map<String, SocialPlaylist>? _published;
  Map<String, String> _signatures = {};
  String _owner = '';
  int _session = 0;
  Timer? _timer;

  /// 公开着的歌单，按本机歌单 ID 查；还没问到服务器时是 null。
  Map<String, SocialPlaylist>? get published => _published;

  Future<void> start(String owner) async {
    stop();
    if (owner.isEmpty) return;
    final session = _session;
    _owner = owner;
    player
      ..addSectionListener(_onEdited)
      ..onPlaylistDeleted = _onDeleted;
    final signatures = await store.load();
    if (session != _session) return;
    _signatures = signatures;
    await reload();
  }

  void stop() {
    _session += 1;
    _timer?.cancel();
    _timer = null;
    if (_owner.isEmpty) return;
    _owner = '';
    player
      ..removeSectionListener(_onEdited)
      ..onPlaylistDeleted = null;
    _published = null;
    notifyListeners();
  }

  /// 问服务器哪些歌单公开着。没问到就保持原样，打开公开窗口时会再问。
  Future<void> reload() async {
    final session = _session;
    if (_owner.isEmpty) return;
    final rows = await repository.myPlaylists();
    if (session != _session) return;
    _published = {for (final row in rows) row.localId: row};
    // 别的设备公开的，本机从现在的样子记起；以后在这里改了才往上传
    for (final playlist in player.playlists) {
      if (_published!.containsKey(playlist.id)) {
        _signatures.putIfAbsent(_key(playlist.id), () => _signature(playlist));
      }
    }
    notifyListeners();
    _schedule();
  }

  /// 歌单里能公开的歌（本机文件别人放不了）。
  List<Track> songsOf(LocalPlaylist playlist) =>
      player.playlistTracks(playlist).where((track) => track.online != null).take(maxSongs).toList();

  /// 服务器要的歌单内容，公开和发私信都用它。
  Map<String, dynamic> contentOf(LocalPlaylist playlist, [String description = '']) => {
    'name': playlist.name,
    'description': description,
    'songs': [for (final track in songsOf(playlist)) CloudLibrary.encodeSong(track)],
  };

  Future<void> publish(LocalPlaylist playlist, {String? description}) async {
    final session = _session;
    final signature = _signature(playlist);
    final result = await repository.publishPlaylist(
      playlist.id,
      contentOf(playlist, description ?? _published?[playlist.id]?.description ?? ''),
    );
    if (session != _session) return;
    _published = {...?_published, playlist.id: result};
    _signatures[_key(playlist.id)] = signature;
    notifyListeners();
    await _save();
  }

  Future<void> unpublish(String localId) async {
    final session = _session;
    await repository.unpublishPlaylist(localId);
    if (session != _session) return;
    if (_published != null) _published = {..._published!}..remove(localId);
    _signatures.remove(_key(localId));
    notifyListeners();
    await _save();
  }

  void _onEdited(String section) {
    if (section == 'playlists') _schedule();
  }

  /// 在本机删掉的歌单不该还公开着；只是没同步过来的不动。
  void _onDeleted(String localId) {
    if (_published?.containsKey(localId) ?? false) unawaited(unpublish(localId).catchError((Object _) {}));
  }

  void _schedule() {
    if (_published?.isEmpty ?? true) return;
    _timer?.cancel();
    _timer = Timer(settle, () => unawaited(_update()));
  }

  /// 把改过的传上去；传不上去的（断网、歌单空了）下次改动或启动时再说。
  Future<void> _update() async {
    final session = _session;
    for (final playlist in List.of(player.playlists)) {
      if (session != _session) return;
      if (!(_published?.containsKey(playlist.id) ?? false)) continue;
      if (_signatures[_key(playlist.id)] == _signature(playlist)) continue;
      try {
        await publish(playlist);
      } catch (_) {}
    }
  }

  String _key(String localId) => '$_owner|$localId';

  String _signature(LocalPlaylist playlist) =>
      sha1.convert(utf8.encode(jsonEncode([playlist.name, for (final track in songsOf(playlist)) track.path]))).toString();

  Future<void> _save() async {
    try {
      await store.save(_signatures);
    } catch (_) {
      // 存不下来只是下次启动多传一次
    }
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
