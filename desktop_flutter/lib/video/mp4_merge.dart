import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// 把 B 站分开的画面和声音合成一个 mp4，不重新编码，也不需要 FFmpeg。
///
/// 两个文件都是分片 mp4（moov 后面跟着一段段 moof + mdat），各有一条轨道。
/// 合并就是把两条轨道的说明写进同一个 moov，再按时间先后交替抄过来；
/// 每段里的偏移都是从自己的 moof 算起的，抄到哪里都不用改。
///
/// 安卓端 `data/bilibili/Mp4Merge.kt` 是同一套做法，改一边要一起改。
Future<void> mergeMp4(File video, File audio, File output) async {
  final inputs = <_Source>[];
  IOSink? sink;
  try {
    inputs.add(await _Source.open(video, 1));
    inputs.add(await _Source.open(audio, 2));
    final [picture, sound] = inputs;
    sink = output.openWrite();
    sink.add(picture.fileType);
    sink.add(_mergeHeaders(picture, sound));
    var sequence = 1;
    final next = [0, 0];
    while (next[0] < picture.fragments.length || next[1] < sound.fragments.length) {
      final int turn;
      if (next[0] >= picture.fragments.length) {
        turn = 1;
      } else if (next[1] >= sound.fragments.length) {
        turn = 0;
      } else {
        turn = picture.fragments[next[0]].time <= sound.fragments[next[1]].time ? 0 : 1;
      }
      await inputs[turn].copy(inputs[turn].fragments[next[turn]++], sequence++, sink);
    }
    await sink.close();
    sink = null;
  } finally {
    try {
      await sink?.close();
    } catch (_) {
      // 已经在抛别的错误，不盖住它
    }
    for (final input in inputs) {
      await input.file.close();
    }
  }
}

class Mp4Exception implements Exception {
  const Mp4Exception(this.message);
  final String message;
  @override
  String toString() => message;
}

class _Box {
  const _Box(this.type, this.start, this.header, this.end);
  final String type;
  final int start;
  final int header;
  final int end;
  int get body => start + header;
}

class _Fragment {
  const _Fragment(this.moof, this.end, this.time);
  final _Box moof;
  final int end;

  /// 从第几秒开始。
  final double time;
}

class _Source {
  _Source(this.file, this.track);

  final RandomAccessFile file;

  /// 合并后的轨道编号。
  final int track;
  late Uint8List fileType;
  late Uint8List moov;
  final fragments = <_Fragment>[];

  static Future<_Source> open(File path, int track) async {
    final source = _Source(await path.open(), track);
    try {
      await source._scan();
      return source;
    } catch (_) {
      await source.file.close();
      rethrow;
    }
  }

  Future<Uint8List> _read(int start, int length) async {
    await file.setPosition(start);
    final bytes = await file.read(length);
    if (bytes.length != length) throw const Mp4Exception('mp4 file is cut short');
    return bytes;
  }

  Future<void> _scan() async {
    final total = await file.length();
    Uint8List? type, header;
    _Box? moof;
    var moofTime = 0.0;
    var scale = 1;
    for (var at = 0; at + 8 <= total;) {
      final head = await _read(at, min(16, total - at));
      final box = _boxAt(head, 0, total - at, at);
      switch (box.type) {
        case 'ftyp':
          type = await _read(at, box.end - at);
        case 'moov':
          if (box.end - at > 64 * 1024 * 1024) throw const Mp4Exception('moov too large');
          header = await _read(at, box.end - at);
          scale = _timescale(header);
        case 'moof':
          if (box.end - at > 64 * 1024 * 1024) throw const Mp4Exception('moof too large');
          moof = box;
          moofTime = _decodeTime(await _read(at, box.end - at)) / scale;
        case 'mdat':
          if (moof != null) fragments.add(_Fragment(moof, box.end, moofTime));
          moof = null;
      }
      at = box.end;
    }
    if (type == null || header == null || fragments.isEmpty) throw const Mp4Exception('not a fragmented mp4');
    fileType = type;
    moov = header;
  }

  /// 抄一段：改掉序号和轨道编号，其余原样。
  Future<void> copy(_Fragment fragment, int sequence, IOSink sink) async {
    final box = fragment.moof;
    final bytes = await _read(box.start, box.end - box.start);
    final data = ByteData.sublistView(bytes);
    final root = _boxAt(bytes, 0, bytes.length, 0);
    for (final child in _children(bytes, root)) {
      if (child.type == 'mfhd') data.setUint32(child.body + 4, sequence);
      if (child.type != 'traf') continue;
      final header = _child(bytes, child, 'tfhd');
      final flags = data.getUint32(header.body) & 0xffffff;
      // 写死了在原文件里的位置，抄过去就不对了
      if (flags & 1 != 0) throw const Mp4Exception('absolute fragment offsets are not supported');
      data.setUint32(header.body + 4, track);
    }
    sink.add(bytes);
    for (var at = box.end; at < fragment.end;) {
      final size = min(1 << 20, fragment.end - at);
      sink.add(await _read(at, size));
      at += size;
      // 等写下去再读下一块，几个 GB 的视频不能全堆在内存里
      await sink.flush();
    }
  }
}

_Box _boxAt(Uint8List bytes, int at, int limit, int origin) {
  final data = ByteData.sublistView(bytes);
  if (at + 8 > bytes.length) throw const Mp4Exception('broken mp4 box');
  var size = data.getUint32(at);
  var header = 8;
  if (size == 1) {
    if (at + 16 > bytes.length) throw const Mp4Exception('broken mp4 box');
    size = data.getUint64(at + 8);
    header = 16;
  } else if (size == 0) {
    size = limit - at;
  }
  if (size < header || at + size > limit) throw const Mp4Exception('broken mp4 box');
  return _Box(String.fromCharCodes(bytes, at + 4, at + 8), origin + at, header, origin + at + size);
}

List<_Box> _children(Uint8List bytes, _Box parent) {
  final out = <_Box>[];
  for (var at = parent.body; at + 8 <= parent.end;) {
    final box = _boxAt(bytes, at, parent.end, 0);
    out.add(box);
    at = box.end;
  }
  return out;
}

_Box _child(Uint8List bytes, _Box parent, String type) => _children(bytes, parent).firstWhere(
  (box) => box.type == type,
  orElse: () => throw Mp4Exception('mp4 box $type is missing'),
);

int _timescale(Uint8List moov) {
  final track = _child(moov, _boxAt(moov, 0, moov.length, 0), 'trak');
  final box = _child(moov, _child(moov, track, 'mdia'), 'mdhd');
  final scale = ByteData.sublistView(moov).getUint32(box.body + (moov[box.body] == 1 ? 20 : 12));
  return scale == 0 ? 1 : scale;
}

int _decodeTime(Uint8List moof) {
  final traf = _child(moof, _boxAt(moof, 0, moof.length, 0), 'traf');
  final box = _children(moof, traf).where((box) => box.type == 'tfdt').firstOrNull;
  if (box == null) return 0;
  final data = ByteData.sublistView(moof);
  return moof[box.body] == 1 ? data.getUint64(box.body + 4) : data.getUint32(box.body + 4);
}

Uint8List _wrap(String type, List<List<int>> parts) {
  final size = parts.fold(8, (sum, part) => sum + part.length);
  final out = BytesBuilder(copy: false)
    ..add((ByteData(4)..setUint32(0, size)).buffer.asUint8List())
    ..add(type.codeUnits);
  parts.forEach(out.add);
  return out.toBytes();
}

/// 两边的 moov 合成一个：轨道各抄一份，编号改成 1 和 2。
Uint8List _mergeHeaders(_Source video, _Source audio) {
  Uint8List part(Uint8List moov, _Box box) => Uint8List.fromList(Uint8List.sublistView(moov, box.start, box.end));
  final tracks = <Uint8List>[], extends_ = <Uint8List>[];
  for (final source in [video, audio]) {
    final moov = source.moov;
    final root = _boxAt(moov, 0, moov.length, 0);
    final trak = part(moov, _child(moov, root, 'trak'));
    final tkhd = _child(trak, _boxAt(trak, 0, trak.length, 0), 'tkhd');
    ByteData.sublistView(trak).setUint32(tkhd.body + (trak[tkhd.body] == 1 ? 20 : 12), source.track);
    tracks.add(trak);
    final trex = part(moov, _child(moov, _child(moov, root, 'mvex'), 'trex'));
    ByteData.sublistView(trex).setUint32(8 + 4, source.track);
    extends_.add(trex);
  }
  final moov = video.moov;
  final root = _boxAt(moov, 0, moov.length, 0);
  final movie = part(moov, _child(moov, root, 'mvhd'));
  // 最后 4 个字节是下一条轨道的编号
  ByteData.sublistView(movie).setUint32(movie.length - 4, 3);
  final mehd = _children(moov, _child(moov, root, 'mvex')).where((box) => box.type == 'mehd').firstOrNull;
  return _wrap('moov', [
    movie,
    ...tracks,
    _wrap('mvex', [if (mehd != null) part(moov, mehd), ...extends_]),
  ]);
}
