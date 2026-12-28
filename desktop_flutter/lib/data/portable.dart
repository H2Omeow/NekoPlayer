import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

/// Windows 便携版的数据文件夹；不是便携版时为 null。
///
/// 程序旁边有 portable.txt 时，启动器（windows/runner/data_folder.cpp）把旁边的 UserData 写进
/// 这个环境变量，窗口尺寸、网页组件的数据和日志已经放在那里，其余的由 [usePortableFolder] 放过去。
String? portableFolder([Map<String, String>? environment]) {
  final folder = (environment ?? Platform.environment)['NEKOPLAYER_DATA_DIR'];
  return folder == null || folder.isEmpty ? null : folder;
}

/// 原生部分放文件的地方，和启动器里的 LocalDataFolder 是同一个；取不到时为 null。
String? windowsLocalFolder([Map<String, String>? environment]) {
  final values = environment ?? Platform.environment;
  if (portableFolder(values) case final folder?) return folder;
  final root = values['LOCALAPPDATA'];
  return root == null || root.isEmpty ? null : p.join(root, 'NekoPlayer');
}

/// 在读任何设置之前调用：便携版的设置、登录信息和缓存都放进 [portableFolder]。
/// 登录信息仍然由 Windows 按账号加密，换一台电脑要重新登录。
void usePortableFolder([Map<String, String>? environment]) {
  final folder = portableFolder(environment);
  if (folder != null) PathProviderPlatform.instance = PortablePaths(folder, PathProviderPlatform.instance);
}

class PortablePaths extends PathProviderPlatform {
  PortablePaths(this.folder, this.system);

  final String folder;

  /// 「下载」「文档」这些还是用户自己的。
  final PathProviderPlatform system;

  static Future<String> _create(String path) async => (await Directory(path).create(recursive: true)).path;

  @override
  Future<String?> getApplicationSupportPath() => _create(folder);

  @override
  Future<String?> getApplicationCachePath() => _create(p.join(folder, 'cache'));

  @override
  Future<String?> getTemporaryPath() => system.getTemporaryPath();

  @override
  Future<String?> getApplicationDocumentsPath() => system.getApplicationDocumentsPath();

  @override
  Future<String?> getDownloadsPath() => system.getDownloadsPath();
}
