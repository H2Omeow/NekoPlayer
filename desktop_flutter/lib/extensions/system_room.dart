import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';

/// [directory] 所在的盘还剩多少字节；问不出来是 null。
Future<int?> freeDisk(Directory directory) async {
  try {
    if (Platform.isWindows) return _freeDiskWindows(directory.path);
    final result = await Process.run('df', ['-Pk', directory.path], environment: {'LC_ALL': 'C'});
    final fields = '${result.stdout}'.trim().split('\n').last.split(RegExp(r'\s+'));
    return result.exitCode != 0 || fields.length < 6 ? null : int.parse(fields[fields.length - 3]) * 1024;
  } catch (_) {
    return null;
  }
}

int? _freeDiskWindows(String path) {
  final ask = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>),
        int Function(Pointer<Utf16>, Pointer<Uint64>, Pointer<Uint64>, Pointer<Uint64>)
      >('GetDiskFreeSpaceExW');
  return using((arena) {
    final free = arena<Uint64>();
    return ask(path.toNativeUtf16(allocator: arena), free, nullptr, nullptr) == 0 ? null : free.value;
  });
}

/// 现在还能用多少内存；问不出来是 null。
int? freeMemory() {
  try {
    if (Platform.isWindows) {
      final ask = DynamicLibrary.open('kernel32.dll')
          .lookupFunction<Int32 Function(Pointer<Uint8>), int Function(Pointer<Uint8>)>('GlobalMemoryStatusEx');
      return using((arena) {
        // MEMORYSTATUSEX：开头是自己的长度，第 16 字节起是可用的物理内存
        final status = arena<Uint64>(8).cast<Uint8>();
        status.cast<Uint32>().value = 64;
        return ask(status) == 0 ? null : (status + 16).cast<Uint64>().value;
      });
    }
    final line = File('/proc/meminfo').readAsLinesSync().firstWhere((line) => line.startsWith('MemAvailable:'));
    return int.parse(RegExp(r'\d+').firstMatch(line)!.group(0)!) * 1024;
  } catch (_) {
    return null;
  }
}
