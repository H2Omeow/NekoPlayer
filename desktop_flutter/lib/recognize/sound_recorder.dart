import 'dart:ffi';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

import '../playback/pcm_sink.dart';

/// 识曲时听哪里的声音。
enum SoundSource {
  /// 这台电脑正在放的，别的软件放的也算。
  computer,
  microphone,
}

/// 正在录的声音：每秒 16000 个采样，单声道。只在内存里，读走就没了。
abstract interface class SoundRecorder {
  /// 上次读过以后新录到的；设备断开了返回 null。
  Int16List? read();
  Future<void> close();
}

/// 用声音库（native/listen.cpp）录。
class NativeRecorder implements SoundRecorder {
  NativeRecorder._(this._handle)
    : _read = PcmSink.openLibrary()
          .lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<Int16>, Int32),
            int Function(Pointer<Void>, Pointer<Int16>, int)
          >('neko_listen_read');

  static const _capacity = 16000;

  final Pointer<Void> _handle;
  final int Function(Pointer<Void>, Pointer<Int16>, int) _read;
  final Pointer<Int16> _buffer = malloc<Int16>(_capacity);
  bool _closed = false;

  /// 打不开返回 null。
  static Future<NativeRecorder?> open(SoundSource source) async {
    final number = source == SoundSource.computer ? 1 : 0;
    // 等声音设备准备好可能要几百毫秒，放到后台去等
    final address = await Isolate.run(() => _open(number));
    return address == 0 ? null : NativeRecorder._(Pointer.fromAddress(address));
  }

  static int _open(int source) => PcmSink.openLibrary()
      .lookupFunction<Pointer<Void> Function(Int32), Pointer<Void> Function(int)>('neko_listen_open')(source)
      .address;

  static void _shut(int address) => PcmSink.openLibrary()
      .lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('neko_listen_close')(
        Pointer.fromAddress(address),
      );

  @override
  Int16List? read() {
    if (_closed) return null;
    final count = _read(_handle, _buffer, _capacity);
    return count < 0 ? null : Int16List.fromList(_buffer.asTypedList(count));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    malloc.free(_buffer);
    final address = _handle.address;
    await Isolate.run(() => _shut(address));
  }
}
