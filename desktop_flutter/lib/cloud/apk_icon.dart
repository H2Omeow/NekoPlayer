import 'dart:convert';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'file_bytes.dart';

const _maxPicture = 8 * 1024 * 1024;
const _stringPool = 0x0001, _resourceMap = 0x0180, _startElement = 0x0102;

/// 从安卓安装包里取图标：清单里写着编号，照编号到资源表里找图。
/// 只有矢量图标的画不出来，返回 null。
img.Image? readApkIcon(FileBytes file) {
  final zip = ZipPeek(file);
  final manifest = zip.read('AndroidManifest.xml', 4 * 1024 * 1024);
  final table = zip.read('resources.arsc', 32 * 1024 * 1024);
  if (manifest == null || table == null) return null;
  final application = _elements(manifest).where((element) => element.name == 'application').firstOrNull;
  final icon = application?.attributes[0x01010002];
  if (icon == null) return null;
  final resources = _Resources(table);

  img.Image? picture(String path) {
    final bytes = zip.read(path, _maxPicture);
    return bytes == null ? null : img.decodeImage(bytes);
  }

  img.Image? bitmap(_Value value) {
    for (final option in resources.find(value)) {
      final path = resources.text(option);
      if (path != null && !path.endsWith('.xml')) {
        if (picture(path) case final found?) return found;
      }
    }
    return null;
  }

  // 有现成的图就用图，没有再把两层的图标拼起来
  if (bitmap(icon) case final found?) return found;
  for (final option in resources.find(icon)) {
    final path = resources.text(option);
    final bytes = path == null || !path.endsWith('.xml') ? null : zip.read(path, 1024 * 1024);
    if (bytes == null) continue;
    final layers = {for (final element in _elements(bytes)) element.name: element.attributes[0x01010199]};
    final front = layers['foreground'], back = layers['background'];
    final top = front == null ? null : bitmap(front);
    if (top == null) continue;
    final color = back == null ? null : resources.find(back).where((value) => value.isColor).firstOrNull?.data;
    return _stack(top, back == null ? null : bitmap(back), color ?? 0xFFFFFFFF);
  }
  return null;
}

/// 两层图标四边各多出 1/6，系统显示时会裁掉。
img.Image _stack(img.Image top, img.Image? back, int color) {
  const side = 192;
  img.Image layer(img.Image source) => img.copyResize(
    img.copyCrop(
      source.convert(numChannels: 4),
      x: source.width ~/ 6,
      y: source.height ~/ 6,
      width: source.width * 2 ~/ 3,
      height: source.height * 2 ~/ 3,
    ),
    width: side,
    height: side,
    interpolation: img.Interpolation.average,
  );
  final result = img.Image(width: side, height: side, numChannels: 4)
    ..clear(img.ColorRgba8(color >> 16 & 255, color >> 8 & 255, color & 255, 255));
  if (back != null) img.compositeImage(result, layer(back));
  return img.compositeImage(result, layer(top));
}

class _Value {
  const _Value(this.type, this.data, [this.density = 0]);
  final int type;
  final int data;
  final int density;
  bool get isReference => type == 1;
  bool get isText => type == 3;
  bool get isColor => type >= 0x1c && type <= 0x1f;
}

/// 一段段往下走；写错了长度的抛错，不会原地打转。
Iterable<({int type, int at, int header, int end})> _chunks(Uint8List bytes, int from, int to) sync* {
  for (var at = from; at + 8 <= to;) {
    final header = bytes.u16(at + 2), size = bytes.u32(at + 4);
    if (header < 8 || size < header || at + size > to) throw const FormatException('bad chunk');
    yield (type: bytes.u16(at), at: at, header: header, end: at + size);
    at += size;
  }
}

/// 二进制 xml 里的标签和属性，属性按系统编号记。
Iterable<({String name, Map<int, _Value> attributes})> _elements(Uint8List bytes) sync* {
  _Strings? strings;
  var map = const <int>[];
  for (final chunk in _chunks(bytes, bytes.u16(2), bytes.length)) {
    switch (chunk.type) {
      case _stringPool:
        strings ??= _Strings(bytes, chunk.at);
      case _resourceMap:
        map = [for (var at = chunk.at + chunk.header; at + 4 <= chunk.end; at += 4) bytes.u32(at)];
      case _startElement:
        final body = chunk.at + chunk.header;
        final start = body + bytes.u16(body + 8), step = bytes.u16(body + 10), count = bytes.u16(body + 12);
        yield (
          name: strings?.at(bytes.u32(body + 4)) ?? '',
          attributes: {
            for (var i = 0; i < count; i++)
              if (bytes.u32(start + i * step + 4) case final name when name < map.length)
                map[name]: _Value(bytes[start + i * step + 15], bytes.u32(start + i * step + 16)),
          },
        );
    }
  }
}

/// 资源表里的文字，用到哪个读哪个。
class _Strings {
  _Strings(this._bytes, int start)
    : _count = _bytes.u32(start + 8),
      _utf8 = _bytes.u32(start + 16) & 0x100 != 0,
      _data = start + _bytes.u32(start + 20),
      _offsets = start + _bytes.u16(start + 2);
  final Uint8List _bytes;
  final int _count, _data, _offsets;
  final bool _utf8;

  String? at(int index) {
    if (index < 0 || index >= _count) return null;
    var p = _data + _bytes.u32(_offsets + index * 4);
    if (!_utf8) {
      var length = _bytes.u16(p);
      p += 2;
      if (length & 0x8000 != 0) {
        length = (length & 0x7FFF) << 16 | _bytes.u16(p);
        p += 2;
      }
      if (p + length * 2 > _bytes.length) return null;
      return String.fromCharCodes([for (var i = 0; i < length; i++) _bytes.u16(p + i * 2)]);
    }
    // 先是字数，再是字节数
    p += _bytes[p] & 0x80 != 0 ? 2 : 1;
    var length = _bytes[p++];
    if (length & 0x80 != 0) length = (length & 0x7F) << 8 | _bytes[p++];
    return utf8.decode(Uint8List.sublistView(_bytes, p, p + length), allowMalformed: true);
  }
}

class _Resources {
  _Resources(this._bytes) {
    for (final chunk in _chunks(_bytes, _bytes.u16(2), _bytes.length)) {
      if (chunk.type == _stringPool) _strings ??= _Strings(_bytes, chunk.at);
      if (chunk.type != 0x0200) continue;
      final package = _bytes.u32(chunk.at + 8);
      for (final part in _chunks(_bytes, chunk.at + chunk.header, chunk.end)) {
        if (part.type == 0x0201) (_types[package << 8 | _bytes[part.at + 8]] ??= []).add(part.at);
      }
    }
  }
  final Uint8List _bytes;
  _Strings? _strings;

  /// 包和类型的编号，对着各种屏幕的那几份。
  final _types = <int, List<int>>{};

  String? text(_Value value) => value.isText ? _strings?.at(value.data) : null;

  /// 顺着引用找到底，清楚的排前面。
  List<_Value> find(_Value value, [int depth = 0]) {
    if (!value.isReference) return [value];
    if (depth > 5) return const [];
    final found = [
      for (final at in _types[value.data >> 16] ?? const <int>[])
        if (_entry(at, value.data & 0xFFFF) case final entry?) ...find(entry, depth + 1),
    ];
    return found..sort((a, b) => b.density - a.density);
  }

  _Value? _entry(int at, int index) {
    final header = _bytes.u16(at + 2), flags = _bytes[at + 9], count = _bytes.u32(at + 12);
    int? offset;
    if (flags & 1 != 0) {
      for (var i = 0; i < count && offset == null; i++) {
        if (_bytes.u16(at + header + i * 4) == index) offset = _bytes.u16(at + header + i * 4 + 2) * 4;
      }
    } else if (index < count) {
      final short = flags & 2 != 0;
      final raw = short ? _bytes.u16(at + header + index * 2) : _bytes.u32(at + header + index * 4);
      if (raw != (short ? 0xFFFF : 0xFFFFFFFF)) offset = short ? raw * 4 : raw;
    }
    if (offset == null) return null;
    final entry = at + _bytes.u32(at + 16) + offset;
    final kind = _bytes.u16(entry + 2);
    // 不分屏幕的（多半是 xml）排在最后
    final density = switch (_bytes.u16(at + 20 + 14)) {
      final any when any >= 0xFFFE => 0,
      final value => value,
    };
    if (kind & 8 != 0) return _Value(kind >> 8, _bytes.u32(entry + 4), density);
    if (kind & 1 != 0) return null;
    final body = entry + _bytes.u16(entry);
    return _Value(_bytes[body + 3], _bytes.u32(body + 4), density);
  }
}
