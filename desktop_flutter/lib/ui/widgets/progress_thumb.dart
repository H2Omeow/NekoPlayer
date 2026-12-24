import 'package:flutter/material.dart';

import '../../appearance_controller.dart';
import '../festival/lantern.dart';

/// 播放进度条的滑块；节日主题下是个小灯笼。
SliderComponentShape progressThumb(BuildContext context, double radius) =>
    AppearanceScope.maybeOf(context)?.festive ?? false
    ? LanternThumbShape(radius: radius)
    : RoundSliderThumbShape(enabledThumbRadius: radius);
