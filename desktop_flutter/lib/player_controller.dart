import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as paths;

import 'data/generated_lyrics.dart';
import 'data/library_store.dart';
import 'data/lyric_fix_store.dart';
import 'domain/library.dart';
import 'domain/local_media.dart';
import 'domain/lyric_aligner.dart';
import 'domain/lyric_source.dart';
import 'domain/online_music.dart';
import 'playback/playback_engine.dart';
import 'playback/queued_engine.dart' show LocalFileMissing;
import 'playback/sound_handoff.dart';
import 'download_controller.dart';
import 'data/cloud_library.dart';
import 'data/text_decoder.dart';
import 'i18n/tr.dart';
import 'video/bili_music.dart' show isBiliSong;

/// 正在放、准备把声音交给音乐的视频。它变化时（进度、播放、暂停）要通知。
abstract interface class PlayingVideo implements Listenable, SoundSide {
  /// 音乐接上了，或者用户不要它了：停掉。
  void release();
}

/// 视频正把声音交过来：界面已经是音乐的，声音和进度还是视频的。
class _Incoming {
  _Incoming(this.queue, this.index, this.video);

  final List<Track> queue;
  final int index;
  final PlayingVideo video;
  bool cancelled = false;

  Track get track => queue[index];
}

/// 换声音时的音乐这一方。
class _MusicSide implements SoundSide {
  _MusicSide(this._music);

  final PlayerController _music;
  PlaybackEngine get _engine => _music.engine;

  @override
  Duration get position => _engine.livePosition;
  @override
  Duration get buffered => _engine.buffered;
  @override
  Duration get duration => _engine.duration;
  @override
  double get rate => _music.rate;
  @override
  bool get playing => _engine.playing;
  @override
  Future<void> play() async {
    if (!playing) await _engine.toggle();
  }

  @override
  Future<void> pause() => _engine.pause();
  @override
  Future<void> seek(Duration position) => _engine.seek(position);
  @override
  Future<void> setGain(double gain) =>
      _engine.setVolume(_music._engineVolume = volumeForGain(_music.volume, gain));
}

class PlayerController extends ChangeNotifier {
  PlayerController({
    required this.engine,
    required this.store,
    this.onlineSource,
    this.downloads,
    this.generatedLyrics,
    LyricFixStore? lyricFixes,
    Random? random,
  }) : lyricFixes = lyricFixes ?? LyricFixStore(),
       _random = random ?? Random() {
    engine.addListener(_playbackChanged);
    engine.findFile = findFile;
  }

  final PlaybackEngine engine;
  final LibraryStore store;
  final OnlineAudioSource? onlineSource;
  final DownloadController? downloads;
  final LyricFixStore lyricFixes;

  /// 本机听声音生成的歌词。
  final GeneratedLyrics? generatedLyrics;
  final Random _random;
  List<Track> tracks = [];
  Set<String> favorites = {};
  List<String> history = [];
  List<LocalPlaylist> playlists = [];
  List<Track> queue = [];
  /// 已经算上提前或延后，界面、动态歌词和跳转都直接用它。
  List<LyricLine> lyrics = [];
  SongLyric lyricSource = const SongLyric();
  Duration lyricOffset = Duration.zero;
  bool lyricLoading = false;
  bool lyricSaving = false;
  List<LyricLine> _plainLyrics = [];
  static const maxLyricOffset = Duration(minutes: 10);
  RepeatMode repeat = RepeatMode.sequential;
  double volume = 75;
  double rate = 1;
  String preferredQuality = 'exhigh';
  bool showTranslation = true;
  bool doubleLyrics = true;
  bool fadePlayback = true;
  int fadeMilliseconds = 300;
  String? _error;

  /// 要给用户看的错误；歌放不了的原因由播放内核记着，放得了了就自己没了。
  String? get error => _error ?? engine.error;
  String? _lyricPath;
  bool _lyricWaiting = false;
  String? _historyPath;
  bool _disposed = false;
  bool _storageReadable = true;
  bool busy = false;
  Future<void> _writes = Future.value();

  /// 排着队还没开始写的那次；期间的改动都由它一起带上，不用每改一下就把整个曲库编码一遍。
  Future<void>? _nextWrite;
  Future<void> _commands = Future.value();
  Timer? _sleepTimer;
  DateTime? sleepDeadline;
  PlaybackSession? _pendingSession;
  Timer? _sessionTimer;
  int _savedPosition = -1;
  double _engineVolume = 75;
  int _fadeToken = 0;
  _Incoming? _incoming;
  (int, bool)? _shown;
  (String?, bool)? _reported;

  PlaybackSession? get _session {
    if (_incoming case final incoming?) {
      return PlaybackSession(
        paths: incoming.queue.map((track) => track.path).toList(),
        index: incoming.index,
        position: incoming.video.position,
      );
    }
    if (_pendingSession != null) return _pendingSession;
    if (queue.isEmpty ||
        engine.currentPath == null ||
        engine.index < 0 ||
        engine.index >= queue.length) {
      return null;
    }
    return PlaybackSession(
      paths: queue.map((track) => track.path).toList(),
      index: engine.index,
      position: engine.position,
    );
  }

  static const extensions = musicExtensions;

  bool get sessionPending => _pendingSession != null && _incoming == null;
  bool get playing => _incoming?.video.playing ?? engine.playing;
  int get queueIndex => _incoming?.index ?? _pendingSession?.index ?? engine.index;
  Duration get position => _incoming?.video.position ?? _pendingSession?.position ?? engine.position;
  Duration get duration => _incoming?.video.duration ?? (sessionPending ? Duration.zero : engine.duration);
  Duration get buffered => _incoming?.video.buffered ?? engine.buffered;
  Track? get current {
    if (_incoming case final incoming?) return incoming.track;
    final session = _pendingSession;
    if (session != null && session.index >= 0 && session.index < queue.length) {
      return queue[session.index];
    }
    // 播放内核手里的是打开时的那份，文件信息可能是后来才读出来的
    if (engine.currentTrack case final track?) return track.online == null ? _library[track.path] ?? track : track;
    if (engine.currentPath == null) return null;
    if (engine.index >= 0 &&
        engine.index < queue.length &&
        queue[engine.index].path == engine.currentPath) {
      return queue[engine.index];
    }
    return queue.where((track) => track.path == engine.currentPath).firstOrNull;
  }

  /// 按路径找歌用的表，[tracks] 换了才重建。界面每次刷新都要查几百次，不能每次从头找。
  Map<String, Track> _byPath = const {};
  Map<String, Track> _byFingerprint = const {};
  List<Track>? _indexed;
  Map<String, Track> get _library {
    if (!identical(_indexed, tracks)) {
      _byPath = {for (final track in tracks) track.path: track};
      _byFingerprint = {
        for (final track in tracks)
          if (track.local case final media? when media.fingerprint.isNotEmpty) media.fingerprint: track,
      };
      _indexed = tracks;
    }
    return _byPath;
  }

  /// 按标识找扫描到的文件，由本地媒体库给。
  String? Function(String fingerprint)? locate;

  /// 导入了这些文件，本地媒体库要去读它们的内容。
  void Function(List<String> paths)? onFilesImported;

  /// 刚用上了云端的收藏、历史或歌单。
  VoidCallback? onCloudApplied;

  Map<String, Track> get _fingerprints {
    _library;
    return _byFingerprint;
  }

  /// 同一个文件以前导入过就还用那一首，不会变成两首。
  Track trackFor(LocalMedia media) => _fingerprints[media.fingerprint] ?? Track.fromLocal(media);

  /// 本地歌曲现在在哪个文件；在线歌曲和这台设备上没有的是 null。
  Future<String?> findFile(Track track) async {
    if (track.online != null) return null;
    if (!LocalMedia.isKey(track.path) && await File(track.path).exists()) return track.path;
    final fingerprint = track.local?.fingerprint ?? '';
    final path = fingerprint.isEmpty ? null : locate?.call(fingerprint);
    return path != null && await File(path).exists() ? path : null;
  }

  /// 同步来的本地歌曲，这台设备上还没找到文件。
  bool isMissing(Track track) =>
      LocalMedia.isKey(track.path) && locate?.call(track.local?.fingerprint ?? '') == null;

  /// 收藏和歌单里还没找到文件的本地歌曲。
  List<Track> get missing {
    final library = _library;
    return [
      for (final path in {...favorites, for (final playlist in playlists) ...playlist.paths})
        if (library[path] case final track? when isMissing(track)) track,
    ];
  }

  /// 读出了这些文件的内容：补进已有的歌曲里，用到它们的收藏、历史和歌单跟着同步。
  void learnLocal(Map<String, LocalMedia> found) {
    final byFingerprint = {for (final media in found.values) media.fingerprint: media};
    final changed = <String>{};
    Track learn(Track track) {
      if (track.online != null) return track;
      final old = track.local;
      final media = found[track.path] ?? byFingerprint[old?.fingerprint];
      if (media == null || !_news(old, media)) return track;
      changed.add(track.path);
      if (old?.fingerprint != media.fingerprint) {
        // 以前导入时，不知道歌手就写成「本地音乐」；同步到别的语言的设备上会很奇怪
        final named = track.artist == tr('本地音乐') ? track.unnamed : track;
        return named.withLocal(media, synced: false);
      }
      return track.withLocal(media.cloudId.isEmpty ? media.copyWith(cloudId: old!.cloudId) : media);
    }

    final next = tracks.map(learn).toList();
    if (changed.isEmpty) return;
    tracks = next;
    queue = [for (final track in queue) changed.contains(track.path) ? _library[track.path]! : track];
    _joinCopies();
    if (favorites.any(changed.contains)) _touch('favorites');
    if (history.any(changed.contains)) _touch('history');
    if (playlists.any((playlist) => playlist.paths.any(changed.contains))) _touch('playlists');
    _persist();
    _notify();
  }

  /// 导入的文件认出来以后，和别的设备同步来的是同一首：合成一首，用导入的那个。
  void _joinCopies() {
    final own = {
      for (final track in tracks)
        if (!LocalMedia.isKey(track.path) && track.syncable && track.online == null) track.local!.key: track.path,
    };
    final copies = {
      for (final track in tracks)
        if (own.containsKey(track.path)) track.path,
    };
    if (copies.isEmpty) return;
    String path(String key) => own[key] ?? key;
    tracks = [
      for (final track in tracks)
        if (!copies.contains(track.path))
          copies.contains(track.local?.key) ? track.withLocal(track.local!, synced: true) : track,
    ];
    favorites = favorites.map(path).toSet();
    history = history.map(path).toSet().toList();
    playlists = [
      for (final playlist in playlists) playlist.withPaths(playlist.paths.map(path).toSet().toList()),
    ];
    queue = [for (final track in queue) copies.contains(track.path) ? _library[path(track.path)]! : track];
  }

  static bool _news(LocalMedia? old, LocalMedia media) =>
      old == null ||
      old.fingerprint != media.fingerprint ||
      media.cloudId.isNotEmpty && media.cloudId != old.cloudId ||
      old.format.isEmpty && media.format.isNotEmpty;

  /// 这些本地歌曲传上去了，以后以云端为准。
  void markSynced(Set<String> fingerprints) {
    bool fresh(Track track) => !track.synced && fingerprints.contains(track.local?.fingerprint);
    if (!tracks.any(fresh)) return;
    tracks = [
      for (final track in tracks) fresh(track) ? track.withLocal(track.local!, synced: true) : track,
    ];
    _persist();
  }

  List<Track> get recent => history
      .map((path) => _library[path])
      .nonNulls
      .toList();

  /// Quality actually returned for the current stream. Local files fall back
  /// to their container extension because no network quality was negotiated.
  String? get currentQuality {
    final audio = engine.currentAudio;
    if (audio != null) {
      final label = describeAudioQuality(audio.quality, format: audio.format);
      if (label.isNotEmpty) return label;
    }
    final track = current;
    if (track != null && track.online == null) {
      if (track.local case final media? when media.format.isNotEmpty) return media.format;
      final extension = LocalMedia.isKey(track.path) ? '' : paths.extension(track.path).replaceFirst('.', '');
      if (extension.isNotEmpty) return extension.toUpperCase();
    }
    return null;
  }

  int get lyricIndex => lyrics.lastIndexWhere((line) => line.time <= position);
  Future<void> get flushed => _writes;

  LibraryData get snapshot => LibraryData(
    tracks: List.of(tracks),
    favorites: Set.of(favorites),
    history: List.of(history),
    playlists: List.of(playlists),
    volume: volume,
    rate: rate,
    preferredQuality: preferredQuality,
    showTranslation: showTranslation,
    doubleLyrics: doubleLyrics,
    fadePlayback: fadePlayback,
    fadeMilliseconds: fadeMilliseconds,
    repeatMode: repeat.name,
    session: _session,
  );

  final List<void Function(String section)> _sectionListeners = [];
  bool get storageReadable => _storageReadable;

  /// 云同步分区（favorites / history / playlists）被本机修改时回调。
  void addSectionListener(void Function(String section) listener) =>
      _sectionListeners.add(listener);
  void removeSectionListener(void Function(String section) listener) =>
      _sectionListeners.remove(listener);
  void _touch(String section) {
    for (final listener in List.of(_sectionListeners)) {
      listener(section);
    }
  }

  /// 云同步拉取：直接采用 [next]，不记为本机修改。
  Future<void> applyCloudLibrary(LibraryData next) async {
    if (!_storageReadable) {
      throw       MusicSearchException(tr('本地音乐库读取失败，未覆盖原数据。'));
    }
    tracks = next.tracks;
    favorites = next.favorites.toSet();
    history = next.history.toList();
    playlists = next.playlists.toList();
    final write = _persist();
    _notify();
    await write;
    onCloudApplied?.call();
  }

  Future<void> mergeCloud(Map<String, dynamic> remote) async {
    if (!_storageReadable) {
      throw       MusicSearchException(tr('本地音乐库读取失败，未合并或覆盖原数据。'));
    }
    final merged = CloudLibrary.merge(snapshot, CloudLibrary.decode(remote));
    tracks = merged.tracks;
    favorites = merged.favorites;
    history = merged.history;
    playlists = merged.playlists;
    for (final section in const ['favorites', 'history', 'playlists']) {
      _touch(section);
    }
    final write = _persist();
    _notify();
    await write;
    onCloudApplied?.call();
  }

  Future<void> importPlaybackQueue(
    List<Track> importedTracks,
    PlaybackSession importedSession,
  ) async {
    final pendingTracks = List<Track>.of(importedTracks);
    final session = PlaybackSession.fromJson({
      ...importedSession.toJson(),
      'paths': List<String>.of(importedSession.paths),
    });
    final byPath = {for (final track in pendingTracks) track.path: track};
    if (pendingTracks.isEmpty ||
        pendingTracks.length > PlaybackSession.maxQueueLength ||
        pendingTracks.any(
          (track) => track.online == null || track.path != track.online!.key,
        ) ||
        session.paths.any((path) => !byPath.containsKey(path))) {
      throw       FormatException(tr('待导入的播放队列无效。'));
    }
    final command = _commands.then((_) async {
      if (_disposed) throw StateError('Player disposed');
      if (!_storageReadable) {
        throw       MusicSearchException(tr('本地音乐库读取失败，未覆盖播放队列。'));
      }
      await engine.clearQueue();
      final merged = {...byPath, for (final track in tracks) track.path: track};
      tracks = merged.values.toList();
      queue = session.paths.map((path) => merged[path]!).toList();
      _pendingSession = session;
      _savedPosition = -1;
      _error = null;
      _historyPath = null;
      _lyricPath = null;
      _clearLyrics();
      final write = _persist();
      _notify();
      await write;
    });
    _commands = command.catchError((Object failure) {
      _error = failure is MusicSearchException
          ? failure.message
          : tr('播放队列导入未完成，请检查播放内核和存储空间。');
      _notify();
    });
    await command;
  }

  Future<void> initialize() async {
    try {
      final encoded = await store.read();
      final library = encoded == null
          ? const LibraryData()
          : LibraryData.decode(encoded);
      tracks = library.tracks;
      favorites = library.favorites.toSet();
      history = library.history.toList();
      playlists = library.playlists.toList();
      volume = library.volume;
      rate = library.rate;
      preferredQuality = library.preferredQuality;
      showTranslation = library.showTranslation;
      doubleLyrics = library.doubleLyrics;
      fadePlayback = library.fadePlayback;
      fadeMilliseconds = library.fadeMilliseconds;
      repeat =
          RepeatMode.values
              .where((mode) => mode.name == library.repeatMode)
              .firstOrNull ??
          RepeatMode.sequential;
      _pendingSession = library.session;
      if (_pendingSession != null) {
        final byPath = {for (final track in tracks) track.path: track};
        queue = _pendingSession!.paths.map((path) => byPath[path]!).toList();
      }
    } catch (_) {
      _storageReadable = false;
      _error = tr('音乐库读取失败，已保留原数据；本次会话的修改不会覆盖它。');
    }
    await perform(() async {
      await engine.setVolume(volume);
      _engineVolume = volume;
      await engine.setRate(rate);
      await engine.setPreferredQuality(preferredQuality);
      await engine.setRepeatMode(repeat);
    });
    // 正常退出时会存准确的位置，这里只防意外退出
    _sessionTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_incoming == null && (engine.currentPath == null || _pendingSession != null)) return;
      final position = this.position.inSeconds;
      if (position != _savedPosition) {
        _savedPosition = position;
        unawaited(_persist().catchError((Object _) {}));
      }
    });
    _notify();
  }

  Future<void> _restoreSession() async {
    final session = _pendingSession;
    if (session == null || queue.isEmpty) return;
    _error = null;
    await _startWithFade(() => engine.open(queue, session.index, start: session.position, skip: true));
    _pendingSession = null;
    _playbackChanged();
    _notify();
  }

  /// Smoothly ramps the engine volume without changing the persisted user
  /// volume. Commands stay serialized by [perform], so the fade cannot fight
  /// with a seek/next operation.
  Future<void> _rampVolumeTo(double target) async {
    final total = fadePlayback ? fadeMilliseconds.clamp(0, 3000) : 0;
    if (total == 0 || volume <= 0) {
      _engineVolume = target;
      await engine.setVolume(target);
      return;
    }
    final token = ++_fadeToken;
    final steps = max(1, (total / 20).ceil());
    final start = _engineVolume;
    for (var step = 1; step <= steps; step++) {
      if (_disposed || token != _fadeToken) return;
      final value = start + (target - start) * step / steps;
      _engineVolume = value;
      await engine.setVolume(value);
      if (step < steps) {
        await Future<void>.delayed(
          Duration(milliseconds: max(1, (total / steps).round())),
        );
      }
    }
    _engineVolume = target;
  }

  Future<void> _startWithFade(Future<void> Function() start) async {
    if (!fadePlayback || fadeMilliseconds <= 0 || volume <= 0) {
      await start();
      _engineVolume = volume;
      return;
    }
    ++_fadeToken;
    _engineVolume = 0;
    await engine.setVolume(0);
    try {
      await start();
    } catch (_) {
      _engineVolume = volume;
      await engine.setVolume(volume);
      rethrow;
    }
    await _rampVolumeTo(volume);
  }

  Future<void> _pauseWithFade() async {
    if (!fadePlayback || fadeMilliseconds <= 0 || volume <= 0) {
      await engine.pause();
      _engineVolume = volume;
      return;
    }
    try {
      await _rampVolumeTo(0);
      await engine.pause();
    } finally {
      _engineVolume = volume;
      await engine.setVolume(volume);
    }
  }

  Future<void> perform(Future<void> Function() action) {
    _commands = _commands.then((_) async {
      if (_disposed) return;
      try {
        await action();
      } catch (failure) {
        // 播放内核自己记下的不用再记一遍
        if (failure is! MusicSearchException || failure.message != engine.error) {
          _error = failure is MusicSearchException
              ? failure.message
              : engine.error ?? tr('操作未完成，请检查音频文件与播放设备。');
        }
        _notify();
      }
    });
    return _commands;
  }

  /// 用户又点了别的：视频交接、正在打开的歌、没走完的淡入都不用等了。
  void _hurry() {
    cancelIncoming();
    ++_fadeToken;
    engine.giveUp();
  }

  Future<void> importFiles(List<String> files) async {
    if (busy || _disposed) return;
    busy = true;
    _notify();
    try {
      final imported = <String, Track>{
        for (final track in tracks) track.path: track,
      };
      final added = <String>[];
      for (final file in files) {
        final path = paths.normalize(paths.absolute(file));
        if (!extensions.contains(
          paths.extension(path).replaceFirst('.', '').toLowerCase(),
        )) {
          continue;
        }
        if (imported.containsKey(path)) continue;
        if (!await File(path).exists()) continue;
        final name = paths.basenameWithoutExtension(path);
        final separator = name.indexOf(' - ');
        added.add(path);
        imported[path] = Track(
          path: path,
          title: separator < 0 ? name : name.substring(separator + 3),
          artist: separator < 0 ? '' : name.substring(0, separator),
        );
      }
      tracks = imported.values.toList();
      _persist();
      if (added.isNotEmpty) onFilesImported?.call(added);
    } catch (_) {
      _error = tr('部分文件无法读取，请检查访问权限。');
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> importDownload(DownloadTask task, {bool play = false}) =>
      perform(() async {
        final downloadedPath = task.path;
        if (task.phase != DownloadPhase.completed || downloadedPath == null) {
          throw       MusicSearchException(tr('下载尚未完成，请完成下载后再播放或导入。'));
        }
        final path = paths.normalize(paths.absolute(downloadedPath));
        if (!extensions.contains(
              paths.extension(path).replaceFirst('.', '').toLowerCase(),
            ) ||
            await FileSystemEntity.type(path, followLinks: false) !=
                FileSystemEntityType.file) {
          throw       MusicSearchException(tr('下载文件不存在或无法读取，请重新下载。'));
        }
        final track = Track(
          path: path,
          title: task.song.title,
          artist: task.song.artist,
        );
        tracks = {
          for (final existing in tracks) existing.path: existing,
          path: track,
        }.values.toList();
        _error = null;
        await _persist();
        _notify();
        onFilesImported?.call([path]);
        if (play) await _play([track], 0);
      });

  /// 放 [list] 的第 [index] 首。[skip] 用在「播放全部」：那首放不了就从后面能放的开始。
  Future<void> play(List<Track> list, int index, {bool skip = false}) {
    _hurry();
    return perform(() => _play(list, index, skip: skip));
  }

  /// 从 [position] 开始播。[play] 为假时只停在那里，不出声。
  Future<void> playFrom(
    List<Track> list,
    int index,
    Duration position, {
    bool play = true,
  }) {
    _hurry();
    return perform(() => _play(list, index, position: position, play: play));
  }

  /// 从正在放的 [video] 手里接过声音，不断开、不重来：界面、歌词马上换成 [list] 里的第 [index] 首，
  /// 声音先还是视频的，音乐在后面备好、对齐了才换过去。视频暂停着就停在同一处。
  ///
  /// 放不出来时一切照旧，视频接着放，返回 false；中途改放别的（切歌、换视频）也是 false。
  Future<bool> takeOver(List<Track> list, int index, PlayingVideo video) async {
    if (index < 0 || index >= list.length) return false;
    cancelIncoming();
    final incoming = _incoming = _Incoming(List.of(list), index, video);
    void changed() => _onVideo(incoming);
    video.addListener(changed);
    _error = null;
    _playbackChanged();
    _notify();
    var done = false;
    await perform(() async {
      if (!incoming.cancelled) done = await _receive(incoming);
    });
    video.removeListener(changed);
    if (identical(_incoming, incoming)) _incoming = null;
    _playbackChanged();
    _persist();
    _notify();
    return done;
  }

  Future<bool> _receive(_Incoming incoming) async {
    final video = incoming.video;
    if (incoming.queue.length > PlaybackSession.maxQueueLength) {
      throw MusicSearchException(tr('播放队列最多 100000 项。'));
    }
    final start = video.playing ? video.position + SoundHandoff.lead * video.rate : video.position;
    ++_fadeToken;
    engine.keepGoing = false;
    try {
      await engine.setRepeatMode(repeat);
      await engine.setVolume(_engineVolume = 0);
      await engine.open(incoming.queue, incoming.index, play: false, start: start);
      final known = {for (final track in tracks) track.path: track};
      for (final track in incoming.queue) {
        track.online != null ? known[track.path] = track : known.putIfAbsent(track.path, () => track);
      }
      tracks = known.values.toList();
      queue = incoming.queue;
      _pendingSession = null;
      if (incoming.cancelled) return false;
      final swapped = await SoundHandoff(
        from: video,
        to: _MusicSide(this),
        cancelled: () => incoming.cancelled || _disposed,
      ).run(start);
      if (incoming.cancelled) return false;
      final playing = video.playing;
      final at = video.position;
      video.release();
      if (!swapped) {
        // 视频停着，或者快放完、一直对不齐：直接在同一处接上
        await engine.seek(at);
        await engine.setVolume(_engineVolume = volume);
        if (playing) await _startWithFade(engine.toggle);
      }
      return true;
    } finally {
      engine.keepGoing = true;
      if (_engineVolume != volume && !_disposed) await engine.setVolume(_engineVolume = volume);
      // 中途改主意时音乐可能已经静音跑起来了
      if (incoming.cancelled && engine.playing) await engine.pause();
    }
  }

  /// 视频每一帧都报进度，界面不用刷这么勤。
  void _onVideo(_Incoming incoming) {
    if (!identical(_incoming, incoming)) return;
    final shown = (position.inMilliseconds ~/ 100, playing);
    if (shown == _shown) return;
    _shown = shown;
    _notify();
  }

  /// 不等视频交接了（用户改放别的）：视频停掉；[keepVideo] 是回去接着看视频。
  void cancelIncoming({bool keepVideo = false}) {
    final incoming = _incoming;
    if (incoming == null) return;
    incoming.cancelled = true;
    _incoming = null;
    if (!keepVideo) incoming.video.release();
  }

  Future<void> _play(
    List<Track> list,
    int index, {
    Duration position = Duration.zero,
    bool play = true,
    bool skip = false,
  }) async {
    if (list.length > PlaybackSession.maxQueueLength) {
      throw       MusicSearchException(tr('播放队列最多 100000 项。'));
    }
    if (list.isEmpty || index < 0 || index >= list.length) return;
    if (!skip && list[index].online == null && await findFile(list[index]) == null) {
      _error = LocalMedia.isKey(list[index].path)
          ? tr('「{title}」放不了：{reason}', {'title': list[index].title, 'reason': LocalFileMissing().message})
          : tr('文件已移动或删除，请重新导入。');
      _notify();
      return;
    }
    final previousQueue = queue;
    final imported = {for (final track in tracks) track.path: track};
    for (final track in list) {
      track.online != null ? imported[track.path] = track : imported.putIfAbsent(track.path, () => track);
    }
    tracks = imported.values.toList();
    _error = null;
    _historyPath = null;
    await engine.setRepeatMode(repeat);
    try {
      Future<void> open() {
        queue = List.of(list);
        return engine.open(queue, index, play: play, start: position, skip: skip);
      }

      await (play ? _startWithFade(open) : open());
    } catch (_) {
      queue = previousQueue;
      rethrow;
    }
    _pendingSession = null;
    _playbackChanged();
    _persist();
    _notify();
  }

  Future<void> toggle() {
    // 声音还是视频的，暂停和继续也找视频；备好的音乐会停在同一处
    if (_incoming?.video case final video?) return video.playing ? video.pause() : video.play();
    if (engine.loading) return engine.toggle();
    return perform(_toggle);
  }

  Future<void> _toggle() async {
    if (_pendingSession != null) {
      await _restoreSession();
    } else if (current == null) {
      await _play(tracks, 0, skip: true);
    } else if (engine.playing) {
      await _pauseWithFade();
    } else {
      await _startWithFade(engine.toggle);
    }
  }

  Future<void> pause() async {
    if (_incoming?.video case final video?) return video.pause();
    if (engine.loading) return engine.pause();
    await perform(() async {
      if (!sessionPending || engine.playing) await _pauseWithFade();
    });
  }

  Future<void> resume() async {
    if (_incoming?.video case final video?) return video.play();
    if (engine.loading) return engine.playing ? null : engine.toggle();
    await perform(_resume);
  }

  Future<void> _resume() async {
    if (sessionPending) {
      await _restoreSession();
    } else if (current == null) {
      await _play(tracks, 0, skip: true);
    } else if (!engine.playing) {
      await _startWithFade(engine.toggle);
    }
  }

  Future<void> next() {
    _hurry();
    return perform(() => _advance(1));
  }

  Future<void> previous() {
    _hurry();
    return perform(() => _advance(-1));
  }

  Future<void> _advance(int direction) async {
    _error = null;
    final session = _pendingSession;
    if (session == null) {
      if (direction > 0) {
        await _startWithFade(engine.next);
      } else {
        await _startWithFade(engine.previous);
      }
      return;
    }
    if (queue.isEmpty) return;
    final selected = repeat == RepeatMode.shuffle && queue.length > 1
        ? (session.index + 1 + _random.nextInt(queue.length - 1)) % queue.length
        : (session.index + direction + queue.length) % queue.length;
    _pendingSession = PlaybackSession(
      paths: session.paths,
      index: selected,
      position: Duration.zero,
    );
    _persist();
    _notify();
    await _restoreSession();
  }

  Future<void> seek(Duration target) {
    if (_incoming?.video case final video?) return video.seek(target);
    return perform(() => _seek(target));
  }

  Future<void> _seek(Duration target) async {
    if (current == null) return;
    final session = _pendingSession;
    final upper = session != null
        ? PlaybackSession.maxPosition
        : engine.duration;
    if (upper <= Duration.zero) return;
    final bounded = Duration(
      microseconds: target.inMicroseconds.clamp(0, upper.inMicroseconds),
    );
    if (session != null) {
      _pendingSession = PlaybackSession(
        paths: session.paths,
        index: session.index,
        position: bounded,
      );
    } else {
      await engine.seek(bounded);
    }
    _persist();
    _notify();
  }

  Future<void> stop() {
    cancelIncoming();
    return perform(() async {
      if (!sessionPending || engine.playing) await _pauseWithFade();
      await _seek(Duration.zero);
    });
  }

  Future<void> enqueue(Track track) => perform(() async {
    if (queue.length >= PlaybackSession.maxQueueLength) {
      throw       MusicSearchException(tr('播放队列最多 100000 项。'));
    }
    final session = _pendingSession;
    if (session != null) {
      queue = [...queue, track];
      _pendingSession = PlaybackSession(
        paths: queue.map((track) => track.path).toList(),
        index: session.index,
        position: session.position,
      );
      if (!_library.containsKey(track.path)) {
        tracks = [...tracks, track];
      }
      _persist();
      _notify();
      return;
    }
    if (queue.isEmpty || current == null) {
      await _play([track], 0);
      return;
    }
    final selected = engine.index;
    final pending = [...queue, track];
    await engine.replaceQueue(pending, selected);
    queue = pending;
    if (!_library.containsKey(track.path)) {
      tracks = [...tracks, track];
    }
    _persist();
    _notify();
  });

  /// 一次加入多首，从不顺带开始播放：看着视频点「加入播放列表」时不能把视频打断。
  Future<void> enqueueAll(List<Track> added) => perform(() async {
    if (added.isEmpty) return;
    if (queue.length + added.length > PlaybackSession.maxQueueLength) {
      throw MusicSearchException(tr('播放队列最多 100000 项。'));
    }
    final pending = [...queue, ...added];
    final session = _pendingSession;
    if (session != null || queue.isEmpty || current == null) {
      _pendingSession = PlaybackSession(
        paths: pending.map((track) => track.path).toList(),
        index: session?.index ?? 0,
        position: session?.position ?? Duration.zero,
      );
    } else {
      await engine.replaceQueue(pending, engine.index);
    }
    queue = pending;
    final known = {for (final track in tracks) track.path};
    tracks = [
      ...tracks,
      for (final track in added)
        if (known.add(track.path)) track,
    ];
    _persist();
    _notify();
  });

  Future<void> moveInQueue(int from, int to) => perform(() async {
    if (from < 0 ||
        from >= queue.length ||
        to < 0 ||
        to >= queue.length ||
        from == to) {
      return;
    }
    final session = _pendingSession;
    var selected = session?.index ?? engine.index;
    final pending = List<Track>.of(queue);
    pending.insert(to, pending.removeAt(from));
    if (selected == from) {
      selected = to;
    } else if (from < selected && to >= selected) {
      selected--;
    } else if (from > selected && to <= selected) {
      selected++;
    }
    if (session == null) {
      await engine.replaceQueue(pending, selected);
    } else {
      _pendingSession = PlaybackSession(
        paths: pending.map((track) => track.path).toList(),
        index: selected,
        position: session.position,
      );
    }
    queue = pending;
    _persist();
    _notify();
  });

  Future<void> removeFromQueue(int index) => perform(() async {
    if (index < 0 || index >= queue.length) return;
    if (queue.length == 1) {
      await engine.clearQueue();
      queue = [];
      _pendingSession = null;
      _persist();
      _notify();
      return;
    }
    final session = _pendingSession;
    final selected = session?.index ?? engine.index;
    final pending = List<Track>.of(queue)..removeAt(index);
    if (session != null) {
      queue = pending;
      _pendingSession = PlaybackSession(
        paths: pending.map((track) => track.path).toList(),
        index: index < selected
            ? selected - 1
            : selected.clamp(0, pending.length - 1),
        position: index == selected ? Duration.zero : session.position,
      );
      _persist();
      _notify();
      return;
    }
    if (index == selected) {
      await _play(pending, index.clamp(0, pending.length - 1), play: engine.playing, skip: true);
      return;
    }
    await engine.replaceQueue(
      pending,
      index < selected ? selected - 1 : selected,
    );
    queue = pending;
    _persist();
    _notify();
  });

  Future<void> clearQueue() => perform(() async {
    await engine.clearQueue();
    queue = [];
    _pendingSession = null;
    _clearLyrics();
    _lyricPath = null;
    _persist();
    _notify();
  });

  /// 收藏状态变了（社区动态用）。
  void Function(Track track, bool favorite)? onFavoriteChanged;

  void toggleFavorite(Track track) {
    if (!_library.containsKey(track.path)) {
      tracks = [...tracks, track];
    }
    final favorite = !favorites.remove(track.path);
    if (favorite) favorites.add(track.path);
    _touch('favorites');
    _persist();
    _notify();
    onFavoriteChanged?.call(track, favorite);
  }

  /// 在这台设备上删掉了一个歌单（公开着的要跟着取消公开）。
  void Function(String id)? onPlaylistDeleted;

  String? createPlaylist(String name, {List<Track> songs = const []}) {
    if (name.trim().isEmpty) return null;
    // 有的系统时钟走得粗，连着建两个歌单会撞上同一个编号
    var stamp = DateTime.now().microsecondsSinceEpoch;
    while (playlists.any((playlist) => playlist.id == '$stamp')) {
      stamp++;
    }
    final id = '$stamp';
    final added = {for (final track in songs) track.path: track};
    tracks = [...tracks, ...added.values.where((track) => !_library.containsKey(track.path))];
    playlists = [
      ...playlists,
      LocalPlaylist(id: id, name: name.trim(), paths: added.keys.toList()),
    ];
    _touch('playlists');
    _persist();
    _notify();
    return id;
  }

  void deletePlaylist(String id) {
    playlists = playlists.where((playlist) => playlist.id != id).toList();
    _touch('playlists');
    _persist();
    _notify();
    onPlaylistDeleted?.call(id);
  }

  void addToPlaylist(String id, Track track) {
    if (!playlists.any((playlist) => playlist.id == id)) return;
    if (!_library.containsKey(track.path)) {
      tracks = [...tracks, track];
    }
    playlists = playlists
        .map(
          (playlist) => playlist.id == id
              ? playlist.withPaths({...playlist.paths, track.path}.toList())
              : playlist,
        )
        .toList();
    _touch('playlists');
    _persist();
    _notify();
  }

  void removeFromPlaylist(String id, Track track) {
    playlists = playlists
        .map(
          (playlist) => playlist.id == id
              ? playlist.withPaths(
                  playlist.paths.where((path) => path != track.path).toList(),
                )
              : playlist,
        )
        .toList();
    _touch('playlists');
    _persist();
    _notify();
  }

  List<Track> playlistTracks(LocalPlaylist playlist) => playlist.paths
      .map((path) => _library[path])
      .nonNulls
      .toList();

  /// 取消静音时回到的音量。
  double _unmuted = 75;
  double? _heldVolume;

  /// 开始和结束拖音量滑块。拖到头变成静音时，要记住的是拖之前的音量，不是快到头时的那一点点。
  void holdVolume() => _heldVolume = volume > 0 ? volume : null;
  void releaseVolume() => _heldVolume = null;

  void toggleMute() => setVolume(volume > 0 ? 0 : _unmuted);

  void setVolume(double value) {
    final next = value.clamp(0, 100).toDouble();
    if (next == 0 && volume > 0) _unmuted = _heldVolume ?? volume;
    volume = next;
    ++_fadeToken;
    _engineVolume = volume;
    unawaited(perform(() => engine.setVolume(volume)));
    _persist();
    _notify();
  }

  void setFadePlayback({bool? enabled, int? milliseconds}) {
    fadePlayback = enabled ?? fadePlayback;
    if (milliseconds != null) {
      fadeMilliseconds = milliseconds.clamp(50, 3000).toInt();
    }
    _persist();
    _notify();
  }

  void setRate(double value) {
    rate = value.clamp(0.5, 2);
    unawaited(perform(() => engine.setRate(rate)));
    _persist();
    _notify();
  }

  void setPreferredQuality(String quality) {
    preferredQuality = quality;
    unawaited(perform(() => engine.setPreferredQuality(quality)));
    _persist();
    _notify();
  }

  /// 缓冲太慢时能不能建议降低音质。B 站歌曲的音质由 B 站给，这里不提供切换。
  bool get canLowerQuality {
    final song = current?.online;
    return song != null && !isBiliSong(song) && preferredQuality != 'standard';
  }

  /// 换一档音质：正在放的这首马上从当前位置重新取。
  Future<void> switchQualityNow(String quality) async {
    if (quality == preferredQuality) return;
    setPreferredQuality(quality);
    if (current?.online == null || sessionPending) return;
    await playFrom(queue, queueIndex, position, play: engine.playing);
  }

  void setLyricPreferences({bool? translation, bool? twoLines}) {
    showTranslation = translation ?? showTranslation;
    doubleLyrics = twoLines ?? doubleLyrics;
    _persist();
    _notify();
  }

  Future<void> importPlaybackPreferences({
    double? speed,
    String? quality,
    bool? translation,
    bool? twoLines,
  }) async {
    if (!_storageReadable) {
      throw       MusicSearchException(tr('本地音乐库读取失败，未覆盖播放设置。'));
    }
    if (speed != null && (!speed.isFinite || speed < .5 || speed > 2)) {
      throw       FormatException(tr('播放速度无效。'));
    }
    if (speed != null) await engine.setRate(speed);
    if (quality != null) await engine.setPreferredQuality(quality);
    rate = speed ?? rate;
    preferredQuality = quality ?? preferredQuality;
    showTranslation = translation ?? showTranslation;
    doubleLyrics = twoLines ?? doubleLyrics;
    final write = _persist();
    _notify();
    await write;
  }

  void cycleRepeat() {
    setRepeatMode(
      RepeatMode.values[(repeat.index + 1) % RepeatMode.values.length],
    );
  }

  void setRepeatMode(RepeatMode mode) {
    repeat = mode;
    unawaited(perform(() => engine.setRepeatMode(repeat)));
    _persist();
    _notify();
  }

  /// 睡眠定时到了；视频不归这里管，靠它一起停。
  VoidCallback? onSleep;

  void setSleepTimer(Duration? duration) {
    _sleepTimer?.cancel();
    sleepDeadline = duration == null ? null : DateTime.now().add(duration);
    if (duration != null) {
      _sleepTimer = Timer(duration, () {
        sleepDeadline = null;
        unawaited(pause());
        onSleep?.call();
        _notify();
      });
    }
    _notify();
  }

  void dismissError() {
    _error = null;
    engine.clearError();
    _notify();
  }

  void _playbackChanged() {
    final track = sessionPending ? null : current;
    var changed = false;
    if (!sessionPending && track?.path != _lyricPath) {
      changed = true;
      _lyricPath = track?.path;
      _clearLyrics();
      lyricLoading = _lyricWaiting = track != null;
    }
    // 真的打开了再去取歌词、记历史：连点下一首时路过的不算
    if (track != null && !engine.loading) {
      if (_lyricWaiting) {
        _lyricWaiting = false;
        _error = null;
        changed = true;
        unawaited(_readLyrics(track));
      }
      if (playing && _historyPath != track.path) {
        changed = true;
        _historyPath = track.path;
        history = [
          track.path,
          ...history.where((path) => path != track.path),
        ].take(CloudLibrary.historyLimit).toList();
        _touch('history');
        _persist();
      }
    }
    final now = (engine.error, engine.loading);
    if (now != _reported) {
      _reported = now;
      changed = true;
    }
    if (changed) _notify();
  }

  Future<void> _readLyrics(Track track) async {
    final path = track.path;
    lyricLoading = true;
    var source = const SongLyric();
    try {
      final bili = track.online != null && isBiliSong(track.online!);
      final fixed = bili ? null : lyricFixes.correction(_lyricKey(track));
      String content;
      if (fixed != null) {
        content = fixed.encode();
      } else if (track.online != null) {
        content = await onlineSource?.lyrics(track.online!) ?? '';
      } else {
        final audio = await findFile(track);
        final file = File(paths.setExtension(audio ?? path, '.lrc'));
        content = audio != null && await file.exists() && await file.length() <= 2 * 1024 * 1024
            ? await decodeText(await file.readAsBytes())
            : '';
      }
      source = SongLyric.decode(content);
      // B 站视频的几个来源由 [NativeMusicCatalog] 排先后，别的歌官方没有才用生成的
      if (!bili && source.isEmpty) source = await generatedLyrics?.read(_lyricKey(track)) ?? source;
    } catch (_) {
      // 取不到就当没有歌词
    }
    // 等的时候用户可能已经保存了自己的修正
    if (_lyricPath != path || _disposed || !lyricLoading) return;
    _showLyrics(track, source);
  }

  void _clearLyrics() {
    lyrics = [];
    _plainLyrics = [];
    lyricSource = const SongLyric();
    lyricOffset = Duration.zero;
    lyricLoading = false;
  }

  void _showLyrics(Track track, SongLyric source) {
    lyricLoading = false;
    lyricSource = source;
    _plainLyrics = source.lines;
    lyricOffset = lyricFixes.offset(_lyricKey(track), _plainLyrics);
    lyrics = shiftLyrics(_plainLyrics, lyricOffset);
    _notify();
  }

  static String _lyricKey(Track track) => track.online?.key ?? track.path;

  /// 这首歌的歌词有了变化（刚生成好、刚删掉）：重新挑一遍。
  Future<void> refreshLyrics(String key) async {
    final track = current;
    if (track != null && _lyricKey(track) == key && _lyricPath == track.path && !lyricSaving) await _readLyrics(track);
  }

  /// 不要本机生成的这份了。
  Future<void> removeGeneratedLyrics(Track track) async {
    final key = _lyricKey(track);
    await generatedLyrics?.remove(key);
    if (lyricFixes.choice(key) == LyricChoice.generated) lyricFixes.clearChoice(key);
    await refreshLyrics(key);
  }

  /// B 站视频的歌词可以改字并共享；别的歌只能改本机生成的，也只存本机。
  bool get canEditLyrics =>
      canShareLyrics || lyricSource.origin == LyricOrigin.generated || lyricSource.origin == LyricOrigin.mine;

  /// 本站只收 B 站视频的歌词。
  bool get canShareLyrics {
    final song = current?.online;
    return song != null && isBiliSong(song) && onlineSource is LyricCorrections;
  }

  /// 整首提前或延后，正数是延后；记在本机，下次放这首还在。
  void setLyricOffset(Duration offset) {
    final track = current;
    if (track == null || _plainLyrics.isEmpty) return;
    lyricOffset = offset < -maxLyricOffset
        ? -maxLyricOffset
        : offset > maxLyricOffset
        ? maxLyricOffset
        : offset;
    lyricFixes.setOffset(_lyricKey(track), _plainLyrics, lyricOffset);
    lyrics = shiftLyrics(_plainLyrics, lyricOffset);
    _notify();
  }

  /// 正在唱这一句：把整首歌词对到现在。
  void alignLyricToNow(LyricLine line) =>
      setLyricOffset(lyricOffset + Duration(milliseconds: (position - line.time).inMilliseconds));

  /// 保存修正过的歌词。没能同步或共享时抛出原因，修正仍留在本机。
  Future<void> saveLyrics(Track track, List<LyricLine> lines, LyricSaveTo to) => _changeLyrics(track, (source) async {
    if (source == null) {
      final fixed = SongLyric.fromLines(lines, origin: LyricOrigin.mine, owned: true);
      lyricFixes.setCorrection(_lyricKey(track), fixed);
      return fixed;
    }
    try {
      return await source.saveLyrics(track.online!, lines, to);
    } catch (_) {
      if (_lyricPath == track.path && !_disposed) {
        _showLyrics(track, SongLyric.fromLines(lines, origin: LyricOrigin.mine, owned: true));
      }
      rethrow;
    }
  });

  /// 换一个歌词来源。那边没有歌词时返回 false，还用现在这份。
  Future<bool> chooseLyrics(Track track, LyricChoice choice) async {
    final source = onlineSource;
    final song = track.online;
    if (lyricLoading || lyricSaving || song == null || source is! LyricCorrections) return true;
    lyricLoading = true;
    _notify();
    try {
      final found = await (source as LyricCorrections).chooseLyrics(song, choice);
      if (found != null && _lyricPath == track.path && !_disposed) _showLyrics(track, found);
      return found != null;
    } finally {
      // 切歌后的「正在找歌词」是另一首的，不能动
      if (_lyricPath == track.path) lyricLoading = false;
      _notify();
    }
  }

  /// 撤回自己的修正，换回视频字幕、别人修正的或自动找的歌词。
  Future<void> withdrawLyrics(Track track) => _changeLyrics(track, (source) async {
    if (source != null) return source.withdrawLyrics(track.online!, lyricSource.origin);
    lyricFixes.setCorrection(_lyricKey(track), null);
    return null;
  });

  /// B 站视频由 [LyricCorrections] 来改，别的歌没有它，只动本机的。[change] 返回 null 就重新挑一遍。
  Future<void> _changeLyrics(Track track, Future<SongLyric?> Function(LyricCorrections? source) change) async {
    final song = track.online;
    final source = onlineSource;
    final corrections = song != null && isBiliSong(song) && source is LyricCorrections ? source as LyricCorrections : null;
    if (lyricSaving || corrections == null && song != null && isBiliSong(song)) return;
    lyricSaving = true;
    _notify();
    try {
      final lyric = await change(corrections);
      if (lyric == null) {
        if (_lyricPath == track.path && !_disposed) await _readLyrics(track);
      } else if (_lyricPath == track.path && !_disposed) {
        _showLyrics(track, lyric);
      }
    } finally {
      lyricSaving = false;
      _notify();
    }
  }

  Future<void> _persist() {
    if (!_storageReadable) return Future.value();
    if (_nextWrite case final queued?) return queued;
    final write = _nextWrite = _writes.then((_) {
      _nextWrite = null;
      // 退出时已经把最后的状态另外存了，见 dispose
      return _disposed ? null : store.write(snapshot.encode());
    });
    _writes = write.catchError((Object failure) {
      _error = tr('保存音乐库失败，请检查磁盘空间与访问权限。');
      _notify();
    });
    return write;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    if (_storageReadable) {
      final last = snapshot.encode();
      _writes = _writes.then((_) => store.write(last)).catchError((Object _) {});
    }
    _disposed = true;
    _sessionTimer?.cancel();
    _sleepTimer?.cancel();
    engine.removeListener(_playbackChanged);
    engine.dispose();
    downloads?.dispose();
    super.dispose();
  }
}
