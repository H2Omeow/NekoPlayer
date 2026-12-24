import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// 都是毫秒：[build] 和 [raster] 取中位数，[slow] 是较慢的 5% 从多少起。
typedef FrameSummary = ({int count, double build, double raster, double slow});

/// 最近几百帧各画了多久。有人说卡的时候，看是界面慢（build）还是显卡慢（raster）。
abstract final class FrameStats {
  static const _keep = 600;
  static final _frames = <({int build, int raster})>[];

  static void start() => SchedulerBinding.instance.addTimingsCallback(add);

  @visibleForTesting
  static void add(List<FrameTiming> timings) {
    for (final frame in timings) {
      _frames.add((build: frame.buildDuration.inMicroseconds, raster: frame.rasterDuration.inMicroseconds));
    }
    if (_frames.length > _keep) _frames.removeRange(0, _frames.length - _keep);
  }

  /// 帧数太少时说明不了什么，是 null。
  static FrameSummary? get summary {
    if (_frames.length < 30) return null;
    double at(double share, int Function(({int build, int raster})) value) {
      final sorted = _frames.map(value).toList()..sort();
      return sorted[((sorted.length - 1) * share).round()] / 1000;
    }

    return (
      count: _frames.length,
      build: at(0.5, (frame) => frame.build),
      raster: at(0.5, (frame) => frame.raster),
      slow: at(0.95, (frame) => frame.build + frame.raster),
    );
  }
}
