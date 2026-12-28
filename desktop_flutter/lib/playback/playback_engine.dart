import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart' hide Track;

import '../diagnostics/crash_log.dart';
import '../diagnostics/mpv_logging.dart';
import '../domain/library.dart';
import '../domain/online_music.dart';
import '../i18n/tr.dart';
import 'buffer_speed.dart';
import 'queued_engine.dart';
import 'sound_handoff.dart';

enum RepeatMode { sequential, loop, single, shuffle }

class _Signal extends ChangeNotifier {
  void fire() => notifyListeners();
}

abstract class PlaybackEngine extends ChangeNotifier {
  bool get playing;
  bool get buffering;

  /// 正在打开刚选中的那首：[index] 已经是它，[playing] 说的是打开以后要不要放。
  bool get loading => false;
  Duration get position;

  /// 比 [position] 更准的当前位置，和视频换声音时对齐用。
  Duration get livePosition => position;
  Duration get duration;

  /// 已经缓冲到哪里；不知道时是零。
  Duration get buffered => Duration.zero;

  /// 缓冲时的下载速度（字节/秒）；不在缓冲或不知道时是 null。
  int? get bufferSpeed => null;
  int get index;
  String? get currentPath;

  /// 选中的那首；null 是内核自己说不清，按 [index] 和 [currentPath] 去找。
  Track? get currentTrack => null;
  String? get error;

  /// 用户看过错误了。
  void clearError() {}

  /// The resolved source for the current track, including the actual quality
  /// returned by the music platform (which may be lower than requested).
  ResolvedAudio? get currentAudio => null;

  /// 有事要告诉用户、但不算出错，比如跳过了一首放不了的。
  void Function(String message)? onNotice;

  /// 本地歌曲现在在哪个文件，这台设备上没有就是 null；没给的话就用歌曲自己的路径。
  Future<String?> Function(Track track)? findFile;

  /// 放完或放不了时要不要自己换下一首；和视频换声音的途中不行。
  bool keepGoing = true;

  final _status = _Signal();
  Object? _seen;

  /// 只在状态变了时通知：换歌、播放暂停、缓冲、时长、出错。直接听引擎的话，进度走动每秒会通知十几二十次，
  /// 只有画进度的地方才需要。
  Listenable get status => _status;

  /// 子类自己的状态，变了也算 [status] 变了。
  @protected
  Object? get extraStatus => null;

  @override
  void notifyListeners() {
    final now = (playing, buffering, loading, duration, index, currentPath, currentAudio, error, extraStatus);
    if (now != _seen) {
      _seen = now;
      _status.fire();
    }
    super.notifyListeners();
  }

  /// [start] 要在这里给，不能打开之后再 [seek]：那时文件多半还没加载完，跳转会被丢掉，变成从头放。
  ///
  /// 放不了时，[skip] 就接着找列表里下一首能放的，否则抛出原因、还放原来的。
  Future<void> open(
    List<Track> tracks,
    int index, {
    bool play = true,
    Duration start = Duration.zero,
    bool skip = false,
  });

  /// 用户又点了别的：正在打开的那首不用等了。
  void giveUp() {}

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

  @override
  void dispose() {
    _status.dispose();
    super.dispose();
  }
}

class MediaKitEngine extends QueuedEngine {
  MediaKitEngine({OnlineAudioSource? onlineSource, Player? player}) : super(source: onlineSource) {
    _player =
        player ??
        Player(
          configuration: const PlayerConfiguration(
            title: 'NekoPlayer',
            logLevel: mpvLogConfigurationLevel,
          ),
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
        _clock.update(value);
        notifyListeners();
      }),
      _player.stream.duration.listen((value) {
        _duration = value;
        notifyListeners();
      }),
      _player.stream.completed.listen((completed) {
        if (completed) ended();
      }),
      _player.stream.error.listen(_onError),
      attachMpvLog(_player, 'mpv'),
    ]);
  }

  /// 打开一首最多等多久。
  static const _patience = Duration(seconds: 20);

  late final Player _player;
  final _clock = PositionClock();
  late final BufferSpeed _speed;
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  bool _loaded = false;
  bool _complained = false;
  bool _playing = false;
  bool _buffering = false;
  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  Duration _buffered = Duration.zero;
  double _rate = 1;

  void _watchSpeed() => _speed.watching = _playing && _buffering;

  @override
  bool get loaded => _loaded;
  @override
  bool get corePlaying => _playing;
  @override
  bool get coreBuffering => _buffering;
  @override
  Duration get corePosition => _position;
  @override
  Duration get coreLivePosition => _clock.read(moving: _playing && !_buffering, rate: _rate);
  @override
  Duration get coreDuration => _duration;
  @override
  Duration get coreBuffered => _buffered;
  @override
  int? get bufferSpeed => _speed.value;
  @override
  String get troubleMessage => tr('音频无法播放，请检查网络、文件与播放设备。');

  @override
  Future<void> load(ResolvedAudio audio, Opening opening) async {
    _loaded = false;
    _complained = false;
    final start = opening.start;
    await _player.open(
      Media(audio.uri.toString(), httpHeaders: audio.headers, start: start > Duration.zero ? start : null),
      play: false,
    );
    _position = start;
    _clock.update(start);
    _duration = Duration.zero;
    _buffered = Duration.zero;
    await opening.until(_opened(opening));
    _loaded = true;
    if (opening.play) await _player.play();
  }

  /// 等 mpv 真的打开。连不上、地址失效、文件坏了时，它会一直说在缓冲，得自己去看。
  Future<void> _opened(Opening opening) async {
    final clock = Stopwatch()..start();
    while (_player.state.duration == Duration.zero && _player.state.tracks.audio.length <= 2) {
      if (disposed || opening.cancelled) return;
      if (_complained && await _idle()) {
        throw MusicSearchException(tr('音频无法播放，请确认文件可访问且格式受支持。'));
      }
      if (clock.elapsed > _patience) {
        await _player.stop();
        throw MusicSearchException(tr('音源一直没有回应，请稍后重试。'));
      }
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
  }

  /// mpv 手里没有文件。
  Future<bool> _idle() async => await _property('idle-active') == 'yes';

  Future<String> _property(String name) async {
    final native = _player.platform;
    return native is NativePlayer ? native.getProperty(name) : '';
  }

  /// mpv 报错不一定要紧，断一下多半会自己连上；连文件都放掉了才是真的放不下去了。
  void _onError(String message) {
    CrashLog.error('mpv', 'playback error: $message');
    _complained = true;
    if (!_loaded || loading) return;
    Timer(const Duration(milliseconds: 200), () async {
      if (disposed || loading || !_loaded || !await _idle()) return;
      _loaded = false;
      ended(MusicSearchException(troubleMessage));
    });
  }

  /// 断网时 mpv 重连几次就说「放完了」：离结尾还远、文件也没读完，就是断了。
  @override
  Future<Object?> whyStopped() async {
    if (_duration - _position < const Duration(seconds: 5)) return null;
    final read = int.tryParse(await _property('stream-pos'));
    final size = int.tryParse(await _property('stream-end'));
    if (read != null && size != null && read >= size * .98) return null;
    return MusicSearchException(troubleMessage);
  }

  @override
  Future<void> unload() async {
    _loaded = false;
    await _player.stop();
    _playing = false;
    _position = Duration.zero;
    _duration = Duration.zero;
    _buffered = Duration.zero;
  }

  /// 不排队的命令：关掉以后不再理会，也不让关到一半的播放器抛错。
  Future<void> _direct(String name, Future<void> Function() action) async {
    if (disposed) return;
    try {
      await action();
    } catch (failure, stack) {
      CrashLog.error('playback', 'Player command $name failed', error: failure, stack: stack);
      if (!disposed) rethrow;
    }
  }

  @override
  Future<void> setPlaying(bool play) => _direct('play', play ? _player.play : _player.pause);
  @override
  Future<void> seekTo(Duration position) => _player.seek(position);
  @override
  Future<void> setVolume(double value) => _direct('volume', () => _player.setVolume(value));
  @override
  Future<void> setRate(double value) => _direct('rate', () async {
    await _player.setRate(value);
    _rate = value;
  });

  @override
  void dispose() {
    disposed = true;
    giveUp();
    _speed.dispose();
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    // Let the in-flight command finish before libmpv is torn down.
    unawaited(
      settled.then((_) => _player.dispose()).catchError(
        (Object failure, StackTrace stack) =>
            CrashLog.error('playback', 'Player dispose failed', error: failure, stack: stack),
      ),
    );
    super.dispose();
  }
}
