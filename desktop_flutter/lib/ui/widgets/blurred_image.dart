import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// 铺满父组件的模糊图片（壁纸、播放页背景）。
///
/// 以前用 `ImageFiltered` 实时模糊。Impeller 渲染器没有光栅缓存，
/// 界面每重绘一帧（播放视频时每秒 30–60 帧，播放页唱片转动时每秒 60 帧以上），
/// 整个窗口的高斯模糊就要重算一遍。这里只在图片、模糊强度或尺寸变化时算一次，
/// 之后每帧只是贴一张图。模糊后的图已经没有细节，所以按缩小的尺寸来算、显示时再放大，
/// 看起来一样，开销小得多。盖在上面的 [overlay] 也画进这张图：4K 屏上少铺一层整屏的半透明色。
class BlurredImage extends StatefulWidget {
  const BlurredImage({
    super.key,
    required this.image,
    required this.sigma,
    this.overlay = const Color(0x00000000),
    required this.fallback,
  });

  final ImageProvider image;

  /// 逻辑像素下的模糊强度，含义与 `ImageFilter.blur` 的 sigma 相同；0 表示不模糊。
  final double sigma;

  /// 盖在图片上的颜色，让上面的文字看得清。
  final Color overlay;

  /// 图片还没加载好、加载失败时显示。
  final Widget fallback;

  @override
  State<BlurredImage> createState() => _BlurredImageState();
}

class _BlurredImageState extends State<BlurredImage> {
  ImageStream? _stream;
  ImageStreamListener? _listener;
  ui.Image? _source;
  ui.Image? _ready;
  Object? _readyKey;
  bool _failed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolve();
  }

  @override
  void didUpdateWidget(BlurredImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) _resolve();
  }

  void _resolve() {
    final stream = widget.image.resolve(createLocalImageConfiguration(context));
    if (_stream != null && stream.key == _stream!.key) return;
    _stopListening();
    _stream = stream;
    _listener = ImageStreamListener(_onImage, onError: _onError);
    stream.addListener(_listener!);
  }

  // 监听器拿到的是图片的一份克隆，归这里所有，用完要释放。
  void _onImage(ImageInfo info, bool synchronousCall) {
    if (!mounted) {
      info.dispose();
      return;
    }
    setState(() {
      _source?.dispose();
      _source = info.image;
      _failed = false;
      _clearReady();
    });
  }

  void _onError(Object error, StackTrace? stack) {
    if (mounted) setState(() => _failed = true);
  }

  void _stopListening() {
    final stream = _stream;
    final listener = _listener;
    if (stream != null && listener != null) stream.removeListener(listener);
    _stream = null;
    _listener = null;
  }

  void _clearReady() {
    _ready?.dispose();
    _ready = null;
    _readyKey = null;
  }

  @override
  void dispose() {
    _stopListening();
    _clearReady();
    _source?.dispose();
    _source = null;
    super.dispose();
  }

  /// 结果按 64 逻辑像素取整的尺寸缓存，拖动窗口边框时不会每帧都重算。
  ui.Image _prepared(ui.Image source, Size size, double ratio) {
    final bucket = Size(
      (size.width / 64).ceil() * 64.0,
      (size.height / 64).ceil() * 64.0,
    );
    final key = (bucket, ratio, widget.sigma, widget.overlay, source);
    final cached = _ready;
    if (cached != null && _readyKey == key) return cached;

    final physicalSigma = widget.sigma * ratio;
    // 模糊越强，越能在小图上算：保证缩小后的 sigma 仍有 4 个像素，最多缩到 1/8。
    // 不模糊时和原图一样清楚就够了。
    final factor = physicalSigma > 0
        ? (4 / physicalSigma).clamp(0.125, 1.0).toDouble()
        : math.min(1.0, math.min(source.width / bucket.width, source.height / bucket.height) / ratio);
    final width = math.max(1, (bucket.width * ratio * factor).round());
    final height = math.max(1, (bucket.height * ratio * factor).round());
    final sigma = physicalSigma * factor;
    final target = Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
    final sourceSize = Size(source.width.toDouble(), source.height.toDouble());
    final fitted = applyBoxFit(BoxFit.cover, sourceSize, target.size);
    final sourceRect = Alignment.center.inscribe(
      fitted.source,
      Offset.zero & sourceSize,
    );

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    if (sigma > 0) {
      // clamp：边缘延伸像素。原来的 ImageFiltered 没指定时按 decal 处理，四周会渐隐成透明、透出底色
      canvas.saveLayer(
        target,
        Paint()
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: sigma,
            sigmaY: sigma,
            tileMode: TileMode.clamp,
          ),
      );
    }
    canvas.drawImageRect(
      source,
      sourceRect,
      target,
      Paint()..filterQuality = FilterQuality.medium,
    );
    if (sigma > 0) canvas.restore();
    canvas.drawRect(target, Paint()..color = widget.overlay);
    final picture = recorder.endRecording();
    final image = picture.toImageSync(width, height);
    picture.dispose();

    _ready?.dispose();
    _ready = image;
    _readyKey = key;
    return image;
  }

  @override
  Widget build(BuildContext context) {
    final source = _source;
    if (_failed || source == null) return widget.fallback;
    final ratio = MediaQuery.devicePixelRatioOf(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final plain = (widget.sigma <= 0 && widget.overlay.a == 0) || !size.isFinite || size.isEmpty;
        // RawImage 内部用的是克隆，原图的释放仍由这里负责
        return RawImage(
          image: plain ? source : _prepared(source, size, ratio),
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
        );
      },
    );
  }
}
