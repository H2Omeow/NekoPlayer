// eglQueryString for the libEGL.dll that forwards to av_libglesv2.dll.
//
// ANGLE lists EGL_EXT_device_query only among the client extensions
// (EGL_NO_DISPLAY), as the specification says. mpv 0.39 looks for it only in the
// extension list of the display, does not find it and silently gives up on
// d3d11-egl, so every video is decoded on the CPU. The name is added to the list
// of the display here. Later versions of mpv look in both lists; this file can go
// once the bundled libmpv is one of them.
//
// The library has no entry point and no C runtime. The volatile pointers keep the
// compiler from turning the loops into calls to strlen and memcpy.

__declspec(dllimport) const char* __stdcall EGL_QueryString(void* display, int name);

enum { kExtensions = 0x3055 };

static const char kDeviceQuery[] = "EGL_EXT_device_query";
static char g_extensions[16384];

static unsigned Length(const volatile char* text) {
  unsigned length = 0;
  while (text[length]) length++;
  return length;
}

static int Contains(const volatile char* text, const volatile char* word) {
  for (; *text; text++) {
    unsigned i = 0;
    while (word[i] && text[i] == word[i]) i++;
    if (!word[i]) return 1;
  }
  return 0;
}

static void Copy(volatile char* to, const volatile char* from, unsigned length) {
  unsigned i;
  for (i = 0; i < length; i++) to[i] = from[i];
}

const char* __stdcall eglQueryString(void* display, int name) {
  const char* own = EGL_QueryString(display, name);
  const char* client;
  unsigned name_length;
  unsigned length;
  if (!display || name != kExtensions || !own || Contains(own, kDeviceQuery)) return own;
  client = EGL_QueryString(0, kExtensions);
  if (!client || !Contains(client, kDeviceQuery)) return own;
  name_length = Length(kDeviceQuery);
  length = Length(own) + 1;
  if (name_length + 1 + length > sizeof(g_extensions)) return own;
  // Every display of this runtime reports the same list, so a second thread only
  // writes the same bytes again.
  Copy(g_extensions, kDeviceQuery, name_length);
  Copy(g_extensions + name_length, " ", 1);
  Copy(g_extensions + name_length + 1, own, length);
  return g_extensions;
}
