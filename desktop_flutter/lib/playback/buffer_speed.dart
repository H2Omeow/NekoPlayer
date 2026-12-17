import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:media_kit/media_kit.dart';

/// 缓冲时的下载速度（字节/秒）。只在 [watching] 期间问播放内核，平时是 null。
class BufferSpeed extends ValueNotifier<int?> {
  BufferSpeed(this._player) : super(null);

  final Player _player;
  Timer? _timer;
  bool _disposed = false;

  set watching(bool on) {
    if (_disposed || on == (_timer != null)) return;
    if (on) {
      _timer = Timer.periodic(const Duration(milliseconds: 500), (_) => unawaited(_read()));
      unawaited(_read());
    } else {
      _timer?.cancel();
      _timer = null;
      value = null;
    }
  }

  Future<void> _read() async {
    final native = _player.platform;
    if (native is! NativePlayer) return;
    try {
      final speed = int.tryParse(await native.getProperty('cache-speed'));
      if (!_disposed && _timer != null) value = speed ?? 0;
    } catch (_) {
      // 播放器正在关闭，下次就不问了
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}

String bufferSpeedLabel(int bytesPerSecond) => bytesPerSecond >= 1024 * 1024
    ? '${(bytesPerSecond / 1048576).toStringAsFixed(1)} MB/s'
    : '${(bytesPerSecond / 1024).round()} KB/s';
