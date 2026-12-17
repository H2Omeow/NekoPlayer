import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart' as encrypt;
import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart' show MethodChannel, MissingPluginException, PlatformException;
import 'package:path/path.dart' as paths;

/// 在某个浏览器里找到的 B 站登录信息。
class BrowserLogin {
  const BrowserLogin(this.browser, this.cookie);
  final String browser;

  /// `SESSDATA=...; bili_jct=...`，只含 B 站的这几项。
  final String cookie;
}

/// 浏览器存 Cookie 的一个文件。
class BrowserProfile {
  const BrowserProfile(this.browser, this.file, {this.secret});
  final String browser;
  final File file;

  /// Chromium 系在密钥环里的名字；Firefox 不加密，是 null。
  final String? secret;
}

const _names = ['SESSDATA', 'bili_jct', 'DedeUserID', 'DedeUserID__ckMd5', 'sid', 'buvid3', 'buvid4'];

/// 从选中的浏览器里读 B 站的登录信息。只在用户点了按钮时调用，只读 bilibili.com 的几项
/// Cookie，结果不离开本机。同一个浏览器有几份资料时，每个登录过的账号一项。
Future<List<BrowserLogin>> readBrowserLogins(List<BrowserProfile> profiles) => Isolate.run(() {
  final found = <BrowserLogin>[];
  for (final profile in profiles) {
    try {
      final cookie = _readProfile(profile);
      if (cookie != null && !found.any((login) => login.cookie == cookie)) found.add(BrowserLogin(profile.browser, cookie));
    } catch (_) {
      // 一份资料读不了，接着看下一份
    }
  }
  return found;
});

/// 用户自己指定的浏览器资料文件夹，往下找三层。
List<BrowserProfile> browserProfilesIn(String folder) {
  final out = <BrowserProfile>[];
  final name = paths.basename(folder);
  void look(Directory directory, int depth) {
    final List<FileSystemEntity> items;
    try {
      items = directory.listSync(followLinks: false);
    } on FileSystemException {
      return;
    }
    for (final item in items) {
      if (item is Directory && depth < 3) look(item, depth + 1);
      if (item is! File) continue;
      if (paths.basename(item.path) == 'cookies.sqlite') out.add(BrowserProfile(name, item));
      // 不知道它在密钥环里叫什么，两个常见的都试
      if (paths.basename(item.path) == 'Cookies') {
        out
          ..add(BrowserProfile(name, item, secret: 'chromium'))
          ..add(BrowserProfile(name, item, secret: 'chrome'));
      }
    }
  }

  look(Directory(folder), 0);
  return out;
}

/// 系统默认浏览器的名字，和 [installedBrowsers] 里的对得上；认不出时是空的。
Future<String> defaultBrowser() async {
  try {
    final result = Platform.isWindows
        ? await Process.run('reg', [
            'query',
            r'HKCU\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice',
            '/v',
            'ProgId',
          ])
        : await Process.run('xdg-settings', ['get', 'default-web-browser']);
    final id = '${result.stdout}'.toLowerCase();
    for (final (mark, name) in const [
      ('firefox', 'Firefox'),
      ('chromium', 'Chromium'),
      ('chrome', 'Chrome'),
      ('edge', 'Edge'),
      ('brave', 'Brave'),
      ('vivaldi', 'Vivaldi'),
    ]) {
      if (id.contains(mark)) return name;
    }
  } on ProcessException {
    // 没有这个命令就不标默认
  }
  return '';
}

/// 在软件自己开的小窗口里登录 B 站官网。登录成功后窗口自动关闭，网页数据不留下。
class WebLoginWindow {
  static const _channel = MethodChannel('top.nekoh2o/web_login');

  static Future<bool> available() async {
    try {
      return await _channel.invokeMethod<bool>('isAvailable') ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// 返回登录信息；用户关掉窗口时是 null。
  static Future<String?> open(String title) async {
    final raw = await _channel.invokeMethod<String>('open', title) ?? '';
    final kept = [for (final part in raw.split('; ')) if (_names.contains(part.split('=').first)) part];
    return kept.any((part) => part.startsWith('SESSDATA=')) ? kept.join('; ') : null;
  }
}

/// Windows 上的 Chrome 和 Edge 用系统服务把 Cookie 锁在浏览器自己手里，别的程序读不了，
/// 所以那边只列 Firefox。
List<BrowserProfile> installedBrowsers() {
  final env = Platform.environment;
  final out = <BrowserProfile>[];
  void firefox(String root, [String name = 'Firefox']) {
    for (final folder in _folders(root)) {
      final file = File(paths.join(folder, 'cookies.sqlite'));
      if (file.existsSync()) out.add(BrowserProfile(name, file));
    }
  }

  if (Platform.isWindows) {
    firefox(paths.join(env['APPDATA'] ?? '', 'Mozilla', 'Firefox', 'Profiles'));
  } else if (Platform.isLinux) {
    final home = env['HOME'] ?? '';
    for (final root in const ['.mozilla/firefox', '.config/mozilla/firefox', 'snap/firefox/common/.mozilla/firefox', '.var/app/org.mozilla.firefox/.mozilla/firefox']) {
      firefox(paths.join(home, root));
    }
    for (final (name, root, secret) in const [
      ('Chrome', '.config/google-chrome', 'chrome'),
      ('Chromium', '.config/chromium', 'chromium'),
      ('Chromium', 'snap/chromium/common/chromium', 'chromium'),
      ('Edge', '.config/microsoft-edge', 'chromium'),
      ('Brave', '.config/BraveSoftware/Brave-Browser', 'brave'),
      ('Vivaldi', '.config/vivaldi', 'chrome'),
    ]) {
      for (final folder in _folders(paths.join(home, root))) {
        for (final part in const ['Network/Cookies', 'Cookies']) {
          final file = File(paths.join(folder, part));
          if (file.existsSync()) out.add(BrowserProfile(name, file, secret: secret));
        }
      }
    }
  }
  return out;
}

List<String> _folders(String root) {
  final folder = Directory(root);
  if (!paths.isAbsolute(root) || !folder.existsSync()) return const [];
  return [for (final item in folder.listSync()) if (item is Directory) item.path]..sort();
}

String? _readProfile(BrowserProfile profile) {
  // 浏览器开着时文件被它占用，抄一份再读；-wal 里是还没写进正文的最新内容
  final copy = Directory.systemTemp.createTempSync('nekoplayer-');
  try {
    final path = paths.join(copy.path, 'cookies');
    if (!Platform.isWindows) Process.runSync('chmod', ['700', copy.path]);
    profile.file.copySync(path);
    final log = File('${profile.file.path}-wal');
    if (log.existsSync()) log.copySync('$path-wal');
    final database = _Database(path);
    try {
      final values = profile.secret == null ? _firefox(database) : _chromium(database, profile.secret!);
      if ((values['SESSDATA'] ?? '').isEmpty) return null;
      return [for (final name in _names) if ((values[name] ?? '').isNotEmpty) '$name=${values[name]}'].join('; ');
    } finally {
      database.close();
    }
  } finally {
    copy.deleteSync(recursive: true);
  }
}

Map<String, String> _firefox(_Database database) => {
  // originAttributes 为空的是普通标签页，不碰隐私窗口和多账户容器
  for (final row in database.query(
    "SELECT name, value FROM moz_cookies WHERE host = '.bilibili.com' AND originAttributes = ''",
  ))
    utf8.decode(row[0]): utf8.decode(row[1], allowMalformed: true),
};

Map<String, String> _chromium(_Database database, String secret) {
  final version = int.tryParse(
    database.query("SELECT value FROM meta WHERE key = 'version'").map((row) => utf8.decode(row[0])).firstOrNull ?? '',
  );
  final keys = <String, List<Uint8List>>{};
  final out = <String, String>{};
  for (final row in database.query(
    "SELECT name, value, encrypted_value FROM cookies WHERE host_key = '.bilibili.com'",
  )) {
    final name = utf8.decode(row[0]);
    if (!_names.contains(name)) continue;
    if (row[1].isNotEmpty) {
      out[name] = utf8.decode(row[1], allowMalformed: true);
      continue;
    }
    if (row[2].length < 19) continue;
    final kind = latin1.decode(row[2].sublist(0, 3));
    final candidates = keys[kind] ??= [
      for (final password in kind == 'v11' ? [_keyring(secret) ?? '', ''] : const ['peanuts', '']) chromiumKey(password),
    ];
    for (final key in candidates) {
      final value = chromiumDecrypt(row[2], key, hashed: (version ?? 0) >= 24);
      if (value == null) continue;
      out[name] = value;
      break;
    }
  }
  return out;
}

/// PBKDF2-SHA1，一轮，取 16 字节。
Uint8List chromiumKey(String password) => Uint8List.fromList(
  Hmac(sha1, utf8.encode(password)).convert([...ascii.encode('saltysalt'), 0, 0, 0, 1]).bytes.sublist(0, 16),
);

/// 解不开或解出来不像 Cookie 时返回 null。[hashed] 表示正文前面有 32 字节的域名摘要。
String? chromiumDecrypt(Uint8List data, Uint8List key, {required bool hashed}) {
  try {
    final bytes = encrypt.Encrypter(encrypt.AES(encrypt.Key(key), mode: encrypt.AESMode.cbc)).decryptBytes(
      encrypt.Encrypted(Uint8List.sublistView(data, 3)),
      iv: encrypt.IV(Uint8List.fromList(List.filled(16, 0x20))),
    );
    final value = ascii.decode(hashed ? bytes.sublist(32) : bytes);
    return RegExp(r'^[\x21-\x7e]*$').hasMatch(value) ? value : null;
  } catch (_) {
    return null;
  }
}

// ==================== 系统自带的库 ====================

final class _SchemaAttribute extends Struct {
  external Pointer<Utf8> name;
  @Int32()
  external int type;
}

final class _Schema extends Struct {
  external Pointer<Utf8> name;
  @Int32()
  external int flags;
  @Array(32)
  external Array<_SchemaAttribute> attributes;
  @Array(8)
  external Array<Pointer<Void>> reserved;
}

/// Chromium 存在系统密钥环里的密码；没有密钥环或用户不肯解锁时是 null。
String? _keyring(String application) {
  final DynamicLibrary secret, glib;
  try {
    secret = DynamicLibrary.open('libsecret-1.so.0');
    glib = DynamicLibrary.open('libglib-2.0.so.0');
  } catch (_) {
    return null;
  }
  final newTable = glib.lookupFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Void>), Pointer<Void> Function(Pointer<Void>, Pointer<Void>)>('g_hash_table_new');
  final insert = glib.lookupFunction<Int32 Function(Pointer<Void>, Pointer<Void>, Pointer<Void>), int Function(Pointer<Void>, Pointer<Void>, Pointer<Void>)>('g_hash_table_insert');
  final unref = glib.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('g_hash_table_unref');
  final lookup = secret
      .lookupFunction<
        Pointer<Utf8> Function(Pointer<_Schema>, Pointer<Void>, Pointer<Void>, Pointer<Void>),
        Pointer<Utf8> Function(Pointer<_Schema>, Pointer<Void>, Pointer<Void>, Pointer<Void>)
      >('secret_password_lookupv_sync');
  final free = secret.lookupFunction<Void Function(Pointer<Utf8>), void Function(Pointer<Utf8>)>('secret_password_free');
  return using((arena) {
    final schema = arena<_Schema>();
    final attribute = 'application'.toNativeUtf8(allocator: arena);
    schema.ref
      ..name = 'chrome_libsecret_os_crypt_password_v2'.toNativeUtf8(allocator: arena)
      ..flags = 0;
    for (var i = 0; i < 32; i++) {
      schema.ref.attributes[i].name = nullptr;
      schema.ref.attributes[i].type = 0;
    }
    schema.ref.attributes[0].name = attribute;
    for (var i = 0; i < 8; i++) {
      schema.ref.reserved[i] = nullptr;
    }
    final table = newTable(glib.lookup('g_str_hash').cast(), glib.lookup('g_str_equal').cast());
    insert(table, attribute.cast(), application.toNativeUtf8(allocator: arena).cast());
    try {
      final password = lookup(schema, table, nullptr, nullptr);
      if (password == nullptr) return null;
      final value = password.toDartString();
      free(password);
      return value;
    } finally {
      unref(table);
    }
  });
}

/// 只够读几行数据的 SQLite：Linux 用系统的 libsqlite3，Windows 用系统自带的 winsqlite3。
class _Database {
  _Database(String path) {
    using((arena) {
      final out = arena<Pointer<Void>>();
      final code = _open(path.toNativeUtf8(allocator: arena), out);
      _handle = out.value;
      if (code != 0) {
        close();
        throw const FormatException('cannot open cookie database');
      }
    });
  }

  static final _library = DynamicLibrary.open(Platform.isWindows ? 'winsqlite3.dll' : 'libsqlite3.so.0');
  static final _open = _library.lookupFunction<Int32 Function(Pointer<Utf8>, Pointer<Pointer<Void>>), int Function(Pointer<Utf8>, Pointer<Pointer<Void>>)>('sqlite3_open');
  static final _close = _library.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('sqlite3_close');
  static final _prepare = _library
      .lookupFunction<
        Int32 Function(Pointer<Void>, Pointer<Utf8>, Int32, Pointer<Pointer<Void>>, Pointer<Void>),
        int Function(Pointer<Void>, Pointer<Utf8>, int, Pointer<Pointer<Void>>, Pointer<Void>)
      >('sqlite3_prepare_v2');
  static final _step = _library.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('sqlite3_step');
  static final _finalize = _library.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('sqlite3_finalize');
  static final _columns = _library.lookupFunction<Int32 Function(Pointer<Void>), int Function(Pointer<Void>)>('sqlite3_column_count');
  static final _blob = _library.lookupFunction<Pointer<Uint8> Function(Pointer<Void>, Int32), Pointer<Uint8> Function(Pointer<Void>, int)>('sqlite3_column_blob');
  static final _bytes = _library.lookupFunction<Int32 Function(Pointer<Void>, Int32), int Function(Pointer<Void>, int)>('sqlite3_column_bytes');

  Pointer<Void> _handle = nullptr;

  List<List<Uint8List>> query(String sql) => using((arena) {
    final out = arena<Pointer<Void>>();
    if (_prepare(_handle, sql.toNativeUtf8(allocator: arena), -1, out, nullptr) != 0) {
      throw const FormatException('unexpected cookie database');
    }
    final statement = out.value;
    final rows = <List<Uint8List>>[];
    try {
      while (_step(statement) == 100) {
        rows.add([
          for (var i = 0; i < _columns(statement); i++)
            () {
              final data = _blob(statement, i);
              return data == nullptr ? Uint8List(0) : Uint8List.fromList(data.asTypedList(_bytes(statement, i)));
            }(),
        ]);
      }
    } finally {
      _finalize(statement);
    }
    return rows;
  });

  void close() {
    if (_handle != nullptr) _close(_handle);
    _handle = nullptr;
  }
}
