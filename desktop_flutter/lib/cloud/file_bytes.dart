import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 从文件里任意一处读一小段；读不满就抛错，坏文件不会读出半截数据。
class FileBytes {
  FileBytes(this.size, this._load);

  factory FileBytes.of(Uint8List bytes) =>
      FileBytes(bytes.length, (offset, length) => Uint8List.fromList(Uint8List.sublistView(bytes, offset, offset + length)));

  factory FileBytes.open(RandomAccessFile file) => FileBytes(file.lengthSync(), (offset, length) {
    file.setPositionSync(offset);
    return file.readSync(length);
  });

  final int size;
  final Uint8List Function(int offset, int length) _load;
  static const _maxRead = 32 * 1024 * 1024;

  Uint8List read(int offset, int length) {
    if (offset < 0 || length < 0 || length > _maxRead || offset > size - length) {
      throw FormatException('$offset+$length/$size');
    }
    final bytes = _load(offset, length);
    if (bytes.length != length) throw const FormatException('short read');
    return bytes;
  }
}

extension LittleEndian on Uint8List {
  int u16(int at) => this[at] | this[at + 1] << 8;
  int u32(int at) => u16(at) | u16(at + 2) << 16;
}

/// 按名字从压缩包里取一个小文件。只看目录，不解开整个包；不支持加密的和超过 4 GB 的。
class ZipPeek {
  ZipPeek(this._file) {
    final tail = _file.size < 65557 ? _file.size : 65557;
    final end = _file.read(_file.size - tail, tail);
    var at = tail - 22;
    while (at >= 0 && end.u32(at) != 0x06054b50) {
      at--;
    }
    if (at < 0) throw const FormatException('no directory');
    final length = end.u32(at + 12);
    if (length > 16 * 1024 * 1024) throw const FormatException('directory too large');
    final table = _file.read(end.u32(at + 16), length);
    for (var p = 0; p + 46 <= table.length && table.u32(p) == 0x02014b50;) {
      final name = table.u16(p + 28);
      if (p + 46 + name > table.length) break;
      if (table.u16(p + 8) & 1 == 0) {
        _entries[utf8.decode(Uint8List.sublistView(table, p + 46, p + 46 + name), allowMalformed: true)] = (
          method: table.u16(p + 10),
          packed: table.u32(p + 20),
          size: table.u32(p + 24),
          at: table.u32(p + 42),
        );
      }
      p += 46 + name + table.u16(p + 30) + table.u16(p + 32);
    }
  }

  final FileBytes _file;
  final _entries = <String, ({int method, int packed, int size, int at})>{};

  Iterable<String> get names => _entries.keys;

  /// 没有这个文件，或者比 [limit] 还大时返回 null。
  Uint8List? read(String name, int limit) {
    final entry = _entries[name];
    if (entry == null || entry.packed > limit || entry.size > limit) return null;
    final head = _file.read(entry.at, 30);
    if (head.u32(0) != 0x04034b50) return null;
    final packed = _file.read(entry.at + 30 + head.u16(26) + head.u16(28), entry.packed);
    if (entry.method == 0) return packed;
    if (entry.method != 8) return null;
    // 目录里写的大小不可信，解到上限就停
    final out = _Limited(limit);
    final input = ZLibDecoder(raw: true).startChunkedConversion(out);
    const step = 16 * 1024;
    for (var i = 0; i < packed.length; i += step) {
      input.add(Uint8List.sublistView(packed, i, i + step < packed.length ? i + step : packed.length));
    }
    input.close();
    return out.bytes.takeBytes();
  }
}

class _Limited extends ByteConversionSinkBase {
  _Limited(this.limit);
  final int limit;
  final bytes = BytesBuilder(copy: false);

  @override
  void add(List<int> chunk) {
    if (bytes.length + chunk.length > limit) throw const FormatException('too large');
    bytes.add(chunk);
  }

  @override
  void close() {}
}
