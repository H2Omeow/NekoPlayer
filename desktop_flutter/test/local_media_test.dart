import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/media_probe.dart';
import 'package:nekoplayer_desktop/domain/local_media.dart';

Uint8List bytes(int size) => Uint8List.fromList([for (var i = 0; i < size; i++) (i * 31 + i ~/ 251) % 256]);

bool hasFfmpeg() {
  try {
    return ['ffmpeg', 'ffprobe'].every((tool) => Process.runSync(tool, ['-version']).exitCode == 0);
  } on ProcessException {
    return false;
  }
}

void main() {
  late Directory directory;
  setUp(() async => directory = await Directory.systemTemp.createTemp('neko-media-'));
  tearDown(() => directory.delete(recursive: true));

  Future<File> file(String name, List<int> content) => File('${directory.path}/$name').writeAsBytes(content);

  // 安卓的 LocalMediaTest 里是同样的几组数，两端必须算得一样
  test('fingerprint matches the shared vectors', () async {
    for (final (size, wanted) in const [
      (1000, 'f4565e7f8c4ef5bd3123413ded998454'),
      (196608, '8e5bdaa46cbe49341b0e553a700b48b6'),
      (196609, '95009b29ac5931ca492654a42e248d21'),
      (1000003, '00686d45a3a1fa4c416cc634ed728566'),
    ]) {
      expect(await mediaFingerprint(await file('$size', bytes(size))), wanted, reason: '$size');
    }
  });

  test('fingerprint follows content, not the name, and notices each sampled part', () async {
    final data = bytes(1000003);
    final original = await mediaFingerprint(await file('a.mp3', data));
    expect(await mediaFingerprint(await file('换个名字.mp3', data)), original);
    for (final at in [0, data.length ~/ 2, data.length - 1]) {
      final changed = Uint8List.fromList(data)..[at] ^= 1;
      expect(await mediaFingerprint(await file('b.mp3', changed)), isNot(original), reason: '$at');
    }
    expect(await mediaFingerprint(await file('c.mp3', data.sublist(1))), isNot(original));
  });

  test('reads tags and quality from the probe report', () async {
    final media = await describeMedia('${directory.path}/文件.flac', 98300000, {
      'streams': [
        {
          'codec_type': 'audio',
          'codec_name': 'flac',
          'sample_rate': '96000',
          'bits_per_raw_sample': '24',
        },
        {
          'codec_type': 'video',
          'width': 500,
          'height': 500,
          'disposition': {'attached_pic': 1},
        },
      ],
      'format': {
        'duration': '225.4',
        'bit_rate': '2800123',
        'tags': {'TITLE': '夜曲', 'ARTIST': '猫', 'ALBUM': '十一月'},
      },
    });
    expect((media.title, media.artist, media.album), ('夜曲', '猫', '十一月'));
    expect((media.format, media.video, media.tagged), ('FLAC', false, true));
    expect(media.duration, const Duration(milliseconds: 225400));
    expect(media.quality, '96 kHz · 24 bit · 2800 kbps');
  });

  test('falls back to the file name when nothing can be read', () async {
    final media = await describeMedia('${directory.path}/猫 - 夜曲.mp3', 10, null);
    expect((media.title, media.artist, media.format, media.tagged), ('夜曲', '猫', 'MP3', false));
    expect(media.quality, '');
    final plain = await describeMedia('${directory.path}/录音.wav', 10, null);
    expect((plain.title, plain.artist), ('录音', ''));
  });

  test('videos keep their resolution; an mp4 with only sound is music', () async {
    Map<String, dynamic> report(List<Map<String, dynamic>> streams) => {'streams': streams, 'format': <String, dynamic>{}};
    const sound = {'codec_type': 'audio', 'codec_name': 'aac', 'sample_rate': '44100'};
    final video = await describeMedia('${directory.path}/a.mp4', 10, report([
      {'codec_type': 'video', 'width': 1920, 'height': 1080},
      sound,
    ]));
    expect((video.video, video.format, video.quality), (true, 'MP4', '1920×1080 · 44.1 kHz'));
    final music = await describeMedia('${directory.path}/a.mp4', 10, report([sound]));
    expect((music.video, music.format), (false, 'AAC'));
    expect((await describeMedia('${directory.path}/a.avi', 10, null)).video, isTrue);
  });

  test('repairs GBK tags stored as Latin-1 and leaves real Latin text alone', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    expect(await fixTagText('ÖÜ½ÜÂ×'), '周杰伦');
    for (final text in ['Björk', 'Sigur Rós', '周杰伦', 'Café del Mar', '']) {
      expect(await fixTagText(text), text);
    }
  });

  test('json survives a round trip and ignores wrong types', () {
    const media = LocalMedia(
      fingerprint: 'f',
      name: 'a.flac',
      size: 5,
      title: 't',
      artist: 'a',
      album: 'b',
      duration: Duration(seconds: 3),
      format: 'FLAC',
      bitrate: 900000,
      sampleRate: 44100,
      bitDepth: 16,
      cloudId: 'c',
    );
    expect(LocalMedia.fromJson(media.toJson()).toJson(), media.toJson());
    final odd = LocalMedia.fromJson({'name': 3, 'size': 'x', 'kind': 1});
    expect((odd.name, odd.size, odd.video), ('', 0, false));
  });

  test(
    'reads a real file with the bundled ffprobe',
    () async {
      final path = '${directory.path}/tone.flac';
      final made = await Process.run('ffmpeg', [
        '-v', 'error', '-f', 'lavfi', '-i', 'sine=duration=2:sample_rate=48000', //
        '-metadata', 'title=测试音', '-metadata', 'artist=猫', path,
      ]);
      expect(made.exitCode, 0);
      final media = await probeMedia(path, await File(path).length());
      expect((media.title, media.artist, media.format, media.sampleRate), ('测试音', '猫', 'FLAC', 48000));
      expect(media.duration.inSeconds, 2);
    },
    skip: hasFfmpeg() ? false : 'no ffmpeg here',
  );
}
