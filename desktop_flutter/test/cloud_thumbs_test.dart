import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart' show FileImage, Image, MaterialApp, ResizeImage;
import 'package:flutter/widgets.dart' show Center;
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:nekoplayer_desktop/cloud/audio_cover.dart';
import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/cloud/cloud_public.dart';
import 'package:nekoplayer_desktop/cloud/cloud_thumb_cache.dart';
import 'package:nekoplayer_desktop/cloud/cloud_thumbs.dart';
import 'package:nekoplayer_desktop/cloud/cloud_transfers.dart';
import 'package:nekoplayer_desktop/cloud/file_bytes.dart';
import 'package:nekoplayer_desktop/cloud/file_kind.dart';
import 'package:nekoplayer_desktop/cloud/pe_icon.dart';
import 'package:nekoplayer_desktop/ui/cloud/cloud_thumb.dart';

import 'cloud_fakes.dart';

/// 拼一个只有资源的 Windows 程序。安卓端的测试里是同一个拼法。
Uint8List fakeProgram(List<(int, Uint8List)> icons, {bool plus = false}) {
  const base = 0x1000, dir = 0x80000000;
  final group = ByteData(6 + icons.length * 14)
    ..setUint16(2, 1, Endian.little)
    ..setUint16(4, icons.length, Endian.little);
  for (final (i, (size, bytes)) in icons.indexed) {
    group
      ..setUint8(6 + i * 14, size & 0xFF)
      ..setUint16(6 + i * 14 + 6, 32, Endian.little)
      ..setUint32(6 + i * 14 + 8, bytes.length, Endian.little)
      ..setUint16(6 + i * 14 + 12, i + 1, Endian.little);
  }
  final blobs = [for (final icon in icons) icon.$2, group.buffer.asUint8List()];
  final names = 16 + 16, groups = names + 16 + icons.length * 8;
  final langs = groups + 24, entries = langs + blobs.length * 24;
  var data = entries + blobs.length * 16;
  final optional = plus ? 240 : 224;
  const start = 0x200;
  final total = data + blobs.fold<int>(0, (sum, blob) => sum + blob.length);
  final bytes = Uint8List(start + total);
  final file = ByteData.sublistView(bytes);
  void u16(int at, int value) => file.setUint16(at, value, Endian.little);
  void u32(int at, int value) => file.setUint32(at, value, Endian.little);
  void directory(int at, List<(int, int)> rows) {
    u16(start + at + 14, rows.length);
    for (final (i, (id, target)) in rows.indexed) {
      u32(start + at + 16 + i * 8, id);
      u32(start + at + 20 + i * 8, target);
    }
  }

  directory(0, [(3, names | dir), (14, groups | dir)]);
  directory(names, [for (var i = 0; i < icons.length; i++) (i + 1, langs + i * 24 | dir)]);
  directory(groups, [(1, langs + icons.length * 24 | dir)]);
  for (final (i, blob) in blobs.indexed) {
    directory(langs + i * 24, [(1033, entries + i * 16)]);
    u32(start + entries + i * 16, base + data);
    u32(start + entries + i * 16 + 4, blob.length);
    bytes.setAll(start + data, blob);
    data += blob.length;
  }
  u16(0, 0x5A4D);
  u32(0x3C, 64);
  u32(64, 0x4550);
  u16(70, 1);
  u16(84, optional);
  u16(88, plus ? 0x20B : 0x10B);
  u32(88 + (plus ? 112 : 96) + 16, base);
  final section = 88 + optional;
  u32(section + 8, total);
  u32(section + 12, base);
  u32(section + 16, total);
  u32(section + 20, start);
  return bytes;
}

/// 上半红、下半绿、左上角透明的老式图标。
Uint8List oldIcon(int size, int bits) {
  final stride = (size * bits + 31) ~/ 32 * 4, mask = (size + 31) ~/ 32 * 4;
  final palette = bits <= 8 ? 1 << bits : 0;
  final start = 40 + palette * 4;
  final bytes = Uint8List(start + (stride + mask) * size);
  final data = ByteData.sublistView(bytes)
    ..setUint32(0, 40, Endian.little)
    ..setUint32(4, size, Endian.little)
    ..setUint32(8, size * 2, Endian.little)
    ..setUint16(12, 1, Endian.little)
    ..setUint16(14, bits, Endian.little);
  if (palette > 0) {
    data
      ..setUint32(40, 0x00FF00, Endian.little)
      ..setUint32(44, 0xFF0000, Endian.little);
  }
  for (var y = 0; y < size; y++) {
    for (var x = 0; x < size; x++) {
      final red = y < size ~/ 2, row = start + (size - 1 - y) * stride;
      if (bits >= 24) {
        bytes[row + x * bits ~/ 8 + (red ? 2 : 1)] = 255;
      } else if (red) {
        bytes[row + x * bits ~/ 8] |= 1 << (8 - bits - x * bits % 8);
      }
    }
  }
  bytes[start + stride * size + (size - 1) * mask] = 0x80;
  return bytes;
}

Uint8List _picture(int width, int height, img.Color color, {bool jpg = false}) {
  final picture = img.Image(width: width, height: height, numChannels: 4)..clear(color);
  return jpg ? img.encodeJpg(picture) : img.encodePng(picture);
}

final _red = img.ColorRgba8(255, 0, 0, 255), _blue = img.ColorRgba8(0, 0, 255, 255);

Uint8List _zip(Map<String, List<int>> files) {
  final out = BytesBuilder(), table = BytesBuilder();
  ByteData head(int size, int magic, int at, List<int> packed, List<int> raw, List<int> name) => ByteData(size)
    ..setUint32(0, magic, Endian.little)
    ..setUint16(at, 8, Endian.little)
    ..setUint32(at + 10, packed.length, Endian.little)
    ..setUint32(at + 14, raw.length, Endian.little)
    ..setUint16(at + 18, name.length, Endian.little);
  files.forEach((path, raw) {
    final name = utf8.encode(path), packed = ZLibEncoder(raw: true).convert(raw);
    table
      ..add((head(46, 0x02014b50, 10, packed, raw, name)..setUint32(42, out.length, Endian.little)).buffer.asUint8List())
      ..add(name);
    out
      ..add(head(30, 0x04034b50, 8, packed, raw, name).buffer.asUint8List())
      ..add(name)
      ..add(packed);
  });
  final end = ByteData(22)
    ..setUint32(0, 0x06054b50, Endian.little)
    ..setUint32(12, table.length, Endian.little)
    ..setUint32(16, out.length, Endian.little);
  return (out
        ..add(table.takeBytes())
        ..add(end.buffer.asUint8List()))
      .takeBytes();
}

List<int> _be(int value, [int size = 4]) => [for (var i = size - 1; i >= 0; i--) value >> i * 8 & 255];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('neko-thumb'));
  tearDown(() => dir.deleteSync(recursive: true));

  Future<img.Image?> make(String name, List<int> bytes) async {
    final file = File('${dir.path}/$name')..writeAsBytesSync(bytes);
    final made = await makeCloudThumb(file.path, name);
    if (made == null) return null;
    expect(made.length, lessThanOrEqualTo(maxCloudThumb));
    final picture = img.decodeImage(made)!;
    expect(max(picture.width, picture.height), lessThanOrEqualTo(256));
    return picture;
  }

  test('程序图标取最大最清楚的那张', () async {
    for (final plus in [false, true]) {
      final icon = (await make(
        'a.exe',
        fakeProgram([(16, oldIcon(16, 32)), (0, _picture(256, 256, _blue)), (32, oldIcon(32, 32))], plus: plus),
      ))!;
      expect(icon.width, 256);
      expect(icon.getPixel(128, 128).b, greaterThan(200));
    }
  });

  test('老式图标各种颜色数都认，带上透明', () {
    for (final bits in [1, 4, 8, 24, 32]) {
      final icon = decodeProgramIcon(oldIcon(32, bits))!;
      expect(icon.getPixel(0, 0).a, 0, reason: '$bits');
      final top = icon.getPixel(5, 0), bottom = icon.getPixel(31, 31);
      expect((top.r, top.g, top.a), (255, 0, 255), reason: '$bits');
      expect((bottom.r, bottom.g, bottom.a), (0, 255, 255), reason: '$bits');
    }
  });

  test('坏掉的程序没有图标，也不会卡住', () async {
    final exe = fakeProgram([(32, oldIcon(32, 32))]);
    final random = Random(3);
    for (var round = 0; round < 400; round++) {
      final bad = Uint8List.fromList(exe.sublist(0, round.isEven ? exe.length : random.nextInt(exe.length)));
      for (var i = 0; i < 12 && bad.isNotEmpty; i++) {
        bad[random.nextInt(min(bad.length, 1200))] = random.nextInt(256);
      }
      try {
        readProgramIcon(FileBytes.of(bad));
      } on Object {
        // 只要会停下来就行
      }
    }
    expect(await make('b.exe', []), isNull);
    expect(await make('c.exe', utf8.encode('MZ 不是程序')), isNull);
  });

  test('安装包图标：单张图、前后两层拼起来的', () async {
    final layers = (await make('a.apk', File('test/fixtures/icon-layers.apk.bin').readAsBytesSync()))!;
    final middle = layers.getPixel(96, 96), side = layers.getPixel(20, 20);
    expect((middle.r > 200, middle.g < 60, side.g > 200, side.r < 60), (true, true, true, true));
    // 紧凑写法、按编号跳着存的资源表
    final plain = (await make('b.apk', File('test/fixtures/icon-plain.apk.bin').readAsBytesSync()))!;
    expect((plain.width, plain.getPixel(70, 70).b > 200), (144, true));
  });

  test('安装包坏了就没有图标', () async {
    final whole = File('test/fixtures/icon-layers.apk.bin').readAsBytesSync();
    final random = Random(5);
    for (var round = 0; round < 60; round++) {
      final bad = Uint8List.fromList(whole);
      for (var i = 0; i < 20; i++) {
        bad[random.nextInt(bad.length)] = random.nextInt(256);
      }
      File('${dir.path}/x.apk').writeAsBytesSync(bad);
      try {
        readInnerPicture('${dir.path}/x.apk', FileKind.apk, 'x.apk');
      } on Object {
        // 只要会停下来就行
      }
    }
    expect(await make('c.apk', whole.sublist(0, 900)), isNull);
  });

  test('文档用自带的缩略图，解开太大的不要', () async {
    final cover = _picture(400, 300, _red, jpg: true);
    final shown = (await make('报告.pptx', _zip({'ppt/a.xml': Uint8List(3000), 'docProps/thumbnail.jpeg': cover})))!;
    expect((shown.width, shown.height), (256, 192));
    expect(await make('空.docx', _zip({'word/document.xml': Uint8List(10)})), isNull);
    final big = _zip({'a': Uint8List(200000)});
    expect(ZipPeek(FileBytes.of(big)).read('a', 100000), isNull);
    // 目录里写小了也骗不过去
    ByteData.sublistView(big).setUint32(big.length - 22 - 47 + 24, 5, Endian.little);
    expect(() => ZipPeek(FileBytes.of(big)).read('a', 100000), throwsFormatException);
  });

  group('歌曲封面', () {
    final cover = _picture(300, 300, _red, jpg: true);
    List<int> block() => [..._be(3), ..._be(10), ...'image/jpeg'.codeUnits, ..._be(0), ...List.filled(16, 0), ..._be(cover.length), ...cover];

    test('MP3', () {
      for (final version in [3, 4]) {
        List<int> size(int value) =>
            version == 4 ? [value >> 21 & 127, value >> 14 & 127, value >> 7 & 127, value & 127] : _be(value);
        List<int> frame(String name, List<int> body) => [...name.codeUnits, ...size(body.length), 0, 0, ...body];
        final tag = [
          ...frame('TIT2', [3, ...utf8.encode('歌')]),
          ...frame('APIC', [1, ...'image/jpeg'.codeUnits, 0, 3, 0xFF, 0xFE, 65, 0, 0, 0, ...cover]),
        ];
        final length = tag.length;
        final file = [
          ...'ID3'.codeUnits, version, 0, 0, //
          length >> 21 & 127, length >> 14 & 127, length >> 7 & 127, length & 127, ...tag, ...List.filled(50, 255),
        ];
        expect(readAudioCover(FileBytes.of(Uint8List.fromList(file))), cover, reason: '$version');
      }
    });

    test('FLAC、OGG、M4A', () async {
      final flac = [...'fLaC'.codeUnits, 0, ..._be(34, 3), ...List.filled(34, 0), 0x86, ..._be(block().length, 3), ...block()];
      expect(readAudioCover(FileBytes.of(Uint8List.fromList(flac))), cover);

      final comment = 'METADATA_BLOCK_PICTURE=${base64.encode(block())}'.codeUnits;
      final packet = [
        ...'OpusTags'.codeUnits, 1, 0, 0, 0, 65, 1, 0, 0, 0, //
        ..._be(comment.length).reversed, ...comment,
      ];
      final ogg = [
        for (var at = 0; at < packet.length; at += 255 * 4)
          () {
            final part = packet.sublist(at, min(at + 255 * 4, packet.length));
            final sizes = [for (var i = 0; i < part.length; i += 255) min(255, part.length - i)];
            return [...'OggS'.codeUnits, 0, 0, ...List.filled(20, at == 0 ? 0xFF : 0), sizes.length, ...sizes, ...part];
          }(),
      ].expand((page) => page).toList();
      expect(readAudioCover(FileBytes.of(Uint8List.fromList(ogg))), cover);

      List<int> box(String name, List<int> body) => [..._be(body.length + 8), ...name.codeUnits, ...body];
      final ilst = box('ilst', box('covr', box('data', [..._be(13), ..._be(0), ...cover])));
      final m4a = [
        ...box('ftyp', 'M4A '.codeUnits), ...box('mdat', List.filled(40, 1)), //
        ...box('moov', [...box('mvhd', [1]), ...box('udta', box('meta', [0, 0, 0, 0, ...box('hdlr', [0]), ...ilst]))]),
      ];
      expect(readAudioCover(FileBytes.of(Uint8List.fromList(m4a))), cover);
      expect((await make('a.m4a', m4a))!.width, 256);
      expect(await make('b.m4a', m4a.sublist(0, m4a.length - 60)), isNull);
      expect(await make('c.mp3', List.filled(400, 255)), isNull);
    });
  });

  test('图片缩小不变形，透明的还是透明的', () async {
    final wide = (await make('a.png', _picture(1600, 900, _red)))!;
    expect((wide.width, wide.height), (256, 144));
    expect((await make('b.png', _picture(300, 300, img.ColorRgba8(0, 0, 0, 0))))!.getPixel(9, 9).a, 0);
    expect(await make('c.png', utf8.encode('坏的')), isNull);
  });

  test('文字按自己的编码读，不是文字的不画', () async {
    expect(await readableText(Uint8List.fromList([0xC4, 0xE3, 0xBA, 0xC3])), '你好');
    expect(await readableText(utf8.encode('\uFEFF你好')), '你好');
    // 正好把一个字截成两半
    expect(await readableText(utf8.encode('你好').sublist(0, 5)), '你');
    expect(await readableText(Uint8List.fromList([0, 1, 2, 3])), isNull);
    expect(await readableText(utf8.encode(' \n ')), isNull);
    expect((await make('说明.md', utf8.encode('# 标题\n\n第一行')))!.width, 256);
    expect(await make('a.txt', []), isNull);
  });

  test('黑屏能认出来', () {
    img.Image plain(int red) => img.Image(width: 64, height: 64)..clear(img.ColorRgb8(red, 9, 9));
    expect((isDarkPicture(plain(9)), isDarkPicture(plain(90))), (true, false));
  });

  test('没什么可看的不做', () async {
    for (final name in ['a.zip', 'a.torrent', '没有扩展名', 'a.pdf']) {
      expect(await make(name, List.filled(40, 1)), isNull, reason: name);
    }
  });

  test('类型先看扩展名，再看大类', () {
    expect(
      [for (final name in ['a.APK', 'b.exe', 'c.7z', 'd.torrent', 'e.ttf', 'f.pptx', 'g.未知', 'zip', 'h.']) FileKind.of(name)],
      [
        FileKind.apk, FileKind.program, FileKind.archive, FileKind.torrent, FileKind.font, FileKind.slides, //
        FileKind.other, FileKind.other, FileKind.other,
      ],
    );
    expect(FileKind.of('没有', 'video'), FileKind.video);
  });

  test('旧文件只用本机已有的原文件补，试过的不再试', () async {
    final client = FakeCloudClient();
    final transfers = fakeTransfers(client);
    final source = File('${dir.path}/旧.txt')..writeAsStringSync('内容');
    final size = source.lengthSync();
    CloudFile file(String id, {int? size_, String thumb = '', String from = ''}) => CloudFile(
      id: id, name: '旧.txt', size: size_ ?? size, category: 'custom', createdAt: 1, thumb: thumb, savedFrom: from, //
    );
    CloudTransfer task(String id) =>
        transfers.download(name: '旧.txt', size: size, directory: '${dir.path}/none', fileId: id)
          ..phase = TransferPhase.done;
    final tasks = [for (final id in ['t1', 't2', 't3', 't4']) task(id)];
    final files = [file('t1'), file('没下载过'), file('t2', thumb: '有了'), file('t3', from: 'public'), file('t4', size_: 999)];
    expect(await fillCloudThumbs(client, files, tasks), 0, reason: '本机的文件已经不在了');
    Directory('${dir.path}/none').createSync();
    for (final task in tasks) {
      source.copySync(task.path);
    }
    final later = [file('u1'), ...files.skip(1)];
    tasks.first.fileId = 'u1';
    expect(await fillCloudThumbs(client, later, tasks), 1);
    expect(await fillCloudThumbs(client, later, tasks), 0);
    expect(client.calls.where((call) => call.startsWith('thumb')), ['thumb u1']);
  });

  test('服务器不收也只是没有缩略图', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final seen = <(String, int)>[];
    server.listen((request) async {
      seen.add((request.uri.path, (await request.toList()).expand((part) => part).length));
      request.response.write(seen.length == 1 ? '{"code":0,"data":{"thumb":"/x"}}' : '<html>');
      await request.response.close();
    });
    final file = File('${dir.path}/a.txt')..writeAsStringSync('内容');
    final client = CloudFilesClient(token: () => 't', baseUrl: 'http://127.0.0.1:${server.port}');
    await HttpOverrides.runZoned(() async {
      expect(await sendCloudThumb(client, file.path, 'a.txt', 'f1'), isTrue);
      expect(await sendCloudThumb(client, file.path, 'a.txt', 'f1'), isFalse);
    }, createHttpClient: (context) => _RealHttp().createHttpClient(context));
    expect(seen.first.$1, '/files/f1/thumb');
    expect(seen.first.$2, greaterThan(100));
    await server.close(force: true);
  });

  const path = '/cloud/thumb/abcdefghijklmnopqrstuvwx';

  test('只用本站的缩略图地址', () {
    expect(CloudThumbCache.sitePath(path), path);
    for (final bad in [null, '', 'https://x.com/a.png', '/cloud/thumb/../../x', '//x.com$path']) {
      expect(CloudThumbCache.sitePath(bad), '');
    }
    expect(CloudFile.fromJson({'id': 1, 'thumb': path}).thumb, path);
    expect(PublicFile.fromJson({'id': 1, 'thumb': 'http://x'}).thumb, '');
  });

  test('缩略图存在本机，下次不用再下；没下到的下次重试', () async {
    var loads = 0;
    final cache = CloudThumbCache(
      root: () async => dir,
      load: (_) async => ++loads == 1 ? throw const HttpException('x') : _picture(20, 20, _red),
    );
    expect(await cache.get(path), isNull);
    final both = await Future.wait([cache.get(path), cache.get(path)]);
    expect(both.map((file) => file!.existsSync()), [true, true]);
    await cache.get(path);
    expect(loads, 2);
    await cache.trim();
    expect(both.first!.existsSync(), isTrue);
  });

  testWidgets('有缩略图就显示，没有就显示类型图标', (tester) async {
    final old = CloudThumbCache.shared;
    addTearDown(() => CloudThumbCache.shared = old);
    CloudThumbCache.shared = CloudThumbCache(root: () async => dir, load: (_) async => _picture(20, 20, _red));
    await tester.runAsync(() => CloudThumbCache.shared.get(path));
    Future<void> show(String thumb) async {
      await tester.pumpWidget(MaterialApp(home: Center(child: FileThumb(name: 'a.exe', category: 'custom', thumb: thumb))));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
    }

    await show('');
    expect(find.byType(Image), findsNothing);
    await show(path);
    final image = tester.widget<Image>(find.byType(Image)).image as ResizeImage;
    expect((image.imageProvider as FileImage).file.path, endsWith('abcdefghijklmnopqrstuvwx'));
  });
}

class _RealHttp extends HttpOverrides {}
