import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/cloud/cloud_files_client.dart';
import 'package:nekoplayer_desktop/cloud/cloud_transfers.dart';
import 'package:nekoplayer_desktop/data/library_store.dart';
import 'package:nekoplayer_desktop/deep_links.dart';

class _MemoryStore implements LibraryStore {
  String? value;
  @override
  Future<String?> read() async => value;
  @override
  Future<void> write(String next) async => value = next;
}

/// 按服务器的规则发分段许可：每段 [chunk] 字节，重发同一段不再扣。
class _Server {
  _Server(this.http, this.data);
  final HttpServer http;
  final Uint8List data;
  static const chunk = 1000;
  int quota = 1 << 30;
  int cutAfter = -1;
  int stall = -1;
  final charged = <int, int>{};
  final parts = <int, List<int>>{};
  final chunkPaths = <String>{};
  int failParts = 0;
  Uint8List? uploaded;
  int sessions = 0;

  String get base => 'http://127.0.0.1:${http.port}';

  static Future<_Server> start(Uint8List data) async {
    final server = _Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), data);
    server.http.listen(server._handle);
    return server;
  }

  Future<void> _json(HttpRequest request, Object body, [int status = 200]) async {
    request.response.statusCode = status;
    request.response.write(jsonEncode(body));
    await request.response.close();
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    final bytes = <int>[for (final part in await request.toList()) ...part];
    if (path.endsWith('/chunk')) {
      chunkPaths.add(path);
      final offset = (jsonDecode(utf8.decode(bytes)) as Map)['offset'] as int;
      final want = (data.length - offset).clamp(0, chunk);
      if (!charged.containsKey(offset)) {
        if (quota < want) {
          await _json(request, {
            'code': 429,
            'msg': '5 小时额度已用完',
            'reason': 'five',
            'resetAt': 1234567890000,
          }, 429);
          return;
        }
        quota -= want;
        charged[offset] = want;
      }
      final end = offset + want - 1;
      await _json(request, {
        'code': 0,
        'data': {
          'url': '$base/object',
          'range': 'bytes=$offset-$end',
          'start': offset,
          'end': end,
          'size': data.length,
        },
      });
    } else if (path == '/object') {
      final match = RegExp(r'bytes=(\d+)-(\d+)').firstMatch(request.headers.value('range')!)!;
      final start = int.parse(match.group(1)!);
      final end = int.parse(match.group(2)!) + 1;
      request.response.statusCode = 206;
      if (start == cutAfter) {
        cutAfter = -1;
        request.response.contentLength = end - start;
        final socket = await request.response.detachSocket();
        socket.add(data.sublist(start, start + 300));
        await socket.flush();
        socket.destroy();
        return;
      }
      if (start == stall) await Future<void>.delayed(const Duration(milliseconds: 300));
      request.response.add(data.sublist(start, end));
      await request.response.close();
    } else if (path == '/files/multipart') {
      sessions++;
      parts.clear();
      final size = (jsonDecode(utf8.decode(bytes)) as Map)['size'] as int;
      const partSize = 5 * 1024 * 1024;
      await _json(request, {
        'code': 0,
        'data': {
          'fileId': 'm_$sessions',
          'partSize': partSize,
          'partCount': (size / partSize).ceil(),
        },
      });
    } else if (path.contains('/part/')) {
      await _json(request, {
        'code': 0,
        'data': {'url': '$base/put/${path.split('/').last}'},
      });
    } else if (path.startsWith('/put/')) {
      final number = int.parse(path.split('/').last);
      if (number == 2 && failParts > 0) {
        failParts--;
        request.response.statusCode = 403;
        await request.response.close();
        return;
      }
      parts[number] = bytes;
      request.response.headers.set('etag', '"e$number"');
      await request.response.close();
    } else if (path.endsWith('/complete')) {
      uploaded = Uint8List.fromList([for (final key in parts.keys.toList()..sort()) ...parts[key]!]);
      await _json(request, {'code': 0, 'data': <String, Object>{}});
    } else {
      await _json(request, {'code': 0});
    }
  }
}

Future<void> _until(CloudTransfers transfers, bool Function() done) async {
  for (var i = 0; i < 400 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
  expect(done(), isTrue, reason: transfers.tasks.map((t) => '${t.phase} ${t.error}').join());
}

void main() {
  late Directory dir;
  late _Server server;
  late CloudTransfers transfers;
  late _MemoryStore store;
  final data = Uint8List.fromList(List.generate(4500, (i) => i % 251));

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('neko-cloud');
    server = await _Server.start(data);
    store = _MemoryStore();
    transfers = CloudTransfers(
      client: CloudFilesClient(token: () => 'token', baseUrl: server.base),
      store: store,
    );
  });
  tearDown(() async {
    await server.http.close(force: true);
    await dir.delete(recursive: true);
  });

  CloudTransfer start([String name = 'a.flac']) =>
      transfers.download(name: name, size: data.length, directory: dir.path, fileId: 'f1');

  test('分段下载完整，重名不覆盖', () async {
    File('${dir.path}/a.flac').writeAsStringSync('旧文件');
    final task = start();
    await _until(transfers, () => task.phase == TransferPhase.done);
    expect(task.path, endsWith('a (1).flac'));
    expect(File(task.path).readAsBytesSync(), data);
    expect(File('${dir.path}/a.flac').readAsStringSync(), '旧文件');
    expect(File(task.partialPath).existsSync(), isFalse);
    expect(transfers.completed, 1);
  });

  test('额度用完自动暂停，补了额度后要手动继续，从断点接着下', () async {
    server.quota = 2500;
    final task = start();
    await _until(transfers, () => task.phase == TransferPhase.quota);
    expect(task.transferred, 2000);
    expect(task.resetAt, 1234567890000);
    server.quota = 10000;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(task.phase, TransferPhase.quota);
    transfers.resumeQuota();
    await _until(transfers, () => task.phase == TransferPhase.done);
    expect(File(task.path).readAsBytesSync(), data);
    expect(server.charged.values.reduce((a, b) => a + b), data.length);
  });

  test('下到一半断网会重试，同一段不重复扣额度', () async {
    server.cutAfter = 1000;
    final task = start();
    await _until(transfers, () => task.phase == TransferPhase.done);
    expect(File(task.path).readAsBytesSync(), data);
    expect(server.charged.values.reduce((a, b) => a + b), data.length);
  });

  test('暂停后重启软件还能接着下；取消会删掉半成品', () async {
    server.stall = 2000;
    final task = start();
    await _until(transfers, () => task.transferred >= 2000);
    transfers.pause(task);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(task.phase, TransferPhase.paused);
    expect(File(task.partialPath).lengthSync(), 2000);

    final restarted = CloudTransfers(client: transfers.client, store: store);
    await restarted.load();
    final again = restarted.tasks.single;
    expect(again.phase, TransferPhase.paused);
    expect(again.transferred, 2000);
    server.stall = -1;
    restarted.resume(again);
    await _until(restarted, () => again.phase == TransferPhase.done);
    expect(File(again.path).readAsBytesSync(), data);

    server.stall = 1000;
    final other = start('b.bin');
    await _until(transfers, () => other.transferred >= 1000);
    await transfers.remove(other);
    await Future<void>.delayed(const Duration(milliseconds: 500));
    expect(File(other.partialPath).existsSync(), isFalse);
  });

  test('公开文件库的下载重启后还走公开库的接口；和自己的同一个文件各下各的', () async {
    server.quota = 2500;
    CloudTransfer public(CloudTransfers queue) =>
        queue.download(name: 'p.zip', size: data.length, directory: dir.path, publicId: 'p1');
    final task = public(transfers);
    await _until(transfers, () => task.phase == TransferPhase.quota);
    expect(server.chunkPaths, {'/cloud/public/p1/chunk'});

    final restarted = CloudTransfers(client: transfers.client, store: store);
    await restarted.load();
    server.quota = 10000;
    final again = public(restarted);
    expect(restarted.tasks, hasLength(1));
    await _until(restarted, () => again.phase == TransferPhase.done);
    expect(File(again.path).readAsBytesSync(), data);
    expect(server.chunkPaths, {'/cloud/public/p1/chunk'});

    restarted.download(name: 'p.zip', size: data.length, directory: dir.path, fileId: 'f1');
    expect(restarted.tasks, hasLength(2));
    await _until(restarted, () => restarted.activeCount == 0);
  });

  test('大文件分片上传失败后，从没传完的那片接着传', () async {
    final source = File('${dir.path}/big.bin');
    final content = Uint8List.fromList(List.generate(11 * 1024 * 1024, (i) => i * 7 % 256));
    await source.writeAsBytes(content);
    server.failParts = 1;
    final task = await transfers.upload(source.path, 'big.bin');
    await _until(transfers, () => task.phase == TransferPhase.failed);
    transfers.resume(task);
    await _until(transfers, () => task.phase == TransferPhase.done);
    expect(server.sessions, 1);
    expect(server.uploaded, content);
  });

  test('文件名去掉 Windows 不允许的字符', () {
    expect(safeFileName('a/b:c?.mp3'), 'a_b_c_.mp3');
    expect(safeFileName('CON.txt'), '_CON.txt');
    expect(safeFileName('结尾. '), '结尾');
    expect(safeFileName('..'), 'file');
  });

  test('识别文件分享链接', () {
    expect(cloudShareToken('看这个 https://player.nekoh2o.top/c/AbC_12-xyz9 不错'), 'AbC_12-xyz9');
    expect(cloudShareToken('https://player.nekoh2o.top/d/AbC_12-xyz9/a.mp3'), 'AbC_12-xyz9');
    expect(cloudShareToken('nekoplayer://cloud/AbC_12-xyz9'), 'AbC_12-xyz9');
    expect(cloudShareToken('https://example.com/c/AbC_12-xyz9'), isNull);
    expect(AppDeepLink.parse(Uri.parse('nekoplayer://cloud/AbC_12-xyz9'))?.cloudToken, 'AbC_12-xyz9');
  });

  test('额度数字和说明', () {
    expect(formatCloudLimit((1.625 * 1024 * 1024 * 1024).round()), '1.625GB');
    expect(formatCloudLimit((32.5 * 1024 * 1024 * 1024).round()), '32.5GB');
    expect(formatCloudBytes(1024 * 1024 * 500), '500MB');
  });
}
