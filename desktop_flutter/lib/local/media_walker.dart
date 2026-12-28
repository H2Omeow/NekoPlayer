import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';

import '../domain/local_media.dart';

/// 找到的一个文件；[modified] 是修改时间（毫秒）。
typedef FoundMedia = ({String path, int size, int modified});

class WalkResult {
  WalkResult(this.files, this.unreadable);
  final List<FoundMedia> files;

  /// 打不开的文件夹（没插上的移动硬盘、没有权限）。里面以前扫到的不能当作删了。
  final Set<String> unreadable;
}

/// 在后台找出 [roots] 里的音乐和视频，界面不会卡。
class MediaWalker {
  MediaWalker(this.roots, {this.onFound});

  final List<String> roots;

  /// 已经找到多少个。
  final void Function(int count)? onFound;

  Isolate? _isolate;
  final _done = Completer<WalkResult?>();

  /// 取消了就是 null。
  Future<WalkResult?> run() async {
    final port = ReceivePort();
    final files = <FoundMedia>[];
    port.listen((message) {
      switch (message) {
        case List<FoundMedia> batch:
          files.addAll(batch);
          onFound?.call(files.length);
        case Set<String> unreadable:
          _finish(WalkResult(files, unreadable));
        default:
          // 后台出错退出了；已经找到的照样用，但不能据此认为别的文件删了
          _finish(WalkResult(files, roots.toSet()));
      }
    });
    if (!_done.isCompleted) {
      _isolate = await Isolate.spawn(_walk, (port.sendPort, roots), onError: port.sendPort, onExit: port.sendPort);
      if (_done.isCompleted) _isolate?.kill(priority: Isolate.immediate);
    }
    final result = await _done.future;
    port.close();
    return result;
  }

  void _finish(WalkResult? result) {
    if (!_done.isCompleted) _done.complete(result);
  }

  void cancel() {
    _isolate?.kill(priority: Isolate.immediate);
    _finish(null);
  }
}

/// 全盘扫描从哪里找起。
List<String> wholeDiskRoots() {
  if (Platform.isWindows) {
    return [
      for (var letter = 65; letter <= 90; letter++)
        if (Directory('${String.fromCharCode(letter)}:\\').existsSync()) '${String.fromCharCode(letter)}:\\',
    ];
  }
  return [
    for (final path in const ['/home', '/media', '/mnt', '/run/media', '/data', '/srv', '/Users', '/Volumes'])
      if (Directory(path).existsSync()) path,
  ];
}

/// 系统和程序自己的文件夹，里面的声音和视频不是用户的。
const _systemFolders = {
  'windows', 'program files', 'program files (x86)', 'programdata', r'$recycle.bin', 'appdata', //
  'system volume information', 'recovery', 'node_modules', 'lost+found',
};

/// OneDrive 这类网盘里只在云端的文件，一读就会整个下载下来，不碰它们。
@visibleForTesting
bool isCloudOnly(int attributes) =>
    // 查不到属性时是全 1；三个标记：OFFLINE、RECALL_ON_OPEN、RECALL_ON_DATA_ACCESS
    attributes != 0xFFFFFFFF && attributes & (0x1000 | 0x40000 | 0x400000) != 0;

bool Function(String path) _cloudCheck() {
  if (!Platform.isWindows) return (_) => false;
  final attributes = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<Uint32 Function(Pointer<Utf16>), int Function(Pointer<Utf16>)>('GetFileAttributesW');
  return (path) {
    final text = path.toNativeUtf16();
    try {
      return isCloudOnly(attributes(text));
    } finally {
      malloc.free(text);
    }
  };
}

/// TypeScript 的代码也叫 .ts：看一眼开头是不是视频流的同步字节。
bool _isMedia(File file, String name) {
  if (extensionOf(name) != 'ts') return true;
  try {
    final reader = file.openSync();
    try {
      final head = reader.readSync(189);
      return head.length == 189 && head[0] == 0x47 && head[188] == 0x47;
    } finally {
      reader.closeSync();
    }
  } on FileSystemException {
    return false;
  }
}

void _walk((SendPort, List<String>) input) {
  final (out, roots) = input;
  final media = {...musicExtensions, ...videoExtensions};
  final cloudOnly = _cloudCheck();
  final unreadable = <String>{};
  var batch = <FoundMedia>[];
  void flush() {
    if (batch.isEmpty) return;
    out.send(batch);
    batch = [];
  }

  for (final root in roots) {
    final pending = [root];
    while (pending.isNotEmpty) {
      final folder = pending.removeLast();
      final List<FileSystemEntity> entries;
      try {
        // 不跟着链接走，否则可能绕圈，也可能同一个文件数两遍
        entries = Directory(folder).listSync(followLinks: false);
      } on FileSystemException {
        unreadable.add(folder);
        continue;
      }
      for (final entry in entries) {
        final name = entry.path.substring(entry.path.lastIndexOf(Platform.pathSeparator) + 1);
        if (name.startsWith('.')) continue;
        if (entry is Directory) {
          if (!_systemFolders.contains(name.toLowerCase())) pending.add(entry.path);
        } else if (entry is File && media.contains(extensionOf(name)) && !cloudOnly(entry.path)) {
          final stat = entry.statSync();
          if (stat.type != FileSystemEntityType.file || stat.size <= 0 || !_isMedia(entry, name)) continue;
          batch.add((path: entry.path, size: stat.size, modified: stat.modified.millisecondsSinceEpoch));
          if (batch.length >= 200) flush();
        }
      }
    }
  }
  flush();
  out.send(unreadable);
}
