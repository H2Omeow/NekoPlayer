import 'dart:convert';
import 'dart:typed_data';

import 'file_bytes.dart';

const _maxCover = 12 * 1024 * 1024;

/// 歌曲文件里的封面：MP3（ID3）、FLAC、M4A、OGG / OPUS。没有封面返回 null。
Uint8List? readAudioCover(FileBytes file) {
  final head = file.read(0, 12);
  final start = head.sublist(0, 3).equals('ID3') ? 10 + _syncSafe(head, 6) : 0;
  if (start > 0) {
    if (_id3(file.read(10, start - 10), head[3], head[5]) case final cover?) return cover;
  }
  if (start + 4 > file.size) return null;
  final magic = file.read(start, 4);
  if (magic.equals('fLaC')) return _flac(file, start + 4);
  if (magic.equals('OggS')) return _ogg(file);
  return head.sublist(4, 8).equals('ftyp') ? _mp4(file) : null;
}

extension on Uint8List {
  bool equals(String text) => latin1.decode(this) == text;
  int be32(int at) => this[at] << 24 | this[at + 1] << 16 | this[at + 2] << 8 | this[at + 3];
}

int _syncSafe(Uint8List bytes, int at) =>
    (bytes[at] & 127) << 21 | (bytes[at + 1] & 127) << 14 | (bytes[at + 2] & 127) << 7 | bytes[at + 3] & 127;

Uint8List? _id3(Uint8List tag, int version, int flags) {
  // 2.2 的名字和长度都是 3 个字节
  final old = version == 2;
  final header = old ? 6 : 10;
  var at = 0;
  if (!old && flags & 0x40 != 0) at = version == 4 ? _syncSafe(tag, 0) : 4 + tag.be32(0);
  Uint8List? fallback;
  while (at + header < tag.length && tag[at] != 0) {
    final name = latin1.decode(Uint8List.sublistView(tag, at, at + (old ? 3 : 4)));
    final size = old
        ? tag[at + 3] << 16 | tag[at + 4] << 8 | tag[at + 5]
        : version == 4
        ? _syncSafe(tag, at + 4)
        : tag.be32(at + 4);
    final end = at + header + size;
    if (size <= 0 || end > tag.length) break;
    if (name == 'APIC' || name == 'PIC') {
      final mark = old ? 0 : tag[at + 9];
      var body = Uint8List.sublistView(tag, at + header + (version == 4 && mark & 1 != 0 ? 4 : 0), end);
      if (flags & 0x80 != 0 || version == 4 && mark & 2 != 0) body = _unsync(body);
      final wide = body[0] == 1 || body[0] == 2;
      var p = 1;
      if (old) {
        p += 3;
      } else {
        while (body[p++] != 0) {}
      }
      final kind = body[p++];
      if (wide) {
        while (body[p] != 0 || body[p + 1] != 0) {
          p += 2;
        }
        p += 2;
      } else {
        while (body[p++] != 0) {}
      }
      final picture = Uint8List.sublistView(body, p);
      // 3 是正面封面
      if (kind == 3) return picture;
      fallback ??= picture;
    }
    at = end;
  }
  return fallback;
}

Uint8List _unsync(Uint8List bytes) {
  final out = BytesBuilder(copy: false);
  for (var i = 0; i < bytes.length; i++) {
    out.addByte(bytes[i]);
    if (bytes[i] == 0xFF && i + 1 < bytes.length && bytes[i + 1] == 0) i++;
  }
  return out.takeBytes();
}

Uint8List? _flac(FileBytes file, int at) {
  while (true) {
    final head = file.read(at, 4);
    final size = head[1] << 16 | head[2] << 8 | head[3];
    if (head[0] & 127 == 6 && size <= _maxCover) return _block(file.read(at + 4, size));
    if (head[0] & 128 != 0) return null;
    at += 4 + size;
  }
}

/// FLAC 的图片段，OGG 里也是这个格式。
Uint8List? _block(Uint8List block) {
  var at = 8 + block.be32(4);
  at += 4 + block.be32(at) + 16;
  final size = block.be32(at);
  return at + 4 + size > block.length ? null : Uint8List.sublistView(block, at + 4, at + 4 + size);
}

/// 标签在第二个包里，可能跨很多页；把前面几页的内容接起来找。
Uint8List? _ogg(FileBytes file) {
  final data = BytesBuilder(copy: false);
  for (var at = 0; at + 27 <= file.size && data.length < _maxCover;) {
    final head = file.read(at, 27);
    if (!head.sublist(0, 4).equals('OggS')) break;
    // 标签之后是声音了；一页放不下时写的是全 1
    if (head.u32(6) != 0 && head.u32(6) != 0xFFFFFFFF) break;
    final table = file.read(at + 27, head[26]);
    final size = table.fold(0, (sum, length) => sum + length);
    data.add(file.read(at + 27 + table.length, size));
    at += 27 + table.length + size;
  }
  final bytes = data.takeBytes();
  const name = 'metadata_block_picture=';
  final at = latin1.decode(bytes).toLowerCase().indexOf(name);
  // 前面 4 个字节是这一条的长度
  if (at < 4) return null;
  final value = Uint8List.sublistView(bytes, at + name.length, at + bytes.u32(at - 4));
  return _block(base64.decode(base64.normalize(latin1.decode(value))));
}

Uint8List? _mp4(FileBytes file) {
  ({int at, int end})? inside(int from, int to, String name) {
    for (var at = from; at + 8 <= to;) {
      final head = file.read(at, 8);
      var size = head.be32(0), skip = 8;
      if (size == 1) {
        final long = file.read(at + 8, 8);
        size = long.be32(0) * 0x100000000 + long.be32(4);
        skip = 16;
      }
      if (size == 0) size = to - at;
      if (size < skip || at + size > to) return null;
      if (head.sublist(4).equals(name)) return (at: at + skip, end: at + size);
      at += size;
    }
    return null;
  }

  var place = (at: 0, end: file.size);
  for (final name in ['moov', 'udta', 'meta', 'ilst', 'covr', 'data']) {
    // meta 比别的多 4 个字节
    final next = inside(place.at + (name == 'ilst' ? 4 : 0), place.end, name);
    if (next == null) return null;
    place = next;
  }
  final size = place.end - place.at - 8;
  return size <= 0 || size > _maxCover ? null : file.read(place.at + 8, size);
}
