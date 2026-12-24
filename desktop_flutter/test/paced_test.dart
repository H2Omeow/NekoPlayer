import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/widgets/paced.dart';

void main() {
  test('缓冲每次只多一点时，走够一截才重画；换视频归零马上跟上', () {
    final source = ValueNotifier(Duration.zero);
    final shown = PacedBuffer(source, const Duration(minutes: 10));
    var painted = 0;
    shown.addListener(() => painted++);

    // 一分钟的内容分 1500 小段到达
    for (var i = 1; i <= 1500; i++) {
      source.value = Duration(milliseconds: i * 40);
    }
    expect(painted, 20);
    expect(source.value - shown.value, lessThan(const Duration(seconds: 3)));

    source.value = const Duration(seconds: 20);
    expect(shown.value, const Duration(seconds: 20));
    source.value = Duration.zero;
    expect(shown.value, Duration.zero);

    shown.dispose();
    source.value = const Duration(seconds: 9);
    source.dispose();
  });
}
