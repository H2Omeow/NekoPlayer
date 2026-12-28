// 仅供在 Wine 里测试：给 HLSL 源码补上 Wine 编译器缺的 atan2，再交给 Wine 自己的 d3dcompiler_43。
#include <windows.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
static const char fix[] =
"float neko_a2(float y,float x){float ax=abs(x),ay=abs(y);float a=min(ax,ay)/max(max(ax,ay),1e-30);float s=a*a;float r=((-0.0464964749*s+0.15931422)*s-0.327622764)*s*a+a;if(ay>ax)r=1.57079637-r;if(x<0)r=3.14159274-r;if(y<0)r=-r;return r;}\n"
"#define atan2 neko_a2\n#line 1\n";
typedef HRESULT(WINAPI *Compile)(const void *, SIZE_T, const char *, const void *, void *, const char *, const char *, UINT, UINT, void **, void **);
typedef HRESULT(WINAPI *Disasm)(const void *, SIZE_T, UINT, const char *, void **);
static FARPROC get(const char *n) { static HMODULE m; if (!m) m = LoadLibraryA("d3dcompiler_43.dll"); return GetProcAddress(m, n); }
__declspec(dllexport) HRESULT WINAPI D3DCompile(const void *s, SIZE_T n, const char *name, const void *defs, void *inc, const char *entry, const char *target, UINT f1, UINT f2, void **code, void **err) {
    char *buf = malloc(n + sizeof fix); memcpy(buf, fix, sizeof fix - 1); memcpy(buf + sizeof fix - 1, s, n);
    HRESULT h = ((Compile)get("D3DCompile"))(buf, n + sizeof fix - 1, name, defs, inc, entry, target, f1, f2, code, err);
    if (FAILED(h) && getenv("NEKO_HLSL_DUMP")) { static LONG k; char p[64]; sprintf(p, "hlsl-%ld.txt", InterlockedIncrement(&k)); FILE *f = fopen(p, "wb"); if (f) { fwrite(s, 1, n, f); if (err && *err) { void **v = *(void ***)*err; fprintf(f, "\n// %s\n", ((const char *(WINAPI *)(void *))v[3])(*err)); } fclose(f); } }
    free(buf); return h;
}
__declspec(dllexport) HRESULT WINAPI D3DDisassemble(const void *s, SIZE_T n, UINT f, const char *c, void **o) { return ((Disasm)get("D3DDisassemble"))(s, n, f, c, o); }
