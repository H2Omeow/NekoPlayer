"""按 Dart 官方源文件清单生成 build.ninja，用来单独编 gen_snapshot 和 dartaotruntime。

用法: gen_dart.py 目标 输出目录，再到输出目录里运行 ninja。目标有：
  gensnapshot-<windows|linux>-arm            在 Linux x64 上运行的 gen_snapshot
  gensnapshot-<windows|linux>-arm-winhost    在 Windows x64 上运行的 gen_snapshot
  gensnapshot-linux-x64                      用来生成 x86 引擎内置的核心快照
  aotruntime-<windows|linux>-arm             单独的 Dart 运行时，测试用
"""
import json, os, pathlib, re, subprocess, sys
ROOT=pathlib.Path(os.environ.get("NEKO32_ROOT", pathlib.Path.home()/"neko32"))
SDK=ROOT/'src/sdk'; RT=SDK/'runtime'; SRC=ROOT/'src'; W=ROOT/'dart32'
target, out = sys.argv[1], pathlib.Path(sys.argv[2]).resolve(); out.mkdir(parents=True, exist_ok=True)
TC=str(next((ROOT/'tc').glob('*/bin')))
def gni(path, *names):
    text=re.sub(r'#.*','',(RT/path).read_text()); r=[]
    for n in names:
        for m in re.finditer(r'\b'+n+r'\s*\+?=\s*\[(.*?)\]',text,re.S): r+=re.findall(r'"([^"]+)"',m.group(1))
    return [str((RT/path).parent/x) for x in r if x.endswith(('.cc','.c','.S'))]
vm=gni('vm/vm_sources.gni','vm_sources')+gni('vm/compiler/compiler_sources.gni','compiler_api_sources','disassembler_sources')+gni('vm/ffi/ffi_sources.gni','ffi_sources')+gni('vm/heap/heap_sources.gni','heap_sources')+gni('vm/regexp/regexp_sources.gni','regexp_sources')
compiler=gni('vm/compiler/compiler_sources.gni','compiler_sources')
lib=[str(RT/'vm'/x) for x in('bootstrap.cc','dart_api_impl.cc','native_api_impl.cc','analyze_snapshot_api_impl.cc')]
for f in (RT/'lib').glob('*_sources.gni'): lib+=[str(RT/'lib'/x) for x in re.findall(r'"([^"]+\.cc)"',f.read_text())]
plat=gni('platform/platform_sources.gni','platform_sources')
io=gni('bin/io_impl_sources.gni','io_impl_sources')+[str(RT/'bin'/x) for x in('builtin_natives.cc','io_natives.cc')]
builtin=gni('bin/builtin_impl_sources.gni','builtin_impl_sources')
embed=[str(RT/'bin'/x) for x in('dart_embedder_api_impl.cc','error_exit.cc','icu.cc','options.cc','snapshot_utils.cc','vmservice_impl.cc','crashpad.cc')]+gni('bin/native_assets_impl_sources.gni','native_assets_impl_sources')
loaders=[str(RT/'bin'/x) for x in('elf_loader.cc','macho_loader.cc','mappable.cc','virtual_memory_fuchsia.cc','virtual_memory_posix.cc','virtual_memory_win.cc')]
exe=[str(RT/'bin'/x) for x in('builtin.cc','dart_io_api_impl.cc','gzip.cc','loader.cc','main.cc','main_impl.cc','main_options.cc','snapshot_empty.cc')]
dc=[str(p) for p in (SDK/'third_party/double-conversion/src').glob('*.cc')]
icu=[str(p) for p in (SRC/'icu/icu4c/source/common').glob('*.cpp')]+[str(p) for p in (SRC/'icu/icu4c/source/stubdata').glob('*.cpp')]
bj=json.loads((SRC/'boringssl/gen/sources.json').read_text())
bssl=[str(SRC/'boringssl'/x) for k in('bcm','crypto','ssl') for x in bj[k]['srcs']]
z=[str(p) for p in (W/'inc/zlib').glob('*.c')]
common=['-std=c++20','-fno-rtti','-fno-exceptions','-DNDEBUG','-DPRODUCT','-I'+str(RT),'-I'+str(SDK),'-I'+str(RT/'include'),'-I'+str(SDK/'third_party'),'-I'+str(W/'inc'),'-I'+str(SRC/'icu/icu4c/source/common'),'-I'+str(SRC/'icu/icu4c/source/i18n'),'-I'+str(SRC/'boringssl/include'),'-DU_USING_ICU_NAMESPACE=0','-DU_STATIC_IMPLEMENTATION','-ffunction-sections','-fdata-sections','-w']
win=['-D_WIN32_WINNT=0x0A00','-DWINVER=0x0A00','-DNTDDI_VERSION=0x0A000006','-DPSAPI_VERSION=1','-D_WINDOWS','-DWIN32','-DUNICODE','-D_UNICODE','-DNOMINMAX','-DWIN32_LEAN_AND_MEAN','-I'+str(W/'inc/case')]; prelude=['-include',str(W/'inc/mingw_prelude.h')]
T={
 'aotruntime-windows-arm': dict(cc=TC+'/armv7-w64-mingw32-clang',cxx=TC+'/armv7-w64-mingw32-clang++',ar=TC+'/llvm-ar',d=['-DDART_TARGET_OS_WINDOWS','-DTARGET_ARCH_ARM','-DDART_PRECOMPILED_RUNTIME','-DEXCLUDE_CFE_AND_KERNEL_PLATFORM','-DDART_IO_ROOT_CERTS_DISABLED']+win,aot=1,win=1,out='dartaotruntime.exe'),
 'aotruntime-linux-arm': dict(cc='arm-linux-gnueabihf-gcc',cxx='arm-linux-gnueabihf-g++',ar='arm-linux-gnueabihf-ar',d=['-DDART_TARGET_OS_LINUX','-DTARGET_ARCH_ARM','-DDART_PRECOMPILED_RUNTIME','-DEXCLUDE_CFE_AND_KERNEL_PLATFORM','-DDART_IO_ROOT_CERTS_DISABLED'],aot=1,win=0,out='dartaotruntime'),
}
OSD={'windows':'-DDART_TARGET_OS_WINDOWS','linux':'-DDART_TARGET_OS_LINUX'}; AD={'arm':'-DTARGET_ARCH_ARM','x86':'-DTARGET_ARCH_IA32','x64':'-DTARGET_ARCH_X64'}
if target.startswith('gensnapshot-'):   # gensnapshot-<目标系统>-<目标架构>[-winhost]
    _,tos,ta,*h=target.split('-'); wh=h==['winhost']
    T={'cc':TC+'/x86_64-w64-mingw32-clang' if wh else 'clang','cxx':TC+'/x86_64-w64-mingw32-clang++' if wh else 'clang++','ar':TC+'/llvm-ar' if wh else 'llvm-ar-18',
       'd':[OSD[tos],AD[ta],'-DDART_PRECOMPILER','-DDART_IO_SECURE_SOCKET_DISABLED','-DEXCLUDE_CFE_AND_KERNEL_PLATFORM']+(win if wh else []),'aot':0,'win':int(wh),'out':'gen_snapshot'+('.exe' if wh else '')}
else: T=T[target]
srcs=vm+lib+plat+dc+builtin+io+embed
if T['aot']: srcs+=loaders+exe
else: srcs=vm+compiler+lib+plat+dc+builtin+io+[str(RT/'bin'/x) for x in('builtin.cc','error_exit.cc','gzip.cc','loader.cc','snapshot_utils.cc','builtin_gen_snapshot.cc','dfe.cc','gen_snapshot.cc','options.cc','vmservice_impl.cc','dart_io_api_impl.cc')]
seen=set(); srcs=[s for s in srcs if not(s in seen or seen.add(s))]
srcs=[s for s in srcs if not s.endswith(('_test.cc','.S')) and (T['aot'] or not s.endswith('/builtin_natives.cc'))]
n=['ninja_required_version = 1.7',f'cc = {T["cc"]}',f'cxx = {T["cxx"]}',f'ar = {T["ar"]}',
 'rule cxx\n  command = $cxx -MMD -MF $out.d $flags -c $in -o $out\n  depfile = $out.d\n  deps = gcc\n  description = CXX $in',
 'rule cc\n  command = $cc -MMD -MF $out.d $flags -c $in -o $out\n  depfile = $out.d\n  deps = gcc\n  description = CC $in',
 'rule ar\n  command = rm -f $out && $ar rcs $out @$out.rsp\n  rspfile = $out.rsp\n  rspfile_content = $in\n  description = AR $out',
 'rule link\n  command = $cxx @$out.rsp $ldflags -o $out\n  rspfile = $out.rsp\n  rspfile_content = $in\n  description = LINK $out']
def emit(group, files, flags, cflags=None):
    objs=[]
    for f in files:
        o=f'obj/{group}/'+re.sub(r'[^\w.]','_',f.split('/src/')[-1])+'.o'; c=f.endswith('.c')
        n.append(f'build {o}: {"cc" if c else "cxx"} {f}\n  flags = {" ".join(cflags if c and cflags is not None else flags)}'); objs.append(o)
    return objs
O=['-O2']
T['d']=T['d']+(prelude if T['win'] else []); dart=emit('dart',srcs,O+common+T['d'])
if not T['win'] and not T['aot']: pass
ver=out/'version.cc'
v=(RT/'vm/version_in.cc').read_text()
for a,b in {'{{VERSION_STR}}':'3.13.5','{{SEMANTIC_SDK_VERSION}}':'3.13.5','{{GIT_HASH}}':'0000000000','{{CHANNEL}}':'stable','{{COMMIT_TIME}}':'local 32-bit port','{{SNAPSHOT_HASH}}':'0451907c2eaa8467e848c0067bfe8ed4'}.items(): v=v.replace(a,b)
ver.write_text(v); dart+=emit('dart',[str(ver)],O+common+T['d'])
sysd=win if T['win'] else []
icuo=emit('icu',icu,O+['-std=c++20','-DU_COMMON_IMPLEMENTATION','-DU_STATIC_IMPLEMENTATION','-DU_DISABLE_RENAMING=0','-I'+str(SRC/'icu/icu4c/source/common'),'-w']+sysd)
bo=emit('bssl',bssl,O+['-std=c++20','-fno-exceptions','-fno-rtti','-DOPENSSL_NO_ASM','-DOPENSSL_SMALL','-DBORINGSSL_IMPLEMENTATION','-I'+str(SRC/'boringssl/include'),'-w']+sysd,O+['-std=c17','-DOPENSSL_NO_ASM','-DBORINGSSL_IMPLEMENTATION','-I'+str(SRC/'boringssl/include'),'-w']+sysd)
zo=emit('zlib',[x for x in z if not re.search(r'example|minigzip',x)],O,O+['-w','-DHAVE_UNISTD_H' if not T['win'] else '-DWIN32'])
for g,o in(('icu',icuo),("bssl",bo),('zlib',zo)): n.append(f'build lib{g}.a: ar {" ".join(o)}')
ld='-static -lole32 -liphlpapi -lpsapi -lws2_32 -lrpcrt4 -lshlwapi -lwinmm -lcrypt32 -lbcrypt -ladvapi32 -ldbghelp -loleaut32 -lpathcch -lwbemuuid -luuid -lwinpthread -Wl,--gc-sections -Wl,--error-limit=0' if T['win'] else '-static-libstdc++ -static-libgcc -lpthread -ldl -Wl,--gc-sections'
n.append(f'build {T["out"]}: link {" ".join(dart)} libbssl.a libicu.a libzlib.a\n  ldflags = {ld}')
n.append(f'build dart: phony {" ".join(dart)}\ndefault {T["out"]}')
(out/'build.ninja').write_text('\n'.join(n)+'\n'); print(target,'Dart 源文件',len(dart),'ICU',len(icuo),'BoringSSL',len(bo),'zlib',len(zo))
