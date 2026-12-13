import 'package:flutter/widgets.dart';

/// 软件图标，与 Windows 的 `app_icon.ico`、Linux 的 `nekoplayer.png`、
/// Android 启动图标是同一张图（换图标时几处一起换）。
class AppIcon extends StatelessWidget {
  const AppIcon({super.key, this.size = 32, this.radius = 9});

  final double size;
  final double radius;

  static const asset = 'assets/app_icon.png';

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Image.asset(
        asset,
        width: size,
        height: size,
        fit: BoxFit.cover,
        filterQuality: FilterQuality.medium,
        // 旁边总有「NekoPlayer」文字，读屏不需要再念一遍
        excludeFromSemantics: true,
      ),
    );
  }
}
