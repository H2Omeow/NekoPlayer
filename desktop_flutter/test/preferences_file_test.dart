import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/data/preferences_file.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late Directory folder;
  late File file;

  setUp(() async {
    folder = await Directory.systemTemp.createTemp('neko-preferences-');
    file = File('${folder.path}/shared_preferences.json');
    SharedPreferences.resetStatic();
  });

  tearDown(() => folder.delete(recursive: true));

  Map<String, dynamic> saved() => jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;

  test('新旧两套接口轮流保存，谁也不盖掉谁', () async {
    file.writeAsStringSync('{"flutter.cookie":"旧的","library":"旧的","volume":0.5,"tags":["a","b"]}');
    await PreferencesFile.install(file: file);
    final legacy = await SharedPreferences.getInstance();
    final modern = SharedPreferencesAsync();
    expect(legacy.getString('cookie'), '旧的');
    expect(await modern.getDouble('volume'), 0.5);
    expect(await modern.getStringList('tags'), ['a', 'b']);

    await legacy.setString('cookie', '刚登录');
    await modern.setString('library', '新歌单');
    await legacy.setInt('step', 2);
    expect(saved(), {
      'flutter.cookie': '刚登录',
      'library': '新歌单',
      'volume': 0.5,
      'tags': ['a', 'b'],
      'flutter.step': 2,
    });
    expect(await modern.getString('flutter.cookie'), '刚登录');

    await legacy.clear();
    expect(saved().keys, ['library', 'volume', 'tags']);
    await modern.remove('volume');
    expect(saved().keys, ['library', 'tags']);
    expect(folder.listSync().single.uri.pathSegments.last, 'shared_preferences.json', reason: '临时文件不留下');
  });

  test('同时来的很多改动合起来写，退出前都写完', () async {
    await PreferencesFile.install(file: file);
    final preferences = SharedPreferencesAsync();
    for (var i = 0; i < 200; i++) {
      preferences.setInt('n$i', i).ignore();
    }
    await PreferencesFile.flush();
    expect(saved().length, 200);
    preferences.setBool('last', true).ignore();
    await PreferencesFile.flush();
    expect(saved()['last'], true);
  });

  test('文件坏了就挪到一边，之后照常保存', () async {
    file.writeAsStringSync('{"library":"写到一半');
    await PreferencesFile.install(file: file);
    final preferences = SharedPreferencesAsync();
    expect(await preferences.getString('library'), isNull);
    await preferences.setString('library', '新的');
    expect(saved(), {'library': '新的'});
    final aside = folder.listSync().whereType<File>().singleWhere((it) => it.path.contains('.damaged-'));
    expect(aside.readAsStringSync(), '{"library":"写到一半');
  });

  test('这次没写进去不报错，内容还在，下次一起写', () async {
    await PreferencesFile.install(file: file);
    final preferences = SharedPreferencesAsync();
    Directory('${file.path}.new').createSync();
    await preferences.setString('library', '歌单');
    expect(await preferences.getString('library'), '歌单');
    expect(file.existsSync(), isFalse);
    Directory('${file.path}.new').deleteSync();
    await preferences.setBool('dark', true);
    expect(saved(), {'library': '歌单', 'dark': true});
  });
}
