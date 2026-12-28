import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../shared_assets.dart';

/// 字体登记在 shared_assets 包里，名字前面要带上包名。
const bundledCjkFamily = 'packages/shared_assets/Neko CJK';

void registerBundledFontLicense() {
  LicenseRegistry.addLicense(() async* {
    final license = await rootBundle.loadString('$sharedAssets/fonts/OFL.txt');
    yield LicenseEntryWithLineBreaks(['Noto Sans CJK'], license);
  });
}
