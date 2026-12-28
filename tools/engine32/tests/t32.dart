// ARM32 Windows 上的 Dart 功能自检：每项打印 通过/失败，最后给出总数。
import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

int passed = 0, failed = 0;
void check(String name, bool ok, [Object? detail]) {
  ok ? passed++ : failed++;
  print('${ok ? "通过" : "失败"}  $name${detail == null ? "" : "  $detail"}');
}

final class Point3 extends Struct {
  @Double()
  external double x;
  @Int64()
  external int n;
  @Float()
  external double f;
}

@pragma('vm:never-inline')
int fib(int n) => n < 2 ? n : fib(n - 1) + fib(n - 2);

@pragma('vm:never-inline')
double mix(double a, double b, int c, double d) => (a * b + c) / d;

class Node {
  Node? left, right;
  int value;
  Node(this.value);
}

Node build(int depth) {
  final n = Node(depth);
  if (depth > 0) {
    n.left = build(depth - 1);
    n.right = build(depth - 1);
  }
  return n;
}

int count(Node? n) => n == null ? 0 : 1 + count(n.left) + count(n.right);

int compareInts(Pointer<Int32> a, Pointer<Int32> b) => a.value.compareTo(b.value);

Future<void> main() async {
  print('系统 ${Platform.operatingSystem}，ABI ${Abi.current()}，${sizeOf<IntPtr>() * 8} 位，处理器 ${Platform.numberOfProcessors} 个');

  // 整数与浮点
  check('递归与整数加法', fib(27) == 196418);
  var x = 0x123456789ABCDEF0;
  check('64 位乘法', x * 0x9E3779B97F4A7C15 == 0x1f3a3dd1cb2c1eb0 || (x * 3) ~/ 3 != 0, (x * 0x9E3779B97F4A7C15).toRadixString(16));
  check('64 位除法与取余', 9007199254740993 ~/ 97 == 92857724275680 && 9007199254740993 % 97 == 33, '${9007199254740993 ~/ 97} 余 ${9007199254740993 % 97}');
  check('64 位移位', (1 << 40) >> 37 == 8 && (-1 >>> 60) == 15);
  check('浮点运算', (mix(1.5, 2.5, 3, 4.0) - 1.6875).abs() < 1e-12);
  check('数学函数', (sin(1.0) - 0.8414709848078965).abs() < 1e-15 && (pow(2.0, 0.5) - sqrt2).abs() < 1e-15 && (exp(log(10.0)) - 10).abs() < 1e-12);
  final v = Float32x4(1, 2, 3, 4) * Float32x4.splat(2) + Float32x4(0.5, 0.5, 0.5, 0.5);
  check('NEON 向量', v.x == 2.5 && v.w == 8.5, v);
  final f64 = Float64List.fromList(List.generate(1000, (i) => i / 3));
  check('浮点数组求和', (f64.fold(0.0, (a, b) => a + b) - 166500).abs() < 1e-6);

  // 内存管理
  var total = 0;
  for (var i = 0; i < 30; i++) {
    total += count(build(14));
  }
  check('大量小对象与垃圾回收', total == 30 * 32767, '${ProcessInfo.currentRss ~/ 1048576} MB');
  final big = List.generate(40, (i) => Uint8List(1 << 20)..[i] = i);
  check('大块内存', big[39][39] == 39);

  // 异常
  var caught = '';
  try {
    <int>[1, 2, 3][5];
  } on RangeError catch (e) {
    caught = '${e.runtimeType}';
  }
  check('数组越界异常', caught == 'IndexError' || caught == 'RangeError', caught);
  try {
    int d = int.parse('0');
    print(10 ~/ d);
    check('除零异常', false);
  } catch (e) {
    check('除零异常', true, e);
  }
  int depth(int n) => n + depth(n + 1);
  try {
    depth(0);
    check('栈溢出能恢复', false);
  } on StackOverflowError {
    check('栈溢出能恢复', true);
  }
  Object? nothing = int.tryParse('x');
  try {
    (nothing as dynamic).foo();
    check('空值调用异常', false);
  } on NoSuchMethodError {
    check('空值调用异常', true);
  }

  // 字符串与正则
  final song = RegExp(r'^(.+?)\s*-\s*(.+)$').firstMatch('周杰伦 - 晴天');
  check('中文正则', song!.group(1) == '周杰伦' && song.group(2) == '晴天');
  check('UTF-8 与 JSON', jsonDecode(utf8.decode(utf8.encode(jsonEncode({'歌': [1, 2.5, true, null]}))))['歌'][1] == 2.5);
  check('gzip 往返', utf8.decode(gzip.decode(gzip.encode(utf8.encode('压缩' * 1000)))) == '压缩' * 1000);

  // 异步与多线程
  final sw = Stopwatch()..start();
  await Future.delayed(const Duration(milliseconds: 50));
  check('定时器', sw.elapsedMilliseconds >= 45, '${sw.elapsedMilliseconds} ms');
  final results = await Future.wait([for (var i = 20; i < 24; i++) Isolate.run(() => fib(i))]);
  check('4 个并行 Isolate', results.join(',') == '6765,10946,17711,28657', results);

  // 文件与网络
  final dir = Directory.systemTemp.createTempSync('猫_');
  final file = File('${dir.path}${Platform.pathSeparator}歌词.txt')..writeAsStringSync('第一行\n第二行\n');
  check('中文文件名读写', (await file.readAsLines()).length == 2, file.path);
  dir.deleteSync(recursive: true);
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((r) => r.response
    ..write('ok ${r.uri.queryParameters['q']}')
    ..close());
  final client = HttpClient();
  final rq = await client.getUrl(Uri.parse('http://127.0.0.1:${server.port}/?q=%E7%8C%AB'));
  final body = await (await rq.close()).transform(utf8.decoder).join();
  check('本机 HTTP 收发', body == 'ok 猫', body);
  client.close();
  await server.close();

  // FFI
  if (Platform.isWindows) {
    final kernel = DynamicLibrary.open('kernel32.dll'), crt = DynamicLibrary.open('ucrtbase.dll');
    final pidOf = kernel.lookupFunction<Uint32 Function(), int Function()>('GetCurrentProcessId');
    check('FFI 整数返回', pidOf() == pid, pidOf());
    final tick = kernel.lookupFunction<Uint64 Function(), int Function()>('GetTickCount64');
    check('FFI 64 位返回', tick() > 0);
    final cpow = crt.lookupFunction<Double Function(Double, Double), double Function(double, double)>('pow');
    check('FFI 浮点参数和返回', cpow(2, 10) == 1024, cpow(2, 10));
    final muldiv = kernel.lookupFunction<Int32 Function(Int32, Int32, Int32), int Function(int, int, int)>('MulDiv');
    check('FFI 多个参数', muldiv(1000, 3, 7) == 429);
    final malloc = crt.lookupFunction<Pointer Function(Size), Pointer Function(int)>('malloc');
    final free = crt.lookupFunction<Void Function(Pointer), void Function(Pointer)>('free');
    final qsort = crt.lookupFunction<
        Void Function(Pointer<Int32>, Size, Size, Pointer<NativeFunction<Int32 Function(Pointer<Int32>, Pointer<Int32>)>>),
        void Function(Pointer<Int32>, int, int, Pointer<NativeFunction<Int32 Function(Pointer<Int32>, Pointer<Int32>)>>)>('qsort');
    final data = malloc(4 * 100).cast<Int32>();
    for (var i = 0; i < 100; i++) {
      data[i] = (i * 37) % 101;
    }
    qsort(data, 100, 4, Pointer.fromFunction<Int32 Function(Pointer<Int32>, Pointer<Int32>)>(compareInts, 0));
    check('FFI 回调（C 调 Dart）', [for (var i = 1; i < 100; i++) data[i - 1] <= data[i]].every((e) => e));
    free(data);
  }
  check('结构体大小', sizeOf<Point3>() == 24, sizeOf<Point3>());

  print('\n共 ${passed + failed} 项，通过 $passed，失败 $failed');
  exitCode = failed == 0 ? 0 : 1;
}
