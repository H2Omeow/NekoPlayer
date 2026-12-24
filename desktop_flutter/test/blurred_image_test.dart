import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/ui/widgets/blurred_image.dart';

Future<Uint8List> _png(int width, int height) async {
  final recorder = ui.PictureRecorder();
  Canvas(recorder).drawRect(
    Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    Paint()..color = const Color(0xFF3366CC),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  final data = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return data!.buffer.asUint8List();
}

Widget _host(ImageProvider image, double sigma, {Color overlay = const Color(0x00000000)}) => Directionality(
  textDirection: TextDirection.ltr,
  child: Center(
    child: SizedBox(
      width: 800,
      height: 450,
      child: BlurredImage(
        image: image,
        sigma: sigma,
        overlay: overlay,
        fallback: const ColoredBox(
          key: ValueKey('fallback'),
          color: Color(0xFFFF0000),
        ),
      ),
    ),
  ),
);

void main() {
  setUp(() {
    imageCache.clear();
    imageCache.clearLiveImages();
  });

  testWidgets('blurs once at a reduced size instead of filtering every frame', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = (await tester.runAsync(() => _png(64, 48)))!;
    final provider = MemoryImage(bytes);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => precacheImage(provider, tester.element(find.byType(SizedBox))),
    );

    await tester.pumpWidget(_host(provider, 20));
    expect(find.byType(ImageFiltered), findsNothing);
    final first = tester.widget<RawImage>(find.byType(RawImage)).image!;
    // sigma 20 在 1/5 尺寸上算：远小于 800 像素宽的显示区域
    expect(first.width, lessThan(400));

    // 普通的重绘（比如视频的下一帧）不重新计算
    await tester.pumpWidget(_host(provider, 20));
    expect(
      identical(tester.widget<RawImage>(find.byType(RawImage)).image, first),
      isTrue,
    );

    // 模糊强度变了才重算；为 0 时直接显示原图
    await tester.pumpWidget(_host(provider, 0));
    expect(tester.widget<RawImage>(find.byType(RawImage)).image!.width, 64);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('draws the overlay into the same image', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    final provider = MemoryImage((await tester.runAsync(() => _png(64, 48)))!);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(
      () => precacheImage(provider, tester.element(find.byType(SizedBox))),
    );
    for (final sigma in [0.0, 20.0]) {
      await tester.pumpWidget(_host(provider, sigma, overlay: const Color(0x80000000)));
      final image = tester.widget<RawImage>(find.byType(RawImage)).image!;
      final data = (await tester.runAsync(() => image.toByteData()))!;
      final middle = (image.height ~/ 2 * image.width + image.width ~/ 2) * 4;
      expect(data.getUint8(middle), closeTo(0x33 / 2, 2), reason: '模糊 $sigma');
      expect(data.getUint8(middle + 2), closeTo(0xCC / 2, 2), reason: '模糊 $sigma');
      // 不用比原图还大
      expect(image.width, lessThanOrEqualTo(sigma == 0 ? 66 : 400));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('shows the fallback when the image cannot be decoded', (
    tester,
  ) async {
    final provider = MemoryImage(Uint8List.fromList(List<int>.filled(32, 7)));
    await tester.pumpWidget(_host(provider, 20));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 200)),
    );
    await tester.pump();
    expect(find.byKey(const ValueKey('fallback')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
