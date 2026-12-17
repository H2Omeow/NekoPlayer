import '../i18n/tr.dart';
import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' hide Track;

import '../diagnostics/crash_log.dart';
import '../diagnostics/mpv_logging.dart';
import '../domain/library.dart';
import '../domain/online_music.dart';
import 'buffer_speed.dart';
import 'resolving_queue.dart';

enum RepeatMode { sequential, loop, single, shuffle }

abstract class PlaybackEngine extends ChangeNotifier {
  bool get playing;
  bool get buffering;
  Duration get position;
  Duration get duration;

  /// 已经缓冲到哪里；不知道时是零。
  Duration get buffered => Duration.zero;

  /// 缓冲时的下载速度（字节/秒）；不在缓冲或不知道时是 null。
  int? get bufferSpeed => null;
  int get index;
  String? get currentPath;
  String? get error;

  /// The resolved source for the current track, including the actual quality
  /// returned by the music platform (which may be lower than requested).
  ResolvedAudio? get currentAudio => null;

  Future<void> open(List<Track> tracks, int index, {bool play = true});
  Future<void> replaceQueue(List<Track> tracks, int index) async {
    throw UnsupportedError('Queue editing is unavailable');
  }

  Future<void> clearQueue() async {
    throw UnsupportedError('Queue clearing is unavailable');
  }

  Future<void> toggle();
  Future<void> pause();
  Future<void> next();
  Future<void> previous();
  Future<void> seek(Duration position);
  Future<void> setVolume(double value);
  Future<void> setRate(double value);
  Future<void> setRepeatMode(RepeatMode mode);
  Future<void> setPreferredQuality(String quality) async {}
}

class MediaKitEngine extends PlaybackEngine {
  MediaKitEngine({OnlineAudioSource? onlineSource}) {
    _player = Player(
      configuration: const PlayerConfiguration(
        title: 'NekoPlayer',
        logLevel: mpvLogConfigurationLevel,
      ),
    );
    _queue = ResolvingQueue(
      source: onlineSource,
      load: (uri) async {
        if (_disposed) return;
        await _player.open(Media(uri.toString()), play: false);
      },
      loadAudio: (audio) async {
        if (_disposed) return;
        await _player.open(
          Media(audio.uri.toString(), httpHeaders: audio.headers),
          play: false,
        );
      },
    );
    _speed = BufferSpeed(_player)..addListener(notifyListeners);
    _subscriptions.addAll([
      _player.stream.playing.listen((value) {
        _playing = value;
        _watchSpeed();
        notifyListeners();
      }),
      _player.stream.buffering.listen((value) {
        _buffering = value;
        _watchSpeed();
        notifyListeners();
      }),
      _player.stream.buffer.listen((value) {
        _buffered = value;
        notifyListeners();
      }),
      _player.stream.position.listen((value) {
        _position = value;
        notifyListeners();
      }),
      _player.stream.duration.listen((value) {
        _duration = value;
        notifyListeners();
      }),
      _player.stream.completed.listen((completed) {
        if (completed) {
          unawaited(_serialize(() => _advance(1, automatic: true)));
        }
      }),
      _player.stream.error.listen((value) {
        CrashLog.error('mpv', 'playback error: $value');
        _error = tr('音频无法播放，请确认文件可访问且格式受支持。');
        notifyListeners();
      }),
      attachMpvLog(_player, 'mpv'),
    ]);
  }

  late final Player _player;
  late final BufferSpeed _speed;

  void _watchSpeed() => _speed.watching = _playing && _buffering;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  late final ResolvingQueue _queue;
  Future<void> _commands = Future.value();
  bool _disposed = false;

  Future<void> _serialize(Future<void> Function() action) {
    final command = _commands.then((_) async {
      if (!_disposed) await action();
    });
    _commands = command.catchError((Object failure, StackTrace stack) {
      CrashLog.error(
        'playback',
        'Playback command failed',
        error: failure,
        stack: stack,
      );
      if (_disposed) return;
      _error = failure is MusicSearchException
          ? failure.message
          : tr('音频无法播放，请检查网络、文件与播放设备。');
      notifyListeners();
    });
    return command;
  }

  Future<void> _activate({bool play = true}) async {
    if (_disposed) return;
    _index = _queue.index;
    _currentPath = _queue.current?.path;
    _position = Duration.zero;
    _duration = Duration.zero;
    _buffered = Duration.zero;
    _error = null;
    notifyListeners();
    if (play) await _player.play();
  }

  Future<void> _advance(int direction, {bool automatic = false}) async {
    if (await _queue.advance(direction, automatic: automatic)) {
      await _activate();
    }
  }

  bool _playing = false;
  bool _buffering = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffered = Duration.zero;
  int _index = 0;
  String? _currentPath;
  String? _error;

  @override
  bool get playing => _playing;
  @override
  bool get buffering => _buffering;
  @override
  Duration get position => _position;
  @override
  Duration get duration => _duration;
  @override
  Duration get buffered => _buffered;
  @override
  int? get bufferSpeed => _speed.value;
  @override
  int get index => _index;
  @override
  String? get currentPath => _currentPath;
  @override
  ResolvedAudio? get currentAudio => _queue.currentAudio;
  @override
  String? get error => _error;

  @override
  Future<void> open(List<Track> tracks, int index, {bool play = true}) =>
      _serialize(() async {
        if (index < 0 || index >= tracks.length) return;
        await _queue.open(tracks, index);
        await _activate(play: play);
      });

  @override
  Future<void> replaceQueue(List<Track> tracks, int index) =>
      _serialize(() async {
        _queue.replace(tracks, index);
        _index = index;
        notifyListeners();
      });

  @override
  Future<void> clearQueue() => _serialize(() async {
    await _player.stop();
    _queue.clear();
    _index = 0;
    _currentPath = null;
    _position = Duration.zero;
    _duration = Duration.zero;
    _playing = false;
    notifyListeners();
  });

  /// Direct (unqueued) command that is dropped once disposed and never throws
  /// from a torn-down native player.
  Future<void> _direct(String name, Future<void> Function() action) async {
    if (_disposed) return;
    try {
      await action();
    } catch (failure, stack) {
      CrashLog.error(
        'playback',
        'Player command $name failed',
        error: failure,
        stack: stack,
      );
      if (!_disposed) rethrow;
    }
  }

  @override
  Future<void> toggle() => _direct('toggle', _player.playOrPause);
  @override
  Future<void> pause() => _direct('pause', _player.pause);
  @override
  Future<void> next() => _serialize(() => _advance(1));
  @override
  Future<void> previous() => _serialize(() => _advance(-1));
  @override
  Future<void> seek(Duration position) =>
      _serialize(() => _player.seek(position));
  @override
  Future<void> setVolume(double value) =>
      _serialize(() => _player.setVolume(value));
  @override
  Future<void> setRate(double value) =>
      _serialize(() => _player.setRate(value));
  @override
  Future<void> setRepeatMode(RepeatMode mode) async {
    _queue.repeat = mode;
  }

  @override
  Future<void> setPreferredQuality(String quality) async {
    _queue.preferredQuality = quality;
  }

  @override
  void dispose() {
    _disposed = true;
    _speed.dispose();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    // Let the in-flight command finish before libmpv is torn down.
    unawaited(
      _commands.then((_) => _player.dispose()).catchError((
        Object failure,
        StackTrace stack,
      ) {
        CrashLog.error(
          'playback',
          'Player dispose failed',
          error: failure,
          stack: stack,
        );
      }),
    );
    super.dispose();
  }
}
