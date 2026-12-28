import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/portable.dart';
import 'package:nekoplayer_desktop/i18n/app_language.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

class _System extends PathProviderPlatform {
  @override
  Future<String?> getApplicationSupportPath() async => '/system/support';
  @override
  Future<String?> getDownloadsPath() async => '/system/downloads';
}

void main() {
  late Directory root;
  late PathProviderPlatform before;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('neko-portable-');
    before = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _System();
  });
  tearDown(() async {
    PathProviderPlatform.instance = before;
    await root.delete(recursive: true);
  });

  group('便携版', () {
    test('数据都放进旁边的文件夹，下载文件夹还是用户自己的', () async {
      final folder = p.join(root.path, 'UserData');
      usePortableFolder({'NEKOPLAYER_DATA_DIR': folder, 'LOCALAPPDATA': '/local'});
      expect((await getApplicationSupportDirectory()).path, folder);
      expect((await getApplicationCacheDirectory()).path, p.join(folder, 'cache'));
      expect(Directory(p.join(folder, 'cache')).existsSync(), isTrue);
      expect((await getDownloadsDirectory())!.path, '/system/downloads');
      expect(windowsLocalFolder({'NEKOPLAYER_DATA_DIR': folder, 'LOCALAPPDATA': '/local'}), folder);
    });

    test('安装版不受影响', () async {
      usePortableFolder({'LOCALAPPDATA': '/local'});
      expect(PathProviderPlatform.instance, isA<_System>());
      expect(windowsLocalFolder({'LOCALAPPDATA': '/local'}), p.join('/local', 'NekoPlayer'));
      expect(windowsLocalFolder({}), isNull);
    });
  });

  group('安装时选的语言', () {
    void installer(String text) => File(p.join(root.path, 'installer.ini')).writeAsStringSync(text);

    test('读安装程序写下的那一行，认不出来就当没有', () {
      expect(installerLanguageTag(root.path), isNull);
      installer('[NekoPlayer]\r\nLanguage=zh_TW\r\n');
      expect(installerLanguageTag(root.path), 'zh-TW');
      installer('[NekoPlayer]\r\nLanguage=en\r\n');
      expect(installerLanguageTag(root.path), 'en');
      installer('[NekoPlayer]\r\nLanguage=default\r\n');
      expect(installerLanguageTag(root.path), isNull);
    });

    test('没在软件里选过时用它；选过「跟随系统」就不再用', () async {
      SharedPreferencesAsyncPlatform.instance = InMemorySharedPreferencesAsync.empty();
      final preferences = SharedPreferencesAsync();
      TestWidgetsFlutterBinding.ensureInitialized();
      final first = AppLanguage(preferences: preferences, installed: () => 'ja');
      await first.initialize();
      expect(first.tag, 'ja');
      await first.setTag(systemLanguageTag);
      final again = AppLanguage(preferences: preferences, installed: () => 'ja');
      await again.initialize();
      expect(again.tag, systemLanguageTag);
      AppLanguage.instance = null;
    });
  });
}
