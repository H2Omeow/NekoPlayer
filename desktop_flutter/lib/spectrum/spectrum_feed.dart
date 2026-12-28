import 'dart:ffi';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../domain/library.dart';
import '../domain/online_music.dart';
import '../playback/dsp_playback_engine.dart';
import '../playback/effects_playback_engine.dart';
import '../playback/playback_engine.dart';
import 'spectrum_analyzer.dart';
import 'spectrum_decoder.dart';

/// 现在该拿什么来画。
enum SpectrumSound {
  /// 真实的声音。
  heard,

  /// 暂停、正在缓冲、还没算到这里：没有声音。
  silent,

  /// 这首歌拿不到声音，用柔和的起伏代替。
  soft,
}

/// 从正在放的声音里取频谱。没人看（[close] 之后）就什么都不做，也不留后台任务。
///
/// 开着专业音效时，声音从自己的混音器里出去，直接看最近放出去的那一小段；
/// 普通播放时声音在 mpv 里拿不到，用 [SpectrumDecoder] 另外解一遍。
class SpectrumFeed {
  SpectrumFeed(this.engine, {String? decoder}) : _decoderPath = decoder;

  final PlaybackEngine engine;
  final String? _decoderPath;

  /// 这首歌本机存着的文件；有的话就不用再从网上取一遍。由外壳接上。
  static Future<Uri?> Function(OnlineSong song)? storedFile;

  /// 在线歌曲要不要另外取一遍来算。
  bool online = true;

  final _live = SpectrumAnalyzer(48000);
  Pointer<Int16>? _samples;
  SpectrumDecoder? _decoder;
  ResolvedAudio? _audio;
  Track? _track;
  Uri? _source;
  bool _resolving = false;
  bool _open = false;
  int _retries = 0;

  DspPlaybackEngine? get _professional => switch (engine) {
    final EffectsPlaybackEngine both when both.effects.enabled => both.professional,
    final DspPlaybackEngine only => only,
    _ => null,
  };

  void open() {
    if (_open) return;
    _open = true;
    _samples = calloc<Int16>(_live.size);
  }

  /// 不看了：停下后台的解码，声音线程也不再留样。
  void close() {
    if (!_open) return;
    _open = false;
    _watching?.watchSound(false);
    _watching = null;
    calloc.free(_samples!);
    _samples = null;
    _drop();
  }

  DspPlaybackEngine? _watching;

  void _drop() {
    _decoder?.dispose();
    _decoder = null;
    _audio = null;
    _track = null;
    _source = null;
    _retries = 0;
  }

  /// 现在的频谱写进 [out]。
  SpectrumSound read(Float64List out) {
    if (!_open || !engine.playing) return SpectrumSound.silent;
    final professional = _professional;
    if (!identical(professional, _watching)) {
      _watching?.watchSound(false);
      _watching = professional?..watchSound(true);
    }
    if (engine.buffering) return SpectrumSound.silent;
    if (professional != null) {
      _drop();
      if (!professional.recentSound(_samples!, _live.size)) return SpectrumSound.silent;
      _live.analyze(_samples!.asTypedList(_live.size), out);
      return SpectrumSound.heard;
    }
    return _decoded(out);
  }

  SpectrumSound _decoded(Float64List out) {
    final track = engine.currentTrack;
    final audio = engine.currentAudio;
    if (!identical(audio, _audio) || track?.path != _track?.path) {
      _drop();
      _audio = audio;
      _track = track;
    }
    if (audio == null && track == null) return SpectrumSound.soft;
    final position = engine.livePosition;
    final source = _source;
    if (source == null) {
      if (_resolving) return SpectrumSound.silent;
      final direct = audio?.uri ?? Uri.tryParse(track!.path);
      if (direct == null) return SpectrumSound.soft;
      if (direct.scheme == 'file') {
        _source = direct;
      } else if (!direct.hasScheme) {
        _source = Uri.file(track!.path);
      } else {
        _find(track?.online, direct);
        return SpectrumSound.silent;
      }
      return SpectrumSound.silent;
    }
    final local = source.scheme == 'file';
    if (!local && !online) return SpectrumSound.soft;
    if ((position - _seen).abs() > const Duration(seconds: 2)) _moved = true;
    _seen = position;
    final decoder = _decoder;
    if (decoder != null && decoder.failed) return SpectrumSound.soft;
    final outside = decoder == null || position < decoder.start || position > decoder.end + const Duration(seconds: 3);
    // 解到一半断了：离结尾还远就再试两次
    final broken = decoder != null && decoder.finished && outside && _retries < 2 && engine.duration - position > const Duration(seconds: 5);
    if (decoder == null || outside && _moved || broken) {
      if (broken) _retries++;
      _start(source, local, position);
      return SpectrumSound.silent;
    }
    if (!outside) _moved = false;
    return decoder.read(position, out) ? SpectrumSound.heard : SpectrumSound.silent;
  }

  Duration _seen = Duration.zero;

  /// 刚拖动过。只有拖到没算的地方才从那里重新开始，算得比放得慢时就等着。
  bool _moved = false;

  void _start(Uri source, bool local, Duration position) {
    _decoder?.dispose();
    _moved = false;
    final headers = local ? const <String, String>{} : _audio?.headers ?? const <String, String>{};
    // 往前多算一秒，稍微往回拖不用重来
    final from = position > const Duration(seconds: 1) ? position - const Duration(seconds: 1) : Duration.zero;
    _decoder = SpectrumDecoder.open(
      _decoderPath ?? DspPlaybackEngine.executable('ffmpeg'),
      (start) => [
        '-hide_banner', '-loglevel', 'error', '-nostdin', '-threads', '1', //
        ...DspPlaybackEngine.inputArguments(source, headers),
        '-ss', '${start.inMilliseconds / 1000}',
        '-i', local ? source.toFilePath() : '$source',
      ],
      start: from,
      paced: !local,
    );
  }

  Future<void> _find(OnlineSong? song, Uri direct) async {
    _resolving = true;
    final audio = _audio;
    try {
      final stored = song == null ? null : await storedFile?.call(song);
      if (_open && identical(audio, _audio)) _source = stored ?? direct;
    } catch (_) {
      if (_open && identical(audio, _audio)) _source = direct;
    } finally {
      _resolving = false;
    }
  }
}
