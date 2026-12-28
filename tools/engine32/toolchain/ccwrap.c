/* 把 GN 给 Windows 目标生成的 MSVC 风格参数翻译成 llvm-mingw 的 clang 参数，然后执行真正的编译器。
   用法: ccwrap 编译器 参数... ；NEKO_CC_EXTRA 之外的固定附加参数见下方。 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
static char *out[20000]; static int n;
static void add(const char *s) { if (n < 19990) out[n++] = strdup(s); }
static int pre(const char *s, const char *p) { return strncmp(s, p, strlen(p)) == 0; }
int main(int c, char **v) {
  int exc = 0, cxx = strstr(v[1], "++") != 0, link = 1; const char *opt = "-O2";
  add(v[1]);
  for (int i = 2; i < c; i++) if (!strcmp(v[i], "-c")) link = 0;
  for (int i = 2; i < c; i++) {
    char *a = v[i], b[4096]; size_t l = strlen(a);
    if (l > 4 && !strcasecmp(a + l - 4, ".lib") && !pre(a, "-Wl,")) {        /* 系统导入库名: -lOle32.lib / Ole32.lib */
      char *s = pre(a, "-l") ? a + 2 : a; if (access(s, F_OK) == 0) { add(s); continue; }
      if (!strncasecmp(s, "onecore.", 8) || !strncasecmp(s, "FontSub.", 8)) { if (!strncasecmp(s, "FontSub.", 8)) add("-lfontsub"); continue; }
      snprintf(b, sizeof b, "-l%.*s", (int)(strlen(s) - 4), s); for (char *p = b + 2; *p; p++) if (*p >= 'A' && *p <= 'Z') *p += 32; add(b); continue;
    }
    if (a[0] == '/' && access(a, F_OK) != 0) {
      if (pre(a, "/std:")) { snprintf(b, sizeof b, "-std=%s", !strcmp(a + 5, "c++latest") ? "c++23" : a + 5); add(b); }
      else if (!strcmp(a, "/GR-")) add("-fno-rtti"); else if (!strcmp(a, "/GR")) add("-frtti");
      else if (pre(a, "/EHsc") || pre(a, "/EHs")) exc = 1;
      else if (!strcmp(a, "/O1")) opt = "-Os"; else if (!strcmp(a, "/O2") || !strcmp(a, "/Ox")) opt = "-O2"; else if (!strcmp(a, "/Od")) opt = "-O0";
      else if (!strcmp(a, "/arch:AVX")) add("-mavx"); else if (!strcmp(a, "/arch:AVX2")) { add("-mavx2"); add("-mfma"); add("-mf16c"); add("-mbmi"); add("-mbmi2"); add("-mlzcnt"); }
      else if (!strcmp(a, "/arch:AVX512")) { add("-mavx512f"); add("-mavx512dq"); add("-mavx512cd"); add("-mavx512bw"); add("-mavx512vl"); }
      else if (!strcmp(a, "/arch:SSE2")) add("-msse2");
      else if (pre(a, "/DEF:")) add(a + 5); else if (pre(a, "/DELAYLOAD") || pre(a, "/DYNAMICBASE") || pre(a, "/DEBUG")) continue;
      else if (pre(a, "/FI")) { add("-include"); add(a + 3); }
      else if (pre(a, "/D")) { snprintf(b, sizeof b, "-D%s", a + 2); add(b); } else if (pre(a, "/I")) { snprintf(b, sizeof b, "-I%s", a + 2); add(b); }
      else if (pre(a, "/clang:")) add(a + 7);
      continue;
    }
    if (pre(a, "--target=") || !strcmp(a, "-m32") || !strcmp(a, "-m64") || pre(a, "-Werror") || pre(a, "-W") && !pre(a, "-Wl,") && !pre(a, "-Wp,") && !pre(a, "-Wa,") || !strcmp(a, "-fcolor-diagnostics") || pre(a, "-flto") || pre(a, "-gsplit") || pre(a, "-fcrash-diag")) continue;
    if (pre(a, "-O")) { opt = !strcmp(a, "-Oz") ? "-Os" : v[i]; continue; }
    if (!strcmp(a, "-Xclang") && i + 1 < c && (!strcmp(v[i + 1], "-fno-cxx-modules") || pre(v[i + 1], "-add-plugin") || pre(v[i + 1], "-load") || pre(v[i + 1], "-plugin"))) { i++; continue; }
    add(a);
  }
  if (!link) {
    add(opt); add("-w"); add("-ffunction-sections"); add("-fdata-sections"); add("-fno-ident");
    if (cxx) { add(exc ? "-fexceptions" : "-fno-exceptions"); }
    char *e = getenv("NEKO_CC_EXTRA"); (void)e;
    /* 只给引擎自己的代码（和 Dart、tonic、无障碍）加预包含头文件，第三方库保持原样 */
    int own = 0, dart = 0;
    for (int i = 2; i < c; i++) if (!strcmp(v[i], "-c") && i + 1 < c) {
      char *s = v[i + 1], *t = strstr(s, "/third_party/");
      dart = strstr(s, "/third_party/dart/runtime") != 0;
      own = strstr(s, "flutter/") && (!t || pre(t, "/third_party/dart/runtime") || pre(t, "/third_party/tonic") || pre(t, "/third_party/accessibility"));
    }
    add("-I" NEKO_INC "/case"); if (cxx && !own) { add("-include"); add("_mingw.h"); } if (cxx && own) { add("-I" NEKO_INC "/atl"); add("-include"); add(dart ? NEKO_INC "/dart_prelude.h" : NEKO_INC "/engine_prelude_final.h"); }
  }
  out[n] = 0; if (getenv("NEKO_CC_SHOW")) { for (int i = 0; i < n; i++) fprintf(stderr, "%s ", out[i]); fputc('\n', stderr); }
  execvp(out[0], out); perror(out[0]); return 127;
}
