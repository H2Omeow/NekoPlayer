import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../diagnostics/crash_log.dart';
import '../domain/library.dart';
import '../domain/local_media.dart';
import '../domain/online_music.dart';
import '../i18n/tr.dart';
import 'playback_engine.dart';

/// 歌单里的本地歌曲，这台设备上没有它的文件。
class LocalFileMissing extends AudioUnavailableException {
  LocalFileMissing() : super(tr('这台电脑上没有这个文件。扫描本机找到它以后就能放。'));
}

/// 用户不等正在打开的这首了。
class OpeningCancelled implements Exception {
  const OpeningCancelled();
}

/// 正在打开的一首。
class Opening {
  Opening(this.start, this.play);

  /// 从哪里开始。
  final Duration start;

  /// 打开以后要不要放；等的时候用户可以改主意。
  bool play;

  final _cancelled = Completer<void>();
  bool get cancelled => _cancelled.isCompleted;
  void cancel() {
    if (!cancelled) _cancelled.complete();
  }

  /// 等 [work] 的结果；用户不等了就抛出 [OpeningCancelled]。
  Future<T> until<T>(Future<T> work) =>
      Future.any([work, _cancelled.future.then((_) => throw const OpeningCancelled())]);
}

typedef _Stopped = ({Duration at, Duration length});

/// 两个播放内核共用的部分：播放列表、换歌，以及一首放不了时怎么办。
///
/// 选中哪首（[index]）马上就换，界面跟着它走；声音等 [load] 真的打开了才换。内核只管手里那一首，
/// 它的状态由 `core` 开头的那几个给出。
abstract class QueuedEngine extends PlaybackEngine {
  QueuedEngine({this.source, Random? random}) : _random = random ?? Random();

  /// 连着这么多首都取不到，多半是断网了，不再往后试。
  static const unreachableLimit = 3;
  static const _trailLimit = 200;

  final OnlineAudioSource? source;
  final Random _random;

  List<Track> _tracks = const [];
  int _index = 0;
  RepeatMode _repeat = RepeatMode.sequential;
  String _quality = 'exhigh';
  ResolvedAudio? _audio;
  Opening? _opening;
  String? _error;

  /// 内核里没有选中的这首（还在打开、打不开、列表放完了）时，从哪里开始放、有多长。
  _Stopped? _stopped;

  /// 上次断在哪里。接上以后又停在同一处，说明不是网络的问题。
  Duration? _cutAt;

  /// 随机播放：这一轮放过的，和按「上一首」退回去的路。
  final Set<String> _heard = {};
  final List<String> _trail = [];

  Future<void> _commands = Future.value();

  @protected
  bool disposed = false;

  // ---- 内核 ----

  /// 打开 [audio]，停在（或放着）[Opening.start]。真的能放了才返回，打不开就抛出原因。
  @protected
  Future<void> load(ResolvedAudio audio, Opening opening);

  /// 把手里的歌放掉。
  @protected
  Future<void> unload();

  /// 手里还有没有打开着的歌；换歌失败时靠它知道原来那首还在不在。
  @protected
  bool get loaded;
  @protected
  bool get corePlaying;
  @protected
  bool get coreBuffering;
  @protected
  Duration get corePosition;
  @protected
  Duration get coreLivePosition => corePosition;
  @protected
  Duration get coreDuration;
  @protected
  Duration get coreBuffered;
  @protected
  Future<void> setPlaying(bool play);
  @protected
  Future<void> seekTo(Duration position);

  /// 说不清为什么放不了时的说法。
  @protected
  String get troubleMessage;

  /// 手里这首停下来以后问一次：是真的放完了（null），还是断了。
  @protected
  Future<Object?> whyStopped() async => null;

  /// 手里的歌要放掉了，记着放到哪，再点播放时从那里重新打开。
  @protected
  void halt() => _stopped ??= (at: corePosition, length: coreDuration);

  /// 手里这首停下来了：放完了，或者放不下去了（[reason]）。
  @protected
  void ended([Object? reason]) {
    final audio = _audio;
    unawaited(serialize(() => _afterEnd(audio, reason)).catchError((Object _) {}));
  }

  Future<void> _afterEnd(ResolvedAudio? audio, Object? reason) async {
    // 排队的时候已经换歌了
    if (audio == null || !identical(audio, _audio) || _stopped != null) return;
    final at = corePosition, length = coreDuration;
    if (!keepGoing) {
      _stopped = (at: at, length: length);
      notifyListeners();
      return;
    }
    if (audio.uri.scheme != 'file') reason ??= await whyStopped();
    if (reason != null) {
      // 断网，或者地址过期了：换个新地址从断的地方接着放
      final cut = _cutAt;
      final again = cut != null && (at - cut).abs() < const Duration(seconds: 1);
      await _go(_tracks, _index, start: at, automatic: true, failure: again ? reason : null);
      _cutAt = at;
      return;
    }
    final next = _after(_index, 1, automatic: true);
    if (next != null) return _go(_tracks, next, automatic: true);
    _stopped = (at: Duration.zero, length: length);
    notifyListeners();
  }

  // ---- 换歌 ----

  /// 放 [tracks] 的第 [index] 首。放不了时，[skip] 就找下一首能放的，都放不了才抛出原因。
  ///
  /// 失败以后停在哪里：[automatic]（没有人点，是自己接着放的）停在没放成的那首，点一下播放就再试；
  /// 用户点的回到原来那首，它要是还在放就一直没停过。
  ///
  /// [failure] 是已经知道 [index] 放不了，直接找后面的。
  Future<void> _go(
    List<Track> tracks,
    int index, {
    Duration start = Duration.zero,
    bool play = true,
    bool skip = true,
    bool automatic = false,
    int direction = 1,
    Object? failure,
  }) async {
    final before = (tracks: _tracks, index: _index, at: position, length: duration);
    final held = _stopped == null && loaded;
    final left = currentPath;
    _tracks = tracks;
    (int, Object, StackTrace)? first;
    final failed = <int>{};
    var missing = 0;
    var unreachable = 0;
    var trying = index;
    StackTrace trace = StackTrace.empty;
    while (true) {
      if (failure == null) {
        final opening = Opening(first == null ? start : Duration.zero, play);
        try {
          await _open(trying, opening, tracks[trying].path == left ? before.length : Duration.zero);
          if (direction > 0 && left != null && left != currentPath) {
            _trail.add(left);
            if (_trail.length > _trailLimit) _trail.removeAt(0);
          }
          if (first != null) _tellSkipped(tracks[first.$1], failed.length, missing: missing == failed.length);
          return;
        } on OpeningCancelled {
          if (disposed) return;
          // 停在选中的这首，后面的命令接着来；原来那首不能在后面接着响
          if (loaded) await setPlaying(false);
          notifyListeners();
          return;
        } catch (error, stack) {
          failure = error;
          trace = stack;
          play = opening.play;
        }
      }
      if (disposed) return;
      CrashLog.warn('playback', 'Cannot play ${tracks[trying].online?.key ?? 'a local file'}: $failure');
      first ??= (trying, failure, trace);
      failed.add(trying);
      if (failure is! AudioUnavailableException) unreachable++;
      if (failure is LocalFileMissing) missing++;
      failure = null;
      final next = skip && play && unreachable < unreachableLimit
          ? _after(trying, direction, automatic: automatic, failed: failed)
          : null;
      if (next == null || failed.contains(next)) break;
      trying = next;
    }
    if (automatic) {
      _index = first.$1;
      _stopped = (at: start, length: tracks[first.$1].path == left ? before.length : Duration.zero);
      if (loaded) await setPlaying(false);
    } else {
      _tracks = before.tracks;
      _index = before.index;
      _stopped = held && loaded ? null : (at: before.at, length: before.length);
    }
    final (at, reason, stack) = first;
    Error.throwWithStackTrace(
      MusicSearchException(tr('「{title}」放不了：{reason}', {'title': tracks[at].title, 'reason': _describe(reason)})),
      stack,
    );
  }

  /// [length] 是已经知道的时长（同一首重新打开时）。
  Future<void> _open(int index, Opening opening, Duration length) async {
    final track = _tracks[index];
    _opening = opening;
    _index = index;
    _stopped = (at: opening.start, length: length);
    _cutAt = null;
    _error = null;
    notifyListeners();
    try {
      final audio = await opening.until(_resolve(track));
      await load(audio, opening);
      if (opening.cancelled) throw const OpeningCancelled();
      _audio = audio;
    } finally {
      _opening = null;
    }
    _stopped = null;
    _heard.add(track.path);
    notifyListeners();
  }

  Future<ResolvedAudio> _resolve(Track track) async {
    final song = track.online;
    if (song == null) {
      final find = findFile;
      final path = find != null
          ? await find(track)
          : await File(track.path).exists()
          ? track.path
          : null;
      if (path != null) return ResolvedAudio(Uri.file(path), '');
      if (LocalMedia.isKey(track.path)) throw LocalFileMissing();
      throw AudioUnavailableException(tr('文件已移动或删除，请重新导入。'));
    }
    final source = this.source;
    if (source == null) throw MusicSearchException(tr('在线播放服务未初始化。'));
    return source.resolve(song, preferred: _quality);
  }

  /// [from] 之后（[direction] 是负数时是之前）该放第几首；没有了是 null。[failed] 里的放不了，不再选。
  int? _after(int from, int direction, {bool automatic = false, Set<int> failed = const {}}) {
    if (_tracks.isEmpty) return null;
    if (automatic && _repeat == RepeatMode.single) return from;
    if (_repeat == RepeatMode.shuffle && _tracks.length > 1) {
      bool open(int index) => index != from && !failed.contains(index);
      while (direction < 0 && _trail.isNotEmpty) {
        final path = _trail.removeLast();
        final index = _tracks.indexWhere((track) => track.path == path);
        if (index >= 0 && open(index)) return index;
      }
      final all = [for (var index = 0; index < _tracks.length; index++) if (open(index)) index];
      var fresh = all.where((index) => !_heard.contains(_tracks[index].path)).toList();
      if (fresh.isEmpty) {
        // 都放过一遍了，重新开始
        _heard.clear();
        fresh = all;
      }
      return fresh.isEmpty ? null : fresh[_random.nextInt(fresh.length)];
    }
    final next = from + direction;
    if (next >= 0 && next < _tracks.length) return next;
    return automatic && _repeat == RepeatMode.sequential ? null : next % _tracks.length;
  }

  void _tellSkipped(Track track, int count, {bool missing = false}) => onNotice?.call(
    missing
        ? count == 1
              ? tr('「{title}」不在这台电脑上，已跳过', {'title': track.title})
              : tr('「{title}」等 {count} 首不在这台电脑上，已跳过', {'title': track.title, 'count': count})
        : count == 1
        ? tr('「{title}」放不了，已换到下一首', {'title': track.title})
        : tr('「{title}」等 {count} 首放不了，已跳过', {'title': track.title, 'count': count}),
  );

  String _describe(Object failure) => failure is MusicSearchException ? failure.message : troubleMessage;

  /// 一个一个来；失败了记下原因给界面看，再抛给调用的人。
  @protected
  Future<void> serialize(Future<void> Function() action) {
    final command = _commands.then((_) async {
      if (disposed) return;
      try {
        await action();
      } catch (failure, stack) {
        if (disposed) return;
        if (failure is! MusicSearchException) {
          CrashLog.error('playback', 'Playback command failed', error: failure, stack: stack);
        }
        _error = _describe(failure);
        notifyListeners();
        rethrow;
      }
    });
    _commands = command.catchError((Object _) {});
    return command;
  }

  /// 排在前面的命令都做完。
  @protected
  Future<void> get settled => _commands;

  // ---- 给外面用的 ----

  @override
  bool get loading => _opening != null;
  @override
  bool get playing => _opening?.play ?? (_stopped == null && corePlaying);
  @override
  bool get buffering => loading || _stopped == null && coreBuffering;
  @override
  Duration get position => _stopped?.at ?? corePosition;
  @override
  Duration get livePosition => _stopped?.at ?? coreLivePosition;
  @override
  Duration get duration => _stopped?.length ?? coreDuration;
  @override
  Duration get buffered => _stopped == null ? coreBuffered : Duration.zero;
  @override
  int get index => _index;
  @override
  String? get currentPath => _tracks.isEmpty ? null : _tracks[_index].path;
  @override
  ResolvedAudio? get currentAudio => _stopped == null ? _audio : null;
  @override
  Track? get currentTrack => _tracks.isEmpty ? null : _tracks[_index];
  @override
  String? get error => _error;

  @override
  void clearError() {
    if (_error == null) return;
    _error = null;
    notifyListeners();
  }

  @override
  void giveUp() => _opening?.cancel();

  @override
  Future<void> open(
    List<Track> tracks,
    int index, {
    bool play = true,
    Duration start = Duration.zero,
    bool skip = false,
  }) => serialize(() async {
    if (index < 0 || index >= tracks.length) return;
    await _go(List.of(tracks), index, start: start < Duration.zero ? Duration.zero : start, play: play, skip: skip);
  });

  @override
  Future<void> next() => _step(1);
  @override
  Future<void> previous() => _step(-1);

  Future<void> _step(int direction) => serialize(() async {
    final next = _after(_index, direction);
    if (next != null) await _go(_tracks, next, direction: direction);
  });

  @override
  Future<void> toggle() => _setPlaying(!playing);
  @override
  Future<void> pause() => _setPlaying(false);

  Future<void> _setPlaying(bool play) async {
    if (disposed || _tracks.isEmpty) return;
    if (_opening case final opening?) {
      opening.play = play;
      notifyListeners();
    } else if (_stopped case final stopped?) {
      if (play) await serialize(() => _go(_tracks, _index, start: stopped.at, automatic: true));
    } else {
      await setPlaying(play);
    }
  }

  @override
  Future<void> seek(Duration position) => serialize(() async {
    final target = position < Duration.zero ? Duration.zero : position;
    if (_stopped case final stopped?) {
      _stopped = (at: target, length: stopped.length);
    } else {
      final play = playing;
      try {
        await seekTo(target);
      } catch (_) {
        if (_audio?.uri.scheme == 'file') rethrow;
        // 地址可能过期了，换个新的
        await _go(_tracks, _index, start: target, play: play, skip: false, automatic: true);
      }
    }
    notifyListeners();
  });

  @override
  Future<void> replaceQueue(List<Track> tracks, int index) => serialize(() async {
    if (index < 0 || index >= tracks.length || currentPath != tracks[index].path) {
      throw ArgumentError('Queue edits must preserve the currently playing track');
    }
    _tracks = List.of(tracks);
    _index = index;
    notifyListeners();
  });

  @override
  Future<void> clearQueue() {
    giveUp();
    return serialize(() async {
      await unload();
      _tracks = const [];
      _index = 0;
      _audio = null;
      _stopped = null;
      _error = null;
      _trail.clear();
      notifyListeners();
    });
  }

  @override
  Future<void> setRepeatMode(RepeatMode mode) async => _repeat = mode;
  @override
  Future<void> setPreferredQuality(String quality) async => _quality = quality;
}
