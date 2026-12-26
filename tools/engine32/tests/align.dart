// 没对齐的内存读写。真 Windows 上 A32 的 ldm/ldrd/vldr 地址不是 4 的倍数就报错。
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

int passed = 0, failed = 0;
void check(String name, bool ok) { if (ok) { passed++; } else { failed++; print('失败 $name'); } }

@Packed(1)
final class Mixed extends Struct {
  @Uint8() external int a;
  @Double() external double b;
  @Int64() external int c;
  @Float() external double d;
  @Uint32() external int e;
}
@Packed(1)
final class Big extends Struct {
  @Uint32() external int a;
  @Uint32() external int b;
  @Uint32() external int c;
  @Uint32() external int d;
}

@pragma('vm:never-inline')
void copy8(Uint8List d, Uint8List s) => d.setRange(0, 8, s);
@pragma('vm:never-inline')
void copy16(Uint8List d, Uint8List s) => d.setRange(0, 16, s);
@pragma('vm:never-inline')
void copy32(Uint8List d, Uint8List s) => d.setRange(0, 32, s);
@pragma('vm:never-inline')
void copy64(Uint8List d, Uint8List s) => d.setRange(0, 64, s);
@pragma('vm:never-inline')
void copy4096(Uint8List d, Uint8List s) => d.setRange(0, 4096, s);
@pragma('vm:never-inline')
void copyN(Uint8List d, Uint8List s, int n) => d.setRange(0, n, s);
@pragma('vm:never-inline')
void overlap(Uint8List d, Uint8List s) => d.setRange(0, 64, s);

bool same(Uint8List d, Uint8List s, int n) { for (var i = 0; i < n; i++) { if (d[i] != s[i]) return false; } return true; }

void main() {
  final base = Uint8List(9000); for (var i = 0; i < base.length; i++) { base[i] = (i * 31 + 7) & 255; }
  final crt = DynamicLibrary.open(Platform.isWindows ? 'ucrtbase.dll' : 'libc.so.6');
  final malloc = crt.lookupFunction<Pointer<Uint8> Function(Size), Pointer<Uint8> Function(int)>('malloc');
  final native = malloc(9000); final ext = native.asTypedList(9000); ext.setRange(0, 9000, base);
  for (final (kind, src) in [('普通', base), ('外部', ext)]) {
    for (var o = 0; o < 8; o++) {
      for (var t = 0; t < 8; t++) {
        final s = Uint8List.sublistView(src, o, o + 4100);
        final out = Uint8List(4200), d = Uint8List.sublistView(out, t);
        copy8(d, s); check('$kind 复制 8 $o->$t', same(d, s, 8));
        copy16(d, s); check('$kind 复制 16 $o->$t', same(d, s, 16));
        copy32(d, s); check('$kind 复制 32 $o->$t', same(d, s, 32));
        copy64(d, s); check('$kind 复制 64 $o->$t', same(d, s, 64));
        copy4096(d, s); check('$kind 复制 4096 $o->$t', same(d, s, 4096));
        copyN(d, s, 100 + o); check('$kind 复制任意长 $o->$t', same(d, s, 100 + o));
      }
    }
  }
  for (var shift = -9; shift <= 9; shift++) {
    final a = Uint8List.fromList(base.sublist(0, 200)), want = Uint8List.fromList(a);
    for (var i = 0; i < 64; i++) { want[50 + shift + i] = base[50 + i]; }
    overlap(Uint8List.sublistView(a, 50 + shift), Uint8List.sublistView(a, 50)); check('重叠 $shift', same(a, want, 200));
  }
  final bd = ByteData(64);
  for (var o = 0; o < 9; o++) {
    bd.setFloat64(o, 1.5 + o, Endian.little); check('double $o', bd.getFloat64(o, Endian.little) == 1.5 + o);
    bd.setFloat32(o, 2.5 + o, Endian.little); check('float $o', bd.getFloat32(o, Endian.little) == 2.5 + o);
    bd.setInt64(o, 0x1122334455667788 + o, Endian.little); check('int64 $o', bd.getInt64(o, Endian.little) == 0x1122334455667788 + o);
    bd.setUint32(o, 0x99887766, Endian.big); check('uint32 $o', bd.getUint32(o, Endian.big) == 0x99887766);
  }
  for (var o = 0; o < 8; o++) {
    final p = (native + o).cast<Mixed>(); p.ref..a = 7..b = 3.25..c = -5..d = 0.5..e = 123456789;
    check('紧凑结构体 $o', p.ref.a == 7 && p.ref.b == 3.25 && p.ref.c == -5 && p.ref.d == 0.5 && p.ref.e == 123456789);
    final q = (native + 64 + 7 - o).cast<Mixed>(); q.ref = p.ref; check('复制紧凑结构体 $o', q.ref.b == 3.25 && q.ref.c == -5);
    final f = Struct.create<Mixed>(); f.b = 9.75; f.c = 77; check('Dart 堆结构体', f.b == 9.75 && f.c == 77);
  }
  for (var o = 0; o < 8; o++) {
    final p = (native + 200 + o).cast<Big>(), q = (native + 300 + 7 - o).cast<Big>(); p.ref..a = 1..b = 2..c = 3..d = 4;
    q.ref = p.ref; check('复制 16 字节的紧凑结构体 $o', q.ref.a == 1 && q.ref.b == 2 && q.ref.c == 3 && q.ref.d == 4);
  }
  final text = 'abcdefghijklmnopqrstuvwxyz0123456789中文测试文字内容' * 3;
  for (var o = 0; o < 9; o++) { check('子串 $o', text.substring(o, o + 33).codeUnitAt(0) == text.codeUnitAt(o) && text.substring(o).length == text.length - o); check('拼接', (text.substring(o, 20) + text.substring(1, 30)).length == 49 - o); }
  final doubles = Float64List.fromList([for (var i = 0; i < 100; i++) i / 3]), dst = Float64List(100); dst.setRange(3, 90, doubles, 5); check('double 数组', dst[3] == doubles[5] && dst[89] == doubles[91]);
  // 8 和 16 字节元素的复制：前后重叠、任意长度、sublist
  for (var shift = -3; shift <= 3; shift++) {
    for (final n in [1, 2, 3, 7, 16, 40]) {
      final a = Int64List.fromList([for (var i = 0; i < 60; i++) i * 0x100000001 - 7]), want = Int64List.fromList(a);
      for (var i = 0; i < n; i++) { want[10 + shift + i] = 0x100000001 * (10 + i) - 7; }
      a.setRange(10 + shift, 10 + shift + n, a, 10); var ok = true; for (var i = 0; i < 60; i++) { ok = ok && a[i] == want[i]; } check('int64 重叠 $shift $n', ok);
      final f = Float32x4List(60); for (var i = 0; i < 60; i++) { f[i] = Float32x4(i + 0.0, i + 0.25, i + 0.5, i + 0.75); }
      f.setRange(10 + shift, 10 + shift + n, f, 10); ok = true;
      for (var i = 0; i < 60; i++) { final k = i >= 10 + shift && i < 10 + shift + n ? i - shift : i; ok = ok && f[i].x == k && f[i].w == k + 0.75; } check('simd 重叠 $shift $n', ok);
      check('sublist $n', a.sublist(5, 5 + n).last == a[4 + n] && f.sublist(5, 5 + n).last.y == f[4 + n].y);
    }
  }
  final fixed = Float64List(32), from = Float64List.fromList([for (var i = 0; i < 40; i++) i * 1.5]); fixed.setRange(0, 32, from); check('定长 double', fixed[31] == 46.5 && fixed[0] == 0);
  print('对齐测试共 ${passed + failed} 项，通过 $passed，失败 $failed'); exitCode = failed == 0 ? 0 : 1;
}
