import 'dart:io';

import 'package:flutter/material.dart';

import '../appearance_controller.dart';
import '../domain/library.dart';
import 'widgets/blurred_image.dart';

/// 全屏播放页自己铺满了窗口，应用的壁纸不用再画。
/// Windows 上每一帧都要重画整个窗口，4K 屏上少铺两层省得多。
final playerCoversWindow = ValueNotifier<bool>(false);

class PlayerBackdrop extends StatelessWidget {
  const PlayerBackdrop({
    super.key,
    required this.appearance,
    required this.track,
  });
  final AppearanceController appearance;
  final Track? track;

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context).colorScheme.surface;
    final fallback = ColoredBox(color: base);
    ImageProvider? image;
    switch (appearance.playerBackground) {
      case PlayerBackground.solid:
        return fallback;
      case PlayerBackground.cover:
        final uri = Uri.tryParse(track?.online?.artwork ?? '');
        if (uri != null &&
            ['http', 'https'].contains(uri.scheme) &&
            uri.host.isNotEmpty &&
            uri.userInfo.isEmpty) {
          image = ResizeImage(NetworkImage(uri.toString()), width: 1280, height: 720);
        }
      case PlayerBackground.wallpaper:
        if (appearance.wallpaper != null) {
          image = ResizeImage(FileImage(File(appearance.wallpaper!)), width: 1280, height: 720);
        }
    }
    if (image == null) return fallback;
    return IgnorePointer(
      // 播放页有转动的唱片和滚动歌词，会持续重绘；模糊只算一次（见 BlurredImage）
      child: BlurredImage(
        image: image,
        sigma: appearance.effectiveBlur(
          appearance.playerBlur,
          MediaQuery.devicePixelRatioOf(context),
        ),
        overlay: base.withValues(alpha: appearance.playerMask),
        fallback: fallback,
      ),
    );
  }
}
