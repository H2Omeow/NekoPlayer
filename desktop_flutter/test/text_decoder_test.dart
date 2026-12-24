import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/text_decoder.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('歌词文件：UTF-8、UTF-16 和 GBK 都读得对', () async {
    const text = '[00:01.00]你好，世界';
    Uint8List bytes(List<int> value) => Uint8List.fromList(value);
    expect(await decodeText(bytes(utf8.encode(text))), text);
    expect(await decodeText(bytes([0xef, 0xbb, 0xbf, ...utf8.encode(text)])), text);
    expect(await decodeText(bytes([0xff, 0xfe, for (final unit in text.codeUnits) ...[unit & 0xff, unit >> 8]])), text);
    expect(await decodeText(bytes([0xfe, 0xff, for (final unit in text.codeUnits) ...[unit >> 8, unit & 0xff]])), text);
    final gbk = [...ascii.encode('[00:01.00]'), 0xc4, 0xe3, 0xba, 0xc3, 0xa3, 0xac, 0xca, 0xc0, 0xbd, 0xe7];
    expect(await decodeText(bytes(gbk)), text);
    // 首尾两个编码，和断在半个字上
    expect(await decodeText(bytes([0x81, 0x40, 0xfe, 0xfe, 0xc4])), '丂\ue4c5\ufffd');
    expect(await decodeText(bytes([])), '');
  });
}
