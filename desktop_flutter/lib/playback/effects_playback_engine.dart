import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../domain/audio_effects.dart';
import '../domain/library.dart';
import '../domain/online_music.dart';
import '../i18n/tr.dart';
import 'dsp_playback_engine.dart';
import 'playback_engine.dart';

class EffectsPlaybackEngine extends PlaybackEngine {
  EffectsPlaybackEngine({
    OnlineAudioSource? onlineSource,
    PlaybackEngine? normal,
    DspPlaybackEngine? professional,
    Future<String?> Function()? readSettings,
    Future<void> Function(String)? writeSettings,
  }) : normal = normal ?? MediaKitEngine(onlineSource: onlineSource),
       professional =
           professional ?? DspPlaybackEngine(onlineSource: onlineSource),
       _readSettings =
           readSettings ??
           (() => SharedPreferencesAsync().getString(
             'nekoplayer.flutter.effects.v1',
           )),
       _writeSettings =
           writeSettings ??
           ((value) => SharedPreferencesAsync().setString(
             'nekoplayer.flutter.effects.v1',
             value,
           )) {
    this.normal.addListener(_changed);
    this.professional.addListener(_changed);
  }
  final PlaybackEngine normal;
  final DspPlaybackEngine professional;
  final Future<String?> Function() _readSettings;
  final Future<void> Function(String) _writeSettings;
  AudioEffects effects = const AudioEffects();
  PlaybackEngine get active => effects.enabled ? professional : normal;
  List<Track> _tracks = [];
  bool _disposed = false;
  bool changing = false;
  String? effectsError;
  bool _settingsReadable = true;
  @override
  Object? get extraStatus => (changing, effects, effectsError);
  Future<void> _writes = Future.value();
  Future<void> _commands = Future.value();

  /// 换内核和换歌一个一个来，不然原来的内核会在后面接着响。
  Future<void> _inOrder(Future<void> Function() action) {
    final command = _commands.then((_) async {
      if (!_disposed) await action();
    });
    _commands = command.catchError((Object _) {});
    return command;
  }

  Future<void> initializeEffects() async {
    try {
      final raw = await _readSettings();
      if (raw != null) {
        effects = AudioEffects.fromJson(
          jsonDecode(raw) as Map<String, dynamic>,
        ).copyWith(enabled: false);
        professional.configure(effects);
      }
    } catch (_) {
      _settingsReadable = false;
      effectsError = tr('音效设置读取失败，已保留原配置；本次修改不覆盖它。');
    }
  }

  Future<void> configure(AudioEffects next) async {
    if (changing || _disposed) return;
    changing = true;
    effectsError = null;
    notifyListeners();
    final previous = effects;
    try {
      await _inOrder(() => _apply(next, previous));
    } catch (_) {
      professional.configure(previous);
      effectsError = tr('音效切换失败，已保留原播放模式。请确认同架构解码组件完整，且音频设备可用。');
    } finally {
      changing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _apply(AudioEffects next, AudioEffects previous) async {
    final old = active;
    final target = next.enabled ? professional : normal;
    final wasPlaying = old.playing;
    final offset = old.position;
    final selected = old.index;
    professional.configure(next);
    if (next.enabled != previous.enabled && _tracks.isNotEmpty) {
      await old.pause();
      try {
        await target.open(_tracks, selected, play: false, start: offset);
        if (wasPlaying) await target.toggle();
      } catch (_) {
        if (next.enabled) {
          await professional.stop();
        } else {
          await normal.pause();
        }
        if (wasPlaying && !old.playing) await old.toggle();
        rethrow;
      }
    }
    effects = next;
    if (!next.enabled && previous.enabled) await professional.stop();
    if (!_settingsReadable) return;
    final encoded = jsonEncode(effects.toJson());
    final write = _writes.then((_) => _writeSettings(encoded));
    _writes = write.catchError((Object _) {});
    try {
      await write;
    } catch (_) {
      effectsError = tr('音效已应用，但设置保存失败。');
    }
  }

  Future<void> importParameters(AudioEffects imported) async {
    if (!_settingsReadable || changing || _disposed) {
      throw StateError(tr('音效设置不可写或正在切换，未导入。'));
    }
    final snapshot = AudioEffects.fromJson(imported.toJson());
    await configure(snapshot.copyWith(enabled: effects.enabled));
    if (effectsError != null) throw StateError(effectsError!);
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  @override
  bool get playing => active.playing;
  @override
  bool get buffering => changing || active.buffering;
  @override
  bool get loading => active.loading;
  @override
  Duration get position => active.position;
  @override
  Duration get livePosition => active.livePosition;
  @override
  Duration get duration => active.duration;
  @override
  Duration get buffered => active.buffered;
  @override
  int? get bufferSpeed => active.bufferSpeed;
  @override
  int get index => active.index;
  @override
  String? get currentPath => active.currentPath;
  @override
  Track? get currentTrack => active.currentTrack;
  @override
  ResolvedAudio? get currentAudio => active.currentAudio;
  @override
  String? get error => active.error;
  @override
  void clearError() => active.clearError();

  @override
  set onNotice(void Function(String message)? value) {
    super.onNotice = value;
    normal.onNotice = value;
    professional.onNotice = value;
  }

  @override
  set findFile(Future<String?> Function(Track track)? value) {
    super.findFile = value;
    normal.findFile = value;
    professional.findFile = value;
  }

  @override
  set keepGoing(bool value) {
    super.keepGoing = value;
    normal.keepGoing = value;
    professional.keepGoing = value;
  }

  @override
  Future<void> open(
    List<Track> tracks,
    int index, {
    bool play = true,
    Duration start = Duration.zero,
    bool skip = false,
  }) => _inOrder(() async {
    await active.open(tracks, index, play: play, start: start, skip: skip);
    _tracks = List.of(tracks);
  });

  @override
  void giveUp() => active.giveUp();

  @override
  Future<void> replaceQueue(List<Track> tracks, int index) => _inOrder(() async {
    await active.replaceQueue(tracks, index);
    _tracks = List.of(tracks);
  });

  @override
  Future<void> clearQueue() {
    giveUp();
    return _inOrder(() async {
      await normal.clearQueue();
      await professional.clearQueue();
      _tracks = [];
    });
  }

  /// 正在换内核时等它换完，平时马上生效。
  Future<void> _now(Future<void> Function() action) => changing ? _inOrder(action) : action();

  @override
  Future<void> toggle() => _now(() => active.toggle());
  @override
  Future<void> pause() => _now(() => active.pause());
  @override
  Future<void> next() => _inOrder(() => active.next());
  @override
  Future<void> previous() => _inOrder(() => active.previous());
  @override
  Future<void> seek(Duration position) => _inOrder(() => active.seek(position));
  @override
  Future<void> setVolume(double value) async {
    await normal.setVolume(value);
    await professional.setVolume(value);
  }

  @override
  Future<void> setRate(double value) async {
    await normal.setRate(value);
    await professional.setRate(value);
  }

  @override
  Future<void> setRepeatMode(RepeatMode mode) async {
    await normal.setRepeatMode(mode);
    await professional.setRepeatMode(mode);
  }

  @override
  Future<void> setPreferredQuality(String quality) async {
    await normal.setPreferredQuality(quality);
    await professional.setPreferredQuality(quality);
  }

  @override
  void dispose() {
    _disposed = true;
    normal.removeListener(_changed);
    professional.removeListener(_changed);
    normal.dispose();
    professional.dispose();
    super.dispose();
  }
}
