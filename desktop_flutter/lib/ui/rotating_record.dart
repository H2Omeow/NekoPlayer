import 'package:flutter/material.dart';

import '../appearance_controller.dart';

class RotatingRecord extends StatefulWidget {
  const RotatingRecord({super.key, required this.playing, required this.child});
  final bool playing;
  final Widget child;

  @override
  State<RotatingRecord> createState() => _RotatingRecordState();
}

class _RotatingRecordState extends State<RotatingRecord>
    with SingleTickerProviderStateMixin {
  late final AnimationController rotation;

  @override
  void initState() {
    super.initState();
    rotation = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 20),
    );
  }

  void updateAnimation() {
    // 转一帧就要重画整个窗口，性能模式下不转
    final motion =
        !MediaQuery.disableAnimationsOf(context) &&
        !(AppearanceScope.maybeOf(context)?.performanceUiEnabled ?? false);
    if (widget.playing && motion) {
      if (!rotation.isAnimating) rotation.repeat();
    } else {
      rotation.stop();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    updateAnimation();
  }

  @override
  void didUpdateWidget(RotatingRecord oldWidget) {
    super.didUpdateWidget(oldWidget);
    updateAnimation();
  }

  @override
  void dispose() {
    rotation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: RotationTransition(
      turns: rotation,
      child: ClipOval(child: widget.child),
    ),
  );
}
