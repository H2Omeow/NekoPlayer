import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nekoplayer_desktop/asr/asr_models.dart';
import 'package:nekoplayer_desktop/domain/cpu_architecture.dart';
import 'package:nekoplayer_desktop/extensions/app_extension.dart';
import 'package:nekoplayer_desktop/extensions/extension_catalog.dart';
import 'package:nekoplayer_desktop/extensions/system_room.dart';
import 'package:nekoplayer_desktop/update/update_checker.dart';

/// 本机的下载服务器，认得接着下。
class _Server {
  _Server(this._server) {
    _server.listen(_answer);
  }
  final HttpServer _server;
  final files = <String, List<int>>{};
  final ranges = <String?>[];

  /// 每次最多给这么多字节就断开；0 是不断。
  int cut = 0;
  bool resumes = true;

  /// 路径以 /bad/ 开头的给一张网页；[pageLength] 为假时不写长度。
  bool pageLength = true;

  /// 接着给时状态码也写 200，魔搭的小文件就是这样。
  bool plainOk = false;

  /// 给网页时正好在一半断开。
  bool pageBreaks = false;

  /// 每次请求的路径里最后一段；它和 [ranges] 都不算网页。
  final asked = <String>[];

  /// 给完这么多就停着不动。
  int? hold;
  Completer<void> held = Completer();

  String url(String name) => 'http://127.0.0.1:${_server.port}/$name';

  Future<void> _answer(HttpRequest request) async {
    final name = request.uri.pathSegments.last;
    final range = request.headers.value('range');
    final response = request.response;
    if (request.uri.path.startsWith('/bad/')) return _page(response);
    ranges.add(range);
    asked.add(name);
    final body = files[name];
    if (body == null) {
      response.statusCode = 404;
      return response.close();
    }
    final from = range == null || !resumes ? 0 : int.parse(RegExp(r'\d+').stringMatch(range)!);
    response.statusCode = from > 0 && !plainOk ? 206 : 200;
    if (from > 0) response.headers.set('content-range', 'bytes $from-${body.length - 1}/${body.length}');
    response.contentLength = body.length - from;
    final socket = await response.detachSocket();
    final limit = hold ?? cut;
    final end = limit > 0 ? min(body.length, from + limit) : body.length;
    socket.add(body.sublist(from, end));
    await socket.flush();
    if (hold != null) {
      if (!held.isCompleted) held.complete();
      return;
    }
    socket.destroy();
  }

  Future<void> _page(HttpResponse response) async {
    final page = utf8.encode('<html>出错了</html>' * 200);
    if (pageLength) response.contentLength = page.length;
    if (!pageBreaks) {
      response.add(page);
      return response.close();
    }
    final socket = await response.detachSocket();
    socket.add(pageLength ? page.sublist(0, 500) : [...utf8.encode('${page.length.toRadixString(16)}\r\n'), ...page.sublist(0, 500)]);
    await socket.flush();
    socket.destroy();
  }
}

void main() {
  late Directory root;
  late _Server server;
  late ExtensionSpec spec;
  final random = Random(1);
  final model = List.generate(400000, (_) => random.nextInt(256));
  final library = utf8.encode('库' * 50000);

  ExtensionFile entry(String name, List<int> body, {String? url}) => ExtensionFile(
    name: name,
    size: body.length,
    sha256: '${sha256.convert(body)}',
    asset: 'x-$name.gz',
    packedSize: gzip.encode(body).length,
    url: url,
  );

  setUp(() async {
    root = await Directory.systemTemp.createTemp('neko-extension');
    server = _Server(await HttpServer.bind('127.0.0.1', 0));
    server.files.addAll({'model': model, 'x-model.gz': gzip.encode(model), 'x-lib.gz': gzip.encode(library)});
    spec = ExtensionSpec(id: 'test-1', files: [entry('model', model, url: server.url('model')), entry('lib', library)]);
  });
  tearDown(() async {
    await server._server.close(force: true);
    await root.delete(recursive: true);
  });

  AppExtension open({bool badMirror = false}) => AppExtension(
    spec: spec,
    root: () async => root,
    sources: () => [if (badMirror) UpdateSource.custom(server.url('bad/')), UpdateSource.custom(server.url(''))],
    stallTimeout: const Duration(seconds: 5),
    retryDelay: Duration.zero,
  );

  test('下好、核对、解开；重开软件还认得；删除后什么都不剩', () async {
    final extension = open();
    await extension.load();
    expect(extension.stage, ExtensionStage.absent);
    await extension.download();
    expect((extension.stage, extension.progress), (ExtensionStage.installed, 1.0));
    expect(await extension.file('model').readAsBytes(), model);
    expect(await extension.file('lib').readAsBytes(), library);
    expect([for (final file in extension.directory.listSync()) file.uri.pathSegments.last]..sort(), ['installed.json', 'lib', 'model']);

    final again = open();
    await again.load();
    expect(again.installed, isTrue);
    await again.remove();
    expect(again.stage, ExtensionStage.absent);
    expect(root.listSync(), isEmpty);
  });

  test('路上断了会自己接着下', () async {
    server.cut = 150000;
    final extension = open();
    await extension.download();
    expect(extension.installed, isTrue);
    expect(server.ranges.take(3), [null, 'bytes=150000-', 'bytes=300000-']);
  });

  test('接着给却写 200 的来源也能接着下', () async {
    server
      ..cut = 150000
      ..plainOk = true
      ..files.remove('x-model.gz');
    final extension = open();
    await extension.download();
    expect(extension.installed, isTrue);
    expect(server.ranges.take(3), [null, 'bytes=150000-', 'bytes=300000-']);
  });

  test('暂停留着下好的部分，重开软件后接着下', () async {
    server.hold = 120000;
    final extension = open();
    final running = extension.download();
    await server.held.future;
    while (extension.received < 120000) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await extension.pause();
    await running;
    expect((extension.stage, extension.received), (ExtensionStage.paused, 120000));
    server
      ..hold = null
      ..ranges.clear();
    final again = open();
    await again.load();
    expect((again.stage, again.received), (ExtensionStage.paused, 120000));
    await again.download();
    expect(again.installed, isTrue);
    expect(server.ranges.first, 'bytes=120000-');
  });

  test('来源不认接着下就从头来，不会接错', () async {
    server
      ..cut = 150000
      ..resumes = false;
    final extension = open();
    unawaited(extension.download());
    while (server.ranges.length < 2) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    server.cut = 0;
    while (extension.busy) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(await extension.file('model').readAsBytes(), model);
  });

  test('第一个来源的内容不对就删掉换下一个；都不对就说明白', () async {
    server.files['model'] = [...model]..[7] ^= 1;
    final extension = open();
    await extension.download();
    expect(extension.installed, isTrue);
    await extension.remove();

    server.files['x-model.gz'] = List.filled(gzip.encode(model).length, 7);
    await extension.download();
    expect((extension.stage, extension.failure), (ExtensionStage.failed, ExtensionFailure.mismatch));
    expect(extension.directory.listSync(), isEmpty);
  });

  test('坏镜像给网页时，后面的好来源一次就成，也不白下', () async {
    server.files.remove('model');
    for (final (length, breaks) in [(true, false), (false, false), (true, true), (false, true)]) {
      server
        ..pageLength = length
        ..pageBreaks = breaks
        ..asked.clear()
        ..ranges.clear();
      final extension = open(badMirror: true);
      await extension.download();
      expect(extension.installed, isTrue, reason: '写长度 $length，中途断 $breaks');
      expect(server.asked, ['model', 'x-model.gz', 'x-lib.gz']);
      expect(server.ranges, [null, null, null]);
      await extension.remove();
    }
  });

  test('坏镜像写明了长度时，已经下好的部分不受影响', () async {
    server.files.remove('model');
    final part = File('${root.path}/test-1/model.gz.part');
    await part.create(recursive: true);
    await part.writeAsBytes(gzip.encode(model).sublist(0, 100000));
    final extension = open(badMirror: true);
    await extension.download();
    expect(extension.installed, isTrue);
    expect(server.ranges, [null, 'bytes=100000-', null]);
  });

  test('哪个来源都没有', () async {
    server.files.clear();
    final extension = open();
    await extension.download();
    expect((extension.stage, extension.failure), (ExtensionStage.failed, ExtensionFailure.network));
  });

  test('装好的文件少了一个就要重新下那一个', () async {
    await open().download();
    File('${root.path}/test-1/lib').deleteSync();
    final extension = open();
    await extension.load();
    expect(extension.stage, ExtensionStage.paused);
    server.ranges.clear();
    await extension.download();
    expect(server.ranges, hasLength(1));
    expect(extension.installed, isTrue);
  });

  test('文件可以放在里面的文件夹，发布的标签可以和文件夹名不同', () async {
    server.files['x-deep.gz'] = gzip.encode(library);
    spec = ExtensionSpec(
      id: 'test-1-more',
      release: 'test-1',
      files: [
        ExtensionFile(
          name: '分词/词表',
          size: library.length,
          sha256: '${sha256.convert(library)}',
          asset: 'x-deep.gz',
          packedSize: gzip.encode(library).length,
        ),
      ],
    );
    final extension = open();
    await extension.download();
    expect(extension.installed, isTrue);
    expect(await extension.file('分词/词表').readAsBytes(), library);
    final again = open();
    await again.load();
    expect(again.installed, isTrue);
    await again.remove();
    expect(extension.directory.existsSync(), isFalse);
  });

  test('写在软件里的清单和生成的一致', () {
    final manifest = jsonDecode(File('../tools/extensions/asr-1.json').readAsStringSync()) as Map;
    void same(List<ExtensionFile> ours, List<Object?> theirs) => expect([
      for (final file in ours) [file.name, file.size, file.sha256, file.asset, file.packedSize, file.url],
    ], [
      for (final file in theirs.cast<Map<Object?, Object?>>())
        [for (final key in ['name', 'size', 'sha256', 'asset', 'gzSize', 'url']) file[key]],
    ]);
    same(asrModel, manifest['model'] as List);
    for (final windows in [true, false]) {
      for (final architecture in CpuArchitecture.values) {
        final libraries = (manifest['libs'] as Map)['${windows ? 'windows' : 'linux'}-${architecture.name}'] as List?;
        same(asrLibraries(windows: windows, architecture: architecture), libraries ?? const []);
        expect(asrExtension(windows: windows, architecture: architecture) == null, libraries == null);
      }
    }
    final more = asrMoreModels(windows: true, architecture: CpuArchitecture.x64);
    expect(more.keys, [AsrModel.nano, AsrModel.qwen]);
    for (final MapEntry(key: model, value: spec) in more.entries) {
      same(spec.files, (manifest['more'] as Map)[model.name] as List);
      expect((spec.id, spec.release), ('asr-1-${model.name}', 'asr-1'));
    }
    // 32 位的程序放不下
    expect(asrMoreModels(windows: true, architecture: CpuArchitecture.x86), isEmpty);
    expect(asrMoreModels(windows: false, architecture: CpuArchitecture.arm), isEmpty);
    expect(asrExtension(windows: true, architecture: CpuArchitecture.arm), isNull);
    expect(asrExtension(windows: false, architecture: CpuArchitecture.x86), isNull);
    expect(releaseAssetUrl('ext-asr-1', ''), manifest['release']);
  });

  test('问得出剩余空间和内存', () async {
    expect(await freeDisk(root), greaterThan(0));
    expect(freeMemory(), greaterThan(0));
  }, skip: !Platform.isLinux);
}
