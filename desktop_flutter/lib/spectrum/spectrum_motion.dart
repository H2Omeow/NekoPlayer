import 'dart:math';
import 'dart:typed_data';

import 'spectrum_analyzer.dart';

/// 让频谱动得好看：升得快、落得慢，鼓点单独算，音量小的歌也撑得起来。
/// 按真实时间算，60Hz 和 144Hz 的屏幕上快慢一样。安卓的 SpectrumMotion.kt 是同一套算法。
class SpectrumMotion {
  final levels = Float64List(spectrumBands);
  final peaks = Float64List(spectrumBands);
  final _hold = Float64List(spectrumBands);
  final _target = Float64List(spectrumBands);

  /// 这首歌现在大概有多响，用来把小声的歌放大一些。
  double loudness = .7;

  /// 鼓点，0 到 1，敲一下就跳起来再落下。
  double pulse = 0;
  double _bass = 0;

  /// 转了多少，弧度。
  double rotation = 0;

  /// 低音是前多少段（约 200 赫兹以下）。
  static const _bassBands = 18;

  /// 全都落下来了，不用再画。
  bool get resting => pulse < .004 && levels.every((level) => level < .004) && peaks.every((peak) => peak < .004);

  void reset() {
    levels.fillRange(0, spectrumBands, 0);
    peaks.fillRange(0, spectrumBands, 0);
    pulse = 0;
    _bass = 0;
  }

  /// 往前走 [seconds] 秒。[bands] 是现在的声音，没有声音（暂停）是 null；[smooth] 0 到 1，越大越柔和。
  void step(Float64List? bands, double seconds, double smooth) {
    final elapsed = seconds.clamp(0.0, .1);
    if (bands == null) {
      _target.fillRange(0, spectrumBands, 0);
      _bass *= exp(-elapsed / .35);
    } else {
      var loudest = 0.0;
      for (final band in bands) {
        if (band > loudest) loudest = band;
      }
      loudness += (loudest - loudness) * (1 - exp(-elapsed / (loudest > loudness ? .3 : 6)));
      final gain = .95 / max(loudness, .45);
      var bass = 0.0;
      for (var band = 0; band < _bassBands; band++) {
        bass += bands[band] * gain;
      }
      bass /= _bassBands;
      // 比刚才的平均响出一截才算一下鼓点
      pulse = max(pulse, ((bass - _bass) * 4 - .12).clamp(0.0, 1.0));
      _bass += (bass - _bass) * (1 - exp(-elapsed / .35));
      for (var band = 0; band < spectrumBands; band++) {
        final before = bands[max(band - 1, 0)];
        final after = bands[min(band + 1, spectrumBands - 1)];
        final value = ((before + bands[band] * 2 + after) / 4 * gain).clamp(0.0, 1.0);
        // 弱的更弱，起伏才分明
        _target[band] = value * value;
      }
    }
    final rise = 1 - exp(-elapsed / (.015 + .06 * smooth));
    final fall = 1 - exp(-elapsed / (.05 + .35 * smooth));
    for (var band = 0; band < spectrumBands; band++) {
      final gap = _target[band] - levels[band];
      levels[band] += gap * (gap > 0 ? rise : fall);
      if (levels[band] >= peaks[band]) {
        peaks[band] = levels[band];
        _hold[band] = .3;
      } else if (_hold[band] > 0) {
        _hold[band] -= elapsed;
      } else {
        peaks[band] = max(levels[band], peaks[band] - .7 * elapsed);
      }
    }
    pulse *= exp(-elapsed / .16);
  }

  /// 从低音 0 到高音 1 之间某个位置有多高。
  static double at(Float64List values, double t) {
    final place = t.clamp(0.0, 1.0) * (spectrumBands - 1);
    final whole = min(place.floor(), spectrumBands - 2);
    return values[whole] + (values[whole + 1] - values[whole]) * (place - whole);
  }

  /// 拿不到声音时用的：慢慢起伏，像在呼吸，不假装跟着鼓点。
  static void soft(double seconds, Float64List out) {
    for (var band = 0; band < spectrumBands; band++) {
      final wave = sin(seconds * 1.7 + band * .21) * .5 + sin(seconds * 2.6 - band * .13) * .3 + sin(seconds * .9 + band * .05) * .2;
      out[band] = (.5 + .16 * wave) * (1 - .35 * band / spectrumBands);
    }
  }
}
