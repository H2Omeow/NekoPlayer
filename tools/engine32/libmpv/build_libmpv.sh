#!/bin/bash
# 用 llvm-mingw 为 32 位 Windows 编 libmpv（LGPL）。用法: build_libmpv.sh arm|x86
set -euo pipefail; . "$(dirname "$0")/../scripts/common.sh"; BASE=$ROOT
ARCH=$1; ROOT=$BASE/w32; SRC=$ROOT/src; JOBS=${JOBS:-2}
TC=$LLVM_MINGW/bin
case $ARCH in
  arm) T=armv7-w64-mingw32; FAM=arm; CPU=armv7; FFARCH="--arch=armv7-a"; TUNE="-mtune=cortex-a15";;
  x86) T=i686-w64-mingw32; FAM=x86; CPU=i686; FFARCH="--arch=i686 --cpu=i686"; TUNE="-msse2 -mfpmath=sse";;
esac
W=$ROOT/build/$ARCH; P=$W/prefix; mkdir -p "$P/lib/pkgconfig" "$W/log"
export PATH=$TC:$PATH PKG_CONFIG_LIBDIR=$P/lib/pkgconfig PKG_CONFIG_PATH=
cat > "$W/cross.txt" <<CROSS
[binaries]
c = '$T-clang'
cpp = '$T-clang++'
ar = '$T-ar'
ranlib = '$T-ranlib'
strip = '$T-strip'
windres = '$T-windres'
pkg-config = 'pkg-config'
nasm = 'nasm'
[built-in options]
c_args = ['-I$P/include', $(printf "'%s'," $TUNE | sed 's/,$//')]
cpp_args = ['-I$P/include', $(printf "'%s'," $TUNE | sed 's/,$//')]
c_link_args = ['-L$P/lib', '-static']
cpp_link_args = ['-L$P/lib', '-static']
[host_machine]
system = 'windows'
cpu_family = '$FAM'
cpu = '$CPU'
endian = 'little'
CROSS
step() { local n=$1; shift; [ -f "$W/.done-$n" ] && return 0; local s=$SECONDS; echo "[$ARCH] $n ..."; if "$@" > "$W/log/$n.log" 2>&1; then touch "$W/.done-$n"; echo "[$ARCH] $n 完成，$((SECONDS-s)) 秒"; else echo "[$ARCH] $n 失败，日志末尾："; tail -40 "$W/log/$n.log"; exit 1; fi; }
m() { local n=$1; shift; rm -rf "$W/$n"; meson setup "$W/$n" "$SRC/$n" --cross-file "$W/cross.txt" --prefix "$P" --libdir lib --buildtype release -Ddefault_library=static "$@" && ninja -C "$W/$n" -j$JOBS && ninja -C "$W/$n" install; }
zlib() { rm -rf "$W/zlib"; cp -r "$SRC/zlib" "$W/zlib"; cd "$W/zlib"; make -f win32/Makefile.gcc -j$JOBS PREFIX=$T- CC=$T-clang LOC="$TUNE" libz.a; cp zlib.h zconf.h "$P/include/" 2>/dev/null || { mkdir -p "$P/include"; cp zlib.h zconf.h "$P/include/"; }; cp libz.a "$P/lib/"; printf 'prefix=%s\nlibdir=${prefix}/lib\nincludedir=${prefix}/include\nName: zlib\nDescription: zlib\nVersion: 1.3.2\nLibs: -L${libdir} -lz\nCflags: -I${includedir}\n' "$P" > "$P/lib/pkgconfig/zlib.pc"; }
ff() { rm -rf "$W/ffmpeg"; mkdir -p "$W/ffmpeg"; cd "$W/ffmpeg"
  local sel; sel=$(grep -oE -- '--enable-(decoder|demuxer|parser|protocol|filter|encoder)=[^ ]+' "$KIT/libmpv/ffmpeg-features.txt" | grep -vE '=(srt|lib|vapoursynth|ljpeg)' | grep -vE 'decoder=lib|demuxer=(lib|dash|vapoursynth)|protocol=(srt|libssh)' | sort -u | tr '\n' ' ')
  "$SRC/ffmpeg7/configure" --enable-cross-compile --cross-prefix=$T- --cc=$T-clang --cxx=$T-clang++ $FFARCH --target-os=mingw32 --prefix="$P" --pkg-config=pkg-config --pkg-config-flags=--static \
    --enable-static --disable-shared --disable-autodetect --disable-programs --disable-doc --disable-debug --disable-avdevice --disable-postproc \
    --disable-everything --enable-bsfs --enable-hwaccels --enable-d3d11va --enable-dxva2 --enable-w32threads --enable-network --enable-schannel --enable-zlib --enable-libdav1d \
    $sel --enable-decoder=libdav1d --enable-demuxer=srt --enable-decoder=srt --enable-filter=aresample,aformat,anull,atrim,atempo,abuffer,abuffersink,buffer,buffersink,format,scale,null,copy,volume,equalizer,firequalizer,loudnorm,pan,rubberband \
    --extra-cflags="-I$P/include $TUNE -Wno-error=int-conversion" --extra-ldflags="-L$P/lib -static" || { tail -60 ffbuild/config.log; return 1; }
  make -j$JOBS && make install; }
mpv() { rm -rf "$W/mpv"; meson setup "$W/mpv" "$SRC/mpv" --cross-file "$W/cross.txt" --prefix "$P" --libdir lib --buildtype release -Ddefault_library=shared -Dprefer_static=true \
    -Dauto_features=disabled -Dgpl=false -Dcplayer=false -Dlibmpv=true -Dbuild-date=false -Dtests=false \
    -Dwin32-threads=enabled -Dzlib=enabled -Dwasapi=enabled -Dgl=enabled -Dplain-gl=enabled -Degl-angle=enabled -Dd3d-hwaccel=enabled -Dd3d9-hwaccel=disabled \
    -Dc_args="-I$P/include $TUNE -I$SRC/angle/include -Wno-error=int-conversion" -Dc_link_args="-L$P/lib -static -lc++" && ninja -C "$W/mpv" -j$JOBS; }
step zlib zlib
step freetype m freetype -Dzlib=system -Dbrotli=disabled -Dbzip2=disabled -Dharfbuzz=disabled -Dpng=disabled -Dtests=disabled
step fribidi m fribidi -Ddocs=false -Dbin=false -Dtests=false
step harfbuzz m harfbuzz -Dauto_features=disabled -Dtests=disabled -Ddocs=disabled -Dutilities=disabled -Dsubset=disabled -Draster=disabled -Dvector=disabled -Dgpu=disabled -Dbenchmark=disabled -Dintrospection=disabled
step libass m libass -Dfontconfig=disabled -Ddirectwrite=enabled -Dcoretext=disabled -Dlibunibreak=disabled -Dasm=$([ $ARCH = x86 ] && echo enabled || echo disabled) -Dtest=disabled -Dcompare=disabled -Dprofile=disabled -Dfuzz=disabled -Dcheckasm=disabled
step dav1d m dav1d -Denable_tools=false -Denable_tests=false
step libplacebo m libplacebo -Dauto_features=disabled -Dvulkan=disabled -Dopengl=disabled -Dd3d11=disabled -Dglslang=disabled -Dshaderc=disabled -Dlcms=disabled -Ddovi=disabled -Dlibdovi=disabled -Dunwind=disabled -Dxxhash=disabled -Ddemos=false -Dtests=false -Dbench=false -Dfuzz=false
step ffmpeg ff
step mpv mpv
ls -la "$W/mpv/"*.dll
