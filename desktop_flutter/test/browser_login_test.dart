import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/video/browser_login.dart';

/// 全部用现造的假浏览器数据，不碰这台电脑上真的浏览器。
void main() {
  final hasTool = () {
    try {
      return Process.runSync('sqlite3', ['-version']).exitCode == 0;
    } on ProcessException {
      return Process.runSync('python3', ['-c', 'import sqlite3']).exitCode == 0;
    }
  }();
  late Directory folder;
  setUp(() => folder = Directory.systemTemp.createTempSync('neko-browser-'));
  tearDown(() => folder.deleteSync(recursive: true));

  File database(String name, String sql) {
    final file = File('${folder.path}/$name');
    final made = Process.runSync('python3', [
      '-c',
      'import sqlite3,sys; d=sqlite3.connect(sys.argv[1]); d.executescript(sys.argv[2]); d.commit()',
      file.path,
      sql,
    ]);
    expect(made.exitCode, 0, reason: '${made.stderr}');
    return file;
  }

  String sealed(String value, String password) {
    final bytes = encrypt.Encrypter(encrypt.AES(encrypt.Key(chromiumKey(password)), mode: encrypt.AESMode.cbc))
        .encryptBytes([...List.filled(32, 7), ...utf8.encode(value)], iv: encrypt.IV(Uint8List.fromList(List.filled(16, 32))))
        .bytes;
    return [...ascii.encode('v10'), ...bytes].map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
  }

  test('Chromium 的钥匙算得和它自己一样', () {
    // 没有密钥环时 Chromium 固定用这个密码，结果是公开的常数
    expect(chromiumKey('peanuts').map((byte) => byte.toRadixString(16).padLeft(2, '0')).join(), 'fd621fe5a2b402539dfa147ca9272778');
  });

  test('读得出 Firefox 和 Chromium 里的登录信息，只拿 B 站的', () async {
    final firefox = database('cookies.sqlite', '''
      CREATE TABLE moz_cookies (name TEXT, value TEXT, host TEXT, originAttributes TEXT);
      INSERT INTO moz_cookies VALUES ('SESSDATA','fox%2C1','.bilibili.com',''), ('bili_jct','jct','.bilibili.com',''),
        ('other','x','.bilibili.com',''), ('SESSDATA','private','.bilibili.com','^privateBrowsingId=1'), ('SESSDATA','evil','.example.com','');
    ''');
    final chromium = database('Cookies', '''
      CREATE TABLE meta (key TEXT, value TEXT); INSERT INTO meta VALUES ('version','24');
      CREATE TABLE cookies (name TEXT, value TEXT, encrypted_value BLOB, host_key TEXT);
      INSERT INTO cookies VALUES ('SESSDATA','',x'${sealed('chrome%2C2', 'peanuts')}','.bilibili.com'),
        ('DedeUserID','',x'${sealed('42', 'peanuts')}','.bilibili.com'), ('bili_jct','',x'${sealed('bad', 'wrong')}','.bilibili.com');
    ''');
    final empty = database('empty.sqlite', 'CREATE TABLE moz_cookies (name TEXT, value TEXT, host TEXT, originAttributes TEXT);');
    final found = await readBrowserLogins(
      [
        BrowserProfile('坏掉的', File('${folder.path}/missing')),
        BrowserProfile('没登录的', empty),
        BrowserProfile('Firefox', firefox),
        BrowserProfile('Chrome', chromium, secret: 'nekoplayer-test'),
      ],
    );
    expect(found.map((login) => (login.browser, login.cookie)), [
      ('Firefox', 'SESSDATA=fox%2C1; bili_jct=jct'),
      ('Chrome', 'SESSDATA=chrome%2C2; DedeUserID=42'),
    ]);

    // 自己指定文件夹时两种浏览器都认得
    expect(browserProfilesIn(folder.path).map((profile) => profile.secret), unorderedEquals([null, 'chromium', 'chrome']));
  }, skip: hasTool && Platform.isLinux ? false : '要用 Python 造数据库');
}
