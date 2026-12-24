import 'dart:convert';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/widgets/still_image.dart';

/// 红、蓝两帧循环，每帧 40 毫秒。
final animated = base64Decode(
  'R0lGODlhAgACAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQABAAAACwAAAAAAgACAAAIBgABCAQQEAAh+QQBBAABACwAAAAAAgACAIEAAP8AAAAAAAAAAAAIBgABCAQQEAA7',
);

void main() {
  /// 图片显示出来以后，还会不会一直要求重画。
  Future<bool> keepsPainting(WidgetTester tester, ImageProvider image) async {
    await tester.pumpWidget(Image(image: image, width: 20, height: 20));
    var frames = 0;
    for (var step = 0; step < 16; step++) {
      // 解码在真的时间里做，换帧跟着测试的时钟走
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      if (step >= 8 && tester.binding.hasScheduledFrame) frames++;
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    return frames > 2;
  }

  testWidgets('动图会一直要求重画，只留第一帧就不会', (tester) async {
    final raw = MemoryImage(animated);
    expect(await keepsPainting(tester, raw), isTrue);
    await tester.pumpWidget(const SizedBox());
    expect(await keepsPainting(tester, StillImage(raw)), isFalse);
    expect(tester.widget<Image>(find.byType(Image)).image, StillImage(raw));
  });

  testWidgets('和会动的那份在缓存里分开存', (tester) async {
    final raw = ResizeImage(MemoryImage(animated), width: 1);
    final moving = await raw.obtainKey(ImageConfiguration.empty);
    final still = await StillImage(raw).obtainKey(ImageConfiguration.empty);
    expect(still, isNot(moving));
    expect(still, await StillImage(raw).obtainKey(ImageConfiguration.empty));
  });
}
