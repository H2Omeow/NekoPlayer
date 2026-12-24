import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// 把文字文件的内容读成字符串：认 UTF-8 和 UTF-16，都不是就按 GBK 读
/// （网上下载的中文歌词很多是 GBK）。
Future<String> decodeText(Uint8List bytes) async {
  if (bytes.length >= 2) {
    if (bytes[0] == 0xff && bytes[1] == 0xfe) return _utf16(bytes, Endian.little);
    if (bytes[0] == 0xfe && bytes[1] == 0xff) return _utf16(bytes, Endian.big);
  }
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return decodeGbk(bytes, await (_table ??= rootBundle.load('assets/gbk.bin')));
  }
}

/// `assets/gbk.bin`：0x8140 到 0xFEFE 每个双字节编码对应的 UTF-16 小端字符，按顺序排。
Future<ByteData>? _table;

String _utf16(Uint8List bytes, Endian endian) {
  final data = ByteData.sublistView(bytes);
  return String.fromCharCodes([for (var i = 2; i + 1 < bytes.length; i += 2) data.getUint16(i, endian)]);
}

String decodeGbk(Uint8List bytes, ByteData table) {
  final result = <int>[];
  for (var i = 0; i < bytes.length; i++) {
    final first = bytes[i];
    if (first < 0x80) {
      result.add(first);
      continue;
    }
    final second = i + 1 < bytes.length ? bytes[i + 1] : 0;
    if (first == 0x80 || first == 0xff || second < 0x40 || second == 0x7f || second == 0xff) {
      result.add(0xfffd);
      continue;
    }
    result.add(table.getUint16(((first - 0x81) * 190 + second - (second > 0x7f ? 0x41 : 0x40)) * 2, Endian.little));
    i++;
  }
  return String.fromCharCodes(result);
}
