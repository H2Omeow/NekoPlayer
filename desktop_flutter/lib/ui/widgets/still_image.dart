import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

/// 动图只显示第一帧。
///
/// 窗口里随便哪个角落动一下，Flutter 都要把整个窗口重画一遍：视频明明暂停了，
/// 一个会动的头像就能让 4K 窗口每秒重画二十多次。
class StillImage extends ImageProvider<Object> {
  const StillImage(this.source);

  final ImageProvider<Object> source;

  @override
  Future<Object> obtainKey(ImageConfiguration configuration) =>
      source.obtainKey(configuration).then((key) => (StillImage, key));

  @override
  ImageStreamCompleter loadImage(Object key, ImageDecoderCallback decode) => source.loadImage(
    (key as (Type, Object)).$2,
    (buffer, {getTargetSize}) async => _FirstFrame(await decode(buffer, getTargetSize: getTargetSize)),
  );

  @override
  bool operator ==(Object other) => other is StillImage && other.source == source;

  @override
  int get hashCode => Object.hash(StillImage, source);
}

class _FirstFrame implements ui.Codec {
  _FirstFrame(this._codec);

  final ui.Codec _codec;

  @override
  int get frameCount => 1;

  @override
  int get repetitionCount => 0;

  @override
  Future<ui.FrameInfo> getNextFrame() => _codec.getNextFrame();

  @override
  void dispose() => _codec.dispose();
}
