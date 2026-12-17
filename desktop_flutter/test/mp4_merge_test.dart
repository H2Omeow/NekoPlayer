import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/video/mp4_merge.dart';

void main() {
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('neko-mp4-'));
  tearDown(() => folder.deleteSync(recursive: true));
  final hasTools = ['ffmpeg', 'ffprobe'].every((name) {
    try {
      return Process.runSync(name, ['-version']).exitCode == 0;
    } on ProcessException {
      return false;
    }
  });

  test('画面和声音合成一个文件，内容一帧不差', () async {
    final video = File('${folder.path}/v.m4s'), audio = File('${folder.path}/a.m4s');
    for (final (input, codec, output) in [
      ('testsrc=d=8:s=320x180:r=25', ['-c:v', 'mpeg4', '-g', '25'], video),
      ('sine=d=8', ['-c:a', 'aac'], audio),
    ]) {
      final made = Process.runSync('ffmpeg', [
        '-v', 'error', '-f', 'lavfi', '-i', input, ...codec, //
        '-movflags', '+dash+frag_keyframe', '-frag_duration', '2000000', '-f', 'mp4', output.path,
      ]);
      expect(made.exitCode, 0, reason: '${made.stderr}');
    }
    final merged = File('${folder.path}/out.mp4');
    await mergeMp4(video, audio, merged);

    String hash(File file, String stream) =>
        '${Process.runSync('ffmpeg', ['-v', 'error', '-i', file.path, '-map', '0:$stream', '-c', 'copy', '-f', 'md5', '-']).stdout}';
    expect(hash(merged, 'v'), hash(video, 'v'));
    expect(hash(merged, 'a'), hash(audio, 'a'));
    final decoded = Process.runSync('ffmpeg', ['-v', 'error', '-i', merged.path, '-f', 'null', '-']);
    expect('${decoded.stderr}', isEmpty);
    final info = jsonDecode('${Process.runSync('ffprobe', ['-v', 'error', '-show_format', '-of', 'json', merged.path]).stdout}') as Map;
    expect(double.parse('${(info['format'] as Map)['duration']}'), closeTo(8, .2));
  }, skip: hasTools ? false : '这台机器没有 ffmpeg');

  test('不是分片 mp4 就明说，不留下坏文件', () async {
    final bad = File('${folder.path}/bad')..writeAsBytesSync(utf8.encode('not a movie at all'));
    await expectLater(mergeMp4(bad, bad, File('${folder.path}/out.mp4')), throwsA(isA<Mp4Exception>()));
    expect(File('${folder.path}/out.mp4').existsSync(), isFalse);
  });
}
