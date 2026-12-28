import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/domain/library.dart';
import 'package:nekoplayer_desktop/domain/online_music.dart';
import 'package:nekoplayer_desktop/playback/pcm_sink.dart';
import 'package:nekoplayer_desktop/spectrum/spectrum_analyzer.dart';
import 'package:nekoplayer_desktop/spectrum/spectrum_decoder.dart';
import 'package:nekoplayer_desktop/spectrum/spectrum_feed.dart';
import 'package:nekoplayer_desktop/spectrum/spectrum_motion.dart';
import 'package:nekoplayer_desktop/spectrum/spectrum_settings.dart';

import 'fakes.dart';

/// 两端测试用的同一段声音：每半秒一下鼓，加上中高音。
int sample(int index, int rate) {
  final t = index / rate;
  final beat = t % .5;
  final value =
      .5 * sin(2 * pi * 60 * t) * exp(-beat * 8) + .2 * sin(2 * pi * 440 * t) + .1 * sin(2 * pi * 3000 * t) + .05 * sin(2 * pi * 9000 * t);
  return (value * 32767 + .5).floor().clamp(-32768, 32767);
}

/// 到 [end] 秒为止的一个窗口。
Int16List window(SpectrumAnalyzer analyzer, double end) {
  final last = (end * analyzer.sampleRate).round();
  return Int16List.fromList([for (var index = last - analyzer.size; index < last; index++) sample(index, analyzer.sampleRate)]);
}

double round6(double value) => (value * 1000000).round() / 1000000;

/// 两端核对用的结果：几种采样率各算一次，再走一秒半的动作。
Map<String, dynamic> vectors() {
  final bands = Float64List(spectrumBands);
  final analysis = <String, dynamic>{};
  for (final rate in [48000, 44100, 24000, 16000]) {
    final analyzer = SpectrumAnalyzer(rate);
    analyzer.analyze(window(analyzer, 1.02), bands);
    analysis['$rate'] = bands.map(round6).toList();
  }
  final motion = SpectrumMotion();
  final analyzer = SpectrumAnalyzer(44100);
  List<double> state() => [...motion.levels, ...motion.peaks, motion.pulse, motion.loudness].map(round6).toList();
  for (var frame = 0; frame < 62; frame++) {
    analyzer.analyze(window(analyzer, .1 + frame / 60), bands);
    motion.step(bands, 1 / 60, .5);
  }
  final playing = state();
  for (var frame = 0; frame < 30; frame++) {
    motion.step(null, 1 / 60, .5);
  }
  SpectrumMotion.soft(12.5, bands);
  return {'analysis': analysis, 'playing': playing, 'paused': state(), 'soft': bands.map(round6).toList()};
}

void main() {
  test('算出来的和两端共用的测试数据一致', () {
    final file = File('../shared_assets/test_data/spectrum.json');
    if (Platform.environment['NEKO_WRITE_VECTORS'] != null) file.writeAsStringSync('${jsonEncode(vectors())}\n');
    expect(jsonDecode(file.readAsStringSync()), jsonDecode(jsonEncode(vectors())));
  });

  test('正弦波落在它该在的那一段，静音是零', () {
    for (final rate in [24000, 48000]) {
      final analyzer = SpectrumAnalyzer(rate);
      final bands = Float64List(spectrumBands);
      for (final hertz in [100.0, 1000.0, 6000.0]) {
        final tone = Int16List.fromList([for (var i = 0; i < analyzer.size; i++) (sin(2 * pi * hertz * i / rate) * 16000).round()]);
        analyzer.analyze(tone, bands);
        final loudest = bands.indexOf(bands.reduce(max));
        final middle = sqrt(SpectrumAnalyzer.edge(loudest) * SpectrumAnalyzer.edge(loudest + 1));
        expect((middle - hertz).abs(), lessThan(max(rate / analyzer.size, hertz * .12)), reason: '$rate $hertz');
      }
      analyzer.analyze(Int16List(analyzer.size), bands);
      expect(bands.every((band) => band == 0), isTrue);
    }
  });

  test('升得快落得慢，不管屏幕多少赫兹走得一样快，停了会落到底', () {
    final loud = Float64List(spectrumBands)..fillRange(0, spectrumBands, .9);
    List<double> run(int rate) {
      final motion = SpectrumMotion();
      for (var frame = 0; frame < rate ~/ 10; frame++) {
        motion.step(loud, 1 / rate, .5);
      }
      final up = motion.levels[30];
      for (var frame = 0; frame < rate ~/ 10; frame++) {
        motion.step(null, 1 / rate, .5);
      }
      return [up, motion.levels[30]];
    }

    final slow = run(60), fast = run(144);
    expect(slow[0], greaterThan(.8));
    expect(slow[1], greaterThan(slow[0] * .5), reason: '十分之一秒里落不到一半');
    expect(fast[0], closeTo(slow[0], .02));
    expect(fast[1], closeTo(slow[1], .02));

    final motion = SpectrumMotion()..step(loud, .016, .5);
    var frames = 0;
    while (!motion.resting) {
      motion.step(null, 1 / 60, .5);
      expect(++frames, lessThan(300));
    }
  });

  test('小声的歌也撑得起来，持续的低音不算鼓点', () {
    final quiet = Float64List(spectrumBands)..fillRange(0, spectrumBands, .5);
    final motion = SpectrumMotion();
    for (var frame = 0; frame < 1200; frame++) {
      motion.step(quiet, 1 / 60, .5);
    }
    expect(motion.levels[30], greaterThan(.7));
    expect(motion.pulse, lessThan(.01));
    final kick = Float64List.fromList(quiet)..fillRange(0, 18, .9);
    motion.step(kick, 1 / 60, .5);
    expect(motion.pulse, greaterThan(.4));
  });

  test('从封面取颜色：彩色的取两种，黑白的用浅灰', () {
    List<int> image(Map<Color, int> parts) => [
      for (final part in parts.entries)
        for (var i = 0; i < part.value; i++) ...[(part.key.r * 255).round(), (part.key.g * 255).round(), (part.key.b * 255).round(), 255],
    ];
    double hue(Color color) => HSVColor.fromColor(color).hue;
    final two = coverColors(image({const Color(0xFFC02040): 60, const Color(0xFF2040A0): 40, const Color(0xFFEEEEEE): 300}));
    expect(hue(two.$1), closeTo(hue(const Color(0xFFC02040)), 2));
    expect(hue(two.$2), closeTo(hue(const Color(0xFF2040A0)), 2));
    final one = coverColors(image({const Color(0xFF108040): 100}));
    expect(one.$1, isNot(one.$2));
    expect(coverColors(image({const Color(0xFF777777): 100})).$1, const Color(0xFFE8E6EE));
    expect(coverColors(const []).$1, const Color(0xFFE8E6EE));
  });

  test('设置能存能读，坏的项用默认值', () async {
    const mine = SpectrumSettings(
      enabled: false, style: SpectrumStyle.wave, theme: SpectrumTheme.custom, color: Color(0xFF123456), height: 1.4, //
      smooth: .2, bars: 100, rotate: false, beat: false, peaks: true, glow: false, online: false,
    );
    expect(SpectrumSettings.fromJson(jsonDecode(jsonEncode(mine.toJson()))), mine);
    final repaired = SpectrumSettings.fromJson({'bars': 9999, 'height': 'x', 'style': 3, 'theme': 'none', 'enabled': 'no'});
    expect(repaired, const SpectrumSettings(bars: SpectrumSettings.maxBars));

    String? saved;
    final controller = SpectrumController(read: () async => saved, write: (value) async => saved = value);
    await controller.load();
    controller
      ..update(mine)
      ..dispose();
    final again = SpectrumController(read: () async => saved, write: (_) async {});
    await again.load();
    expect(again.settings, mine);
    again.dispose();
  });

  group('另外解一遍', () {
    late Directory folder;
    late File song;
    const rate = 44100;
    setUpAll(() async {
      folder = await Directory.systemTemp.createTemp('neko-spectrum');
      song = File('${folder.path}/歌.wav');
      const count = rate * 6;
      final data = ByteData(44 + count * 2);
      void text(int at, String value) => [for (var i = 0; i < value.length; i++) data.setUint8(at + i, value.codeUnitAt(i))];
      text(0, 'RIFF');
      data.setUint32(4, 36 + count * 2, Endian.little);
      text(8, 'WAVEfmt ');
      data
        ..setUint32(16, 16, Endian.little)
        ..setUint16(20, 1, Endian.little)
        ..setUint16(22, 1, Endian.little)
        ..setUint32(24, rate, Endian.little)
        ..setUint32(28, rate * 2, Endian.little)
        ..setUint16(32, 2, Endian.little)
        ..setUint16(34, 16, Endian.little);
      text(36, 'data');
      data.setUint32(40, count * 2, Endian.little);
      for (var i = 0; i < count; i++) {
        data.setInt16(44 + i * 2, sample(i, rate), Endian.little);
      }
      await song.writeAsBytes(data.buffer.asUint8List());
    });
    tearDownAll(() => folder.delete(recursive: true));

    Future<void> until(bool Function() ready) async {
      for (var i = 0; i < 500 && !ready(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      expect(ready(), isTrue);
    }

    test('按歌曲里的时间取，和直接算的差不多', () async {
      final decoder = SpectrumDecoder.open('ffmpeg', (start) => ['-v', 'error', '-ss', '${start.inMilliseconds / 1000}', '-i', song.path], start: const Duration(seconds: 1));
      await until(() => decoder.finished);
      expect(decoder.end.inMilliseconds, closeTo(6000, 60));
      final got = Float64List(spectrumBands), want = Float64List(spectrumBands);
      expect(decoder.read(const Duration(milliseconds: 500), got), isFalse, reason: '在开始之前');
      expect(decoder.read(const Duration(seconds: 3), got), isTrue);
      final direct = SpectrumAnalyzer(rate)..analyze(window(SpectrumAnalyzer(rate), 3 + 1024 / rate), want);
      expect(direct.size, 2048);
      for (var band = 0; band < spectrumBands; band++) {
        if (want[band] > .4) expect(got[band], closeTo(want[band], .06), reason: '第 $band 段');
      }
      expect(decoder.read(const Duration(seconds: 7), got), isFalse);
      decoder.dispose();
    });

    test('没有 FFmpeg 或文件坏了，就说拿不到', () async {
      for (final (command, path) in [('/没有这个程序', song.path), ('ffmpeg', '${folder.path}/没有.wav')]) {
        final decoder = SpectrumDecoder.open(command, (_) => ['-v', 'error', '-i', path], start: Duration.zero);
        await until(() => decoder.finished);
        expect(decoder.failed, isTrue);
        decoder.dispose();
      }
    });

    test('跟着播放走：暂停没有声音，拖动后接着有，关掉就不再解', () async {
      final engine = _Engine(song.path)
        ..playing = true
        ..position = const Duration(seconds: 2);
      final feed = SpectrumFeed(engine, decoder: 'ffmpeg');
      final bands = Float64List(spectrumBands);
      expect(feed.read(bands), SpectrumSound.silent, reason: '还没打开');
      feed.open();
      await until(() => feed.read(bands) == SpectrumSound.heard);
      expect(bands.any((band) => band > .5), isTrue);
      engine.position = const Duration(milliseconds: 200);
      await until(() => feed.read(bands) == SpectrumSound.heard);
      engine.playing = false;
      expect(feed.read(bands), SpectrumSound.silent);
      feed.close();
      engine.playing = true;
      expect(feed.read(bands), SpectrumSound.silent);
    });

    test('在线歌曲优先用存着的文件；不让取就用柔和的起伏', () async {
      addTearDown(() => SpectrumFeed.storedFile = null);
      const online = OnlineSong(provider: MusicProvider.netease, id: '1', title: '歌', artist: '人');
      final engine = _Engine('online:1', online: online, audio: ResolvedAudio(Uri.parse('https://example.invalid/a.mp3'), 'exhigh'))..playing = true;
      final bands = Float64List(spectrumBands);
      SpectrumFeed.storedFile = (_) async => song.uri;
      final feed = SpectrumFeed(engine, decoder: 'ffmpeg')
        ..online = false
        ..open();
      await until(() => feed.read(bands) == SpectrumSound.heard);
      feed.close();
      SpectrumFeed.storedFile = null;
      feed.open();
      await until(() => feed.read(bands) == SpectrumSound.soft);
      feed.close();
    });
  }, skip: Process.runSync('which', ['ffmpeg']).exitCode == 0 ? null : '这台电脑没有 FFmpeg');

  test('从混音器里取的是刚放出去的声音，不看时不留', () async {
    final library = Platform.environment['NEKO_DSP_LIBRARY'];
    if (library == null) return markTestSkipped('没有编译好的混音器');
    final sink = PcmSink(library: DynamicLibrary.open(library), silent: true);
    final render = sink.library.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Int16>, Int32), int Function(Pointer<Void>, Pointer<Int16>, int)>('neko_sink_render_test');
    final buffer = calloc<Int16>(9600);
    void play(int from) {
      for (var i = 0; i < 4800; i++) {
        buffer[i * 2] = from + i;
        buffer[i * 2 + 1] = from + i;
      }
      expect(sink.write(buffer, 9600), 9600);
      expect(render(sink.handle, buffer, 4800), 0);
    }

    sink
      ..pause(false)
      ..volume(.1);
    play(0);
    expect(sink.recent(buffer, 2048), isFalse, reason: '没人看时不留');
    sink.watch(true);
    for (var round = 0; round < 6; round++) {
      play(round * 4800);
    }
    expect(sink.recent(buffer, 2048), isTrue);
    expect([buffer[0], buffer[2047]], [6 * 4800 - 2048, 6 * 4800 - 1], reason: '音量调小不影响');
    calloc.free(buffer);
    sink.dispose();
  });
}

class _Engine extends FakeEngine {
  _Engine(String path, {OnlineSong? online, this.audio}) : track = Track(path: path, title: '歌', artist: '人', online: online);
  final Track track;
  final ResolvedAudio? audio;
  @override
  Track? get currentTrack => track;
  @override
  ResolvedAudio? get currentAudio => audio;
}
