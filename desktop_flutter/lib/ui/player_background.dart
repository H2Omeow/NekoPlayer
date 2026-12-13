import 'dart:io';

import 'package:flutter/material.dart';

import '../appearance_controller.dart';
import '../domain/library.dart';
import 'widgets/blurred_image.dart';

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
    return IgnorePointer(
      child: Stack(
        fit: StackFit.expand,
        children: [
          // 播放页有转动的唱片和滚动歌词，会持续重绘；模糊只算一次（见 BlurredImage）
          if (image == null)
            fallback
          else
            BlurredImage(
              image: image,
              sigma: appearance.effectiveBlur(
                appearance.playerBlur,
                MediaQuery.devicePixelRatioOf(context),
              ),
              fallback: fallback,
            ),
          ColoredBox(color: base.withValues(alpha: appearance.playerMask)),
        ],
      ),
    );
  }
}
