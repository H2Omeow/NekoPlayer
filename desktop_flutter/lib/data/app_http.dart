import 'dart:io';

import '../diagnostics/app_info.dart';

/// 所有网络请求（包括 Flutter 自己加载图片）都报 NekoPlayer 的名字。
/// 网易云的图片服务器会拒绝 Dart 默认的 `Dart/…`，封面全都出不来。
class AppHttpOverrides extends HttpOverrides {
  static final userAgent = 'NekoPlayer/${appVersion.split('+').first}';

  @override
  HttpClient createHttpClient(SecurityContext? context) => super.createHttpClient(context)..userAgent = userAgent;
}

/// 网易云的封面原图常有一两 MB，小图只要裁好的那份。
String sizedArtwork(Uri uri, int pixels) {
  if (!uri.host.endsWith('.music.126.net') || uri.hasQuery) return uri.toString();
  return uri.replace(query: 'param=${pixels}y$pixels').toString();
}
