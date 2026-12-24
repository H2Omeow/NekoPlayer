import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/playback/sound_handoff.dart';

/// 按测试时钟走的播放器：点播放后隔 [startDelay] 才真正出声，跳转后隔 [loading] 才缓冲好。
class SimulatedSide implements SoundSide {
  SimulatedSide(
    this._now, {
    Duration at = Duration.zero,
    this.startDelay = Duration.zero,
    this.loading = Duration.zero,
    this.rate = 1,
  }) : _at = at,
       _readyAt = _now().add(loading);

  final DateTime Function() _now;
  final Duration startDelay;
  final Duration loading;
  Duration _at;
  DateTime _since = DateTime(0);
  DateTime _readyAt;
  double gain = 1;
  int seeks = 0;

  @override
  Duration duration = const Duration(minutes: 5);
  @override
  final double rate;
  @override
  bool playing = false;

  /// 真的有声音出来的时候才算。
  double get heard => playing && !_now().isBefore(_since) ? gain : 0;

  @override
  Duration get position =>
      playing && _now().isAfter(_since) ? _at + _now().difference(_since) * rate : _at;
  @override
  Duration get buffered => _now().isBefore(_readyAt) ? position : position + const Duration(seconds: 30);

  @override
  Future<void> play() async {
    if (playing) return;
    playing = true;
    final from = _readyAt.isAfter(_now()) ? _readyAt : _now();
    _since = from.add(startDelay);
  }

  @override
  Future<void> pause() async {
    _at = position;
    playing = false;
  }

  @override
  Future<void> seek(Duration position) async {
    seeks++;
    _at = position;
    _since = _now().add(startDelay);
    _readyAt = _now().add(loading);
  }

  @override
  Future<void> setGain(double gain) async => this.gain = gain;
}

void main() {
  late SimulatedSide video;
  late SimulatedSide music;
  late bool cancelled;

  /// 跑到换完为止，每 5 毫秒看一次有没有出现没声音的瞬间。
  Future<bool> run(WidgetTester tester, {void Function(int step)? onStep}) async {
    final start = video.position + SoundHandoff.lead * video.rate;
    music
      .._at = start
      ..gain = 0;
    bool? result;
    SoundHandoff(from: video, to: music, cancelled: () => cancelled).run(start).then((value) => result = value).ignore();
    for (var step = 0; step < 16000 && result == null; step++) {
      onStep?.call(step);
      await tester.pump(const Duration(milliseconds: 5));
      if (video.playing) expect(video.heard + music.heard, greaterThan(.9), reason: '第 ${step * 5} 毫秒没有声音');
    }
    expect(result, isNotNull, reason: '一直没有结束');
    return result!;
  }

  void expectAligned() {
    expect((music.gain, video.gain, music.playing), (1, 0, true));
    expect((music.position - video.position).inMilliseconds.abs(), lessThan(75));
  }

  Future<void> prepare(WidgetTester tester, {Duration startDelay = Duration.zero, Duration loading = Duration.zero, double rate = 1, double musicRate = 1}) async {
    cancelled = false;
    DateTime now() => tester.binding.clock.now();
    video = SimulatedSide(now, at: const Duration(seconds: 40), rate: rate);
    await video.play();
    music = SimulatedSide(now, startDelay: startDelay, loading: loading, rate: musicRate);
  }

  for (final delay in const [0, 60, 200, 450]) {
    testWidgets('出声要等 $delay 毫秒的设备上也对得齐，全程有声音', (tester) async {
      await prepare(tester, startDelay: Duration(milliseconds: delay), loading: const Duration(milliseconds: 400));
      expect(await run(tester), isTrue);
      expectAligned();
    });
  }

  testWidgets('缓冲太慢、视频已经放过去时换个更远的地方再等', (tester) async {
    await prepare(tester, loading: const Duration(milliseconds: 2600), startDelay: const Duration(milliseconds: 50));
    expect(await run(tester), isTrue);
    expect(music.seeks, greaterThan(0));
    expectAligned();
  });

  testWidgets('中途拖了进度也能跟上', (tester) async {
    await prepare(tester, loading: const Duration(milliseconds: 300));
    expect(await run(tester, onStep: (step) => step == 100 ? video.seek(const Duration(minutes: 2)) : null), isTrue);
    expect(video.position, greaterThan(const Duration(minutes: 2)));
    expectAligned();
  });

  testWidgets('两边速度不一样时在对上的那一刻换', (tester) async {
    await prepare(tester, rate: 2, loading: const Duration(milliseconds: 300));
    expect(await run(tester), isTrue);
    expect((music.gain, video.gain), (1, 0));
    expect((music.position - video.position).inMilliseconds.abs(), lessThan(400));
  });

  testWidgets('视频暂停了、快放完了、用户改主意时不换，也不出声', (tester) async {
    await prepare(tester);
    expect(await run(tester, onStep: (step) => step == 60 ? video.pause() : null), isFalse);
    expect((music.playing, music.gain), (false, 0));

    await prepare(tester, loading: const Duration(seconds: 2));
    video.duration = const Duration(seconds: 43);
    expect(await run(tester), isFalse);
    expect(music.playing, isFalse);

    await prepare(tester, loading: const Duration(seconds: 2));
    expect(await run(tester, onStep: (step) => step == 60 ? cancelled = true : null), isFalse);
    expect(music.playing, isFalse);
  });

  testWidgets('音乐一直加载不出来时不会等个没完', (tester) async {
    await prepare(tester, loading: const Duration(minutes: 5));
    expect(await run(tester), isFalse);
    expect(video.gain, 1);
  });
}
