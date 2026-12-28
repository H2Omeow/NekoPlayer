// 单独验证 ANGLE：离屏清屏、画三角形、读回像素；再在窗口里画一帧。
#include <windows.h>
#include <stdio.h>
#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <GLES2/gl2.h>
#ifndef EGL_PLATFORM_ANGLE_ANGLE
#define EGL_PLATFORM_ANGLE_ANGLE 0x3202
#define EGL_PLATFORM_ANGLE_TYPE_ANGLE 0x3203
#define EGL_PLATFORM_ANGLE_TYPE_D3D11_ANGLE 0x3208
#define EGL_PLATFORM_ANGLE_DEVICE_TYPE_ANGLE 0x3209
#define EGL_PLATFORM_ANGLE_DEVICE_TYPE_D3D_WARP_ANGLE 0x320B
#endif
static int bad;
#define P(n) static __typeof__(&n) p_##n
P(eglGetProcAddress);P(eglInitialize);P(eglChooseConfig);P(eglCreateContext);P(eglCreatePbufferSurface);P(eglCreateWindowSurface);P(eglMakeCurrent);P(eglSwapBuffers);P(eglGetError);P(eglBindAPI);P(eglQueryString);
static PFNEGLGETPLATFORMDISPLAYEXTPROC getDisplay;
static void px(const char *what, int x, int y, int r, int g, int b) { GLubyte c[4] = {0}; void (GL_APIENTRY *rp)(int,int,int,int,unsigned,unsigned,void*) = (void *)p_eglGetProcAddress("glReadPixels"); rp(x, y, 1, 1, GL_RGBA, GL_UNSIGNED_BYTE, c); int ok = abs(c[0]-r) < 4 && abs(c[1]-g) < 4 && abs(c[2]-b) < 4; printf("%s  %s: 读到 %d,%d,%d 应为 %d,%d,%d\n", ok ? "通过" : "失败", what, c[0], c[1], c[2], r, g, b); bad += !ok; }
#define GL(ret, name, args) ret (GL_APIENTRY *name) args = (void *)p_eglGetProcAddress(#name)
static LRESULT CALLBACK wp(HWND h, UINT m, WPARAM w, LPARAM l) { return DefWindowProcA(h, m, w, l); }
int main(int argc, char **argv) {
    SetConsoleOutputCP(65001); setvbuf(stdout, 0, _IONBF, 0);
    LoadLibraryA("libGLESv2.dll"); HMODULE e = LoadLibraryA("libEGL.dll"); if (!e) { printf("libEGL 加载失败 %lu\n", GetLastError()); return 2; }
#define G(n) p_##n = (void *)GetProcAddress(e, #n)
    G(eglGetProcAddress);G(eglInitialize);G(eglChooseConfig);G(eglCreateContext);G(eglCreatePbufferSurface);G(eglCreateWindowSurface);G(eglMakeCurrent);G(eglSwapBuffers);G(eglGetError);G(eglBindAPI);G(eglQueryString);
    getDisplay = (void *)p_eglGetProcAddress("eglGetPlatformDisplayEXT");
    EGLint a[] = {EGL_PLATFORM_ANGLE_TYPE_ANGLE, EGL_PLATFORM_ANGLE_TYPE_D3D11_ANGLE, EGL_NONE};
    EGLDisplay d = getDisplay(EGL_PLATFORM_ANGLE_ANGLE, EGL_DEFAULT_DISPLAY, a); EGLint ma = 0, mi = 0;
    if (!p_eglInitialize(d, &ma, &mi)) { printf("eglInitialize 失败 0x%x\n", p_eglGetError()); return 3; }
    printf("EGL %d.%d  %s\n", ma, mi, p_eglQueryString(d, EGL_VERSION)); p_eglBindAPI(EGL_OPENGL_ES_API);
    EGLint ca[] = {EGL_RED_SIZE, 8, EGL_GREEN_SIZE, 8, EGL_BLUE_SIZE, 8, EGL_ALPHA_SIZE, 8, EGL_RENDERABLE_TYPE, EGL_OPENGL_ES2_BIT, EGL_SURFACE_TYPE, EGL_WINDOW_BIT | EGL_PBUFFER_BIT, EGL_NONE}; EGLConfig c; EGLint n = 0;
    if (!p_eglChooseConfig(d, ca, &c, 1, &n) || !n) { printf("没有可用配置\n"); return 4; }
    EGLint xa[] = {EGL_CONTEXT_CLIENT_VERSION, 2, EGL_NONE}; EGLContext x = p_eglCreateContext(d, c, 0, xa);
    EGLint pa[] = {EGL_WIDTH, 64, EGL_HEIGHT, 64, EGL_NONE}; EGLSurface s = p_eglCreatePbufferSurface(d, c, pa);
    if (!p_eglMakeCurrent(d, s, s, x)) { printf("MakeCurrent 失败 0x%x\n", p_eglGetError()); return 5; }
    GL(const GLubyte *, glGetString, (GLenum)); printf("%s\n%s\n", glGetString(GL_RENDERER), glGetString(GL_VERSION));
    GL(void, glClearColor, (float, float, float, float)); GL(void, glClear, (unsigned)); GL(GLuint, glCreateShader, (GLenum)); GL(void, glShaderSource, (GLuint, int, const char *const *, const int *)); GL(void, glCompileShader, (GLuint)); GL(GLuint, glCreateProgram, (void)); GL(void, glAttachShader, (GLuint, GLuint)); GL(void, glLinkProgram, (GLuint)); GL(void, glUseProgram, (GLuint)); GL(void, glGetProgramiv, (GLuint, GLenum, GLint *)); GL(void, glGetProgramInfoLog, (GLuint, int, int *, char *)); GL(void, glBindAttribLocation, (GLuint, GLuint, const char *)); GL(void, glVertexAttribPointer, (GLuint, int, GLenum, GLboolean, int, const void *)); GL(void, glEnableVertexAttribArray, (GLuint)); GL(void, glDrawArrays, (GLenum, int, int)); GL(void, glViewport, (int, int, int, int)); GL(GLenum, glGetError, (void));
    glViewport(0, 0, 64, 64); glClearColor(1, 0.5f, 0.25f, 1); glClear(GL_COLOR_BUFFER_BIT); px("清屏", 10, 10, 255, 128, 64);
    struct { const char *name, *fs; int r, g, b; } t[] = {
        {"纯色三角形", "precision mediump float; varying vec2 v; void main(){ gl_FragColor=vec4(0.0,1.0,0.0,1.0); }", 0, 255, 0},
        {"插值三角形", "precision mediump float; varying vec2 v; void main(){ gl_FragColor=vec4(v*0.5+0.5,0.0,1.0); }", 129, 129, 0},
        {"atan 着色器", "precision mediump float; varying vec2 v; void main(){ gl_FragColor=vec4(atan(1.0+v.x*0.0,1.0+v.y*0.0)/1.5707963,0.0,1.0,1.0); }", 128, 0, 255}};
    const char *vs = "attribute vec2 p; varying vec2 v; void main(){ v=p; gl_Position=vec4(p,0.0,1.0); }"; static const float tri[] = {-1, -1, 3, -1, -1, 3};
    for (int i = 0; i < 3; i++) {
        GLuint pr = glCreateProgram(); for (int k = 0; k < 2; k++) { GLuint sh = glCreateShader(k ? GL_FRAGMENT_SHADER : GL_VERTEX_SHADER); glShaderSource(sh, 1, k ? &t[i].fs : &vs, 0); glCompileShader(sh); glAttachShader(pr, sh); }
        glBindAttribLocation(pr, 0, "p"); glLinkProgram(pr); GLint ok = 0; glGetProgramiv(pr, GL_LINK_STATUS, &ok); if (!ok) { char log[600] = ""; glGetProgramInfoLog(pr, 599, 0, log); printf("失败  %s 编译不过: %.500s\n", t[i].name, log); bad++; continue; }
        glUseProgram(pr); glVertexAttribPointer(0, 2, GL_FLOAT, 0, 0, tri); glEnableVertexAttribArray(0); glClearColor(0, 0, 0, 1); glClear(GL_COLOR_BUFFER_BIT); glDrawArrays(GL_TRIANGLES, 0, 3); px(t[i].name, 32, 32, t[i].r, t[i].g, t[i].b);
    }
    WNDCLASSA wc = {0}; wc.lpfnWndProc = wp; wc.lpszClassName = "a"; RegisterClassA(&wc); HWND h = CreateWindowA("a", "ANGLE", WS_OVERLAPPEDWINDOW | WS_VISIBLE, 100, 100, 300, 200, 0, 0, 0, 0);
    EGLSurface w = p_eglCreateWindowSurface(d, c, h, 0); printf("窗口表面: %s 0x%x\n", w ? "可用" : "失败", p_eglGetError());
    if (w) { p_eglMakeCurrent(d, w, w, x); for (int i = 0; i < 40; i++) { glClearColor(0, 0.6f, 1, 1); glClear(GL_COLOR_BUFFER_BIT); p_eglSwapBuffers(d, w); MSG m; while (PeekMessageA(&m, 0, 0, 0, PM_REMOVE)) DispatchMessageA(&m); Sleep(50); }
        HDC dc = GetDC(h); COLORREF v = GetPixel(dc, 50, 50); printf("%s  窗口画面: %d,%d,%d 应为 0,153,255\n", abs(GetGValue(v)-153) < 4 && GetBValue(v) > 250 ? "通过" : "失败", GetRValue(v), GetGValue(v), GetBValue(v)); }
    printf("失败数 %d\n", bad); return bad;
}
