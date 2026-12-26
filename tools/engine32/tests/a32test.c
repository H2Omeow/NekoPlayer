// a32test: can Windows 10 ARM32 run plain ARM (A32) code reliably?
// Only kernel32/user32 are used. Results go to the console and a32test.log.
#include <windows.h>

// uint32 f(uint32 n): r1=0; do { r1+=n; r1^=r1>>3; r1=ror(r1,5) } while(--n); return r1
static const DWORD kArmLoop[] = {
    0xe3a01000, // mov  r1, #0
    0xe0811000, // add  r1, r1, r0
    0xe02111a1, // eor  r1, r1, r1, lsr #3
    0xe1a012e1, // ror  r1, r1, #5
    0xe2500001, // subs r0, r0, #1
    0x1afffffa, // bne  add
    0xe1a00001, // mov  r0, r1
    0xe12fff1e, // bx   lr
};
static const WORD kThumbLoop[] = {
    0x2100,         // movs  r1, #0
    0x4401,         // add   r1, r0
    0xea81, 0x01d1, // eor.w r1, r1, r1, lsr #3
    0xea4f, 0x1171, // ror.w r1, r1, #5
    0x3801,         // subs  r0, #1
    0xd1f8,         // bne   add
    0x4608,         // mov   r0, r1
    0x4770,         // bx    lr
};
// Reads *r0 (faults), then returns 0x5a.
static const DWORD kArmFault[] = {
    0xe5901000, // ldr r1, [r0]
    0xe3a0005a, // mov r0, #0x5a
    0xe12fff1e, // bx  lr
};

typedef DWORD (*Fn)(DWORD);
#define ITER 2000000u

static HANDLE g_log = INVALID_HANDLE_VALUE;
static volatile LONG g_stop, g_beat, g_expect, g_faults;
static volatile DWORD g_faultPc, g_faultCpsr;
static DWORD g_codeBase;
static const char* volatile g_phase = "start";

static void put(const char* s) {
    DWORD n = 0, w;
    while (s[n]) n++;
    WriteFile(GetStdHandle(STD_OUTPUT_HANDLE), s, n, &w, 0);
    if (g_log != INVALID_HANDLE_VALUE) { WriteFile(g_log, s, n, &w, 0); FlushFileBuffers(g_log); }
}
#define SAY(...) do { char b_[512]; wsprintfA(b_, __VA_ARGS__); put(b_); } while (0)

static DWORD reference(DWORD n) {
    DWORD v = 0;
    do { v += n; v ^= v >> 3; v = (v >> 5) | (v << 27); } while (--n);
    return v;
}

static LONG CALLBACK onException(EXCEPTION_POINTERS* e) {
    CONTEXT* c = e->ContextRecord;
    DWORD code = e->ExceptionRecord->ExceptionCode;
    if (g_expect && code == EXCEPTION_ACCESS_VIOLATION && (c->Pc & ~1u) == (DWORD)g_expect) {
        g_faultPc = c->Pc; g_faultCpsr = c->Cpsr;
        InterlockedIncrement(&g_faults);
        c->Pc = (c->Pc & ~1u) + 4;   // bit 0 clear, T clear: resume in A32
        c->Cpsr &= ~0x20u;
        return EXCEPTION_CONTINUE_EXECUTION;
    }
    if (code < 0x80000000u) return EXCEPTION_CONTINUE_SEARCH;
    SAY("CRASH phase=%s code=%08lx pc=%08lx cpsr=%08lx T=%lu lr=%08lx sp=%08lx r0=%08lx r1=%08lx codebase=%08lx\r\n",
        g_phase, code, c->Pc, c->Cpsr, (c->Cpsr >> 5) & 1, c->Lr, c->Sp, c->R0, c->R1, g_codeBase);
    put("RESULT: FAIL (crash)\r\n");
    TerminateProcess(GetCurrentProcess(), 2);
    return EXCEPTION_CONTINUE_SEARCH;
}

static DWORD WINAPI busy(void* p) { volatile DWORD x = 0; (void)p; while (!g_stop) x++; return 0; }
static DWORD WINAPI waker(void* p) { (void)p; while (!g_stop) Sleep(1); return 0; }

static DWORD WINAPI watchdog(void* p) {
    LONG last = -1; int same = 0; (void)p;
    for (;;) {
        Sleep(5000);
        if (g_beat == last) same++; else same = 0;
        last = g_beat;
        if (same >= 12) {
            SAY("HANG phase=%s: no progress for 60 s\r\nRESULT: FAIL (hang)\r\n", g_phase);
            TerminateProcess(GetCurrentProcess(), 3);
        }
    }
}

static BYTE* makeCode(const void* src, DWORD len) {
    BYTE* m = VirtualAlloc(0, 4096, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    DWORD old;
    if (!m) { put("RESULT: FAIL (VirtualAlloc)\r\n"); ExitProcess(4); }
    for (DWORD i = 0; i < len; i++) ((volatile BYTE*)m)[i] = ((const BYTE*)src)[i];
    if (!VirtualProtect(m, 4096, PAGE_EXECUTE_READ, &old)) {
        SAY("VirtualProtect error %lu\r\nRESULT: FAIL\r\n", GetLastError()); ExitProcess(4);
    }
    FlushInstructionCache(GetCurrentProcess(), m, len);
    return m;
}

static void soak(const char* name, Fn f, DWORD want, DWORD ms) {
    DWORD start = GetTickCount(), next = 10000, runs = 0, el;
    g_phase = name;
    SAY("[%s] start, %lu ms\r\n", name, ms);
    while ((el = GetTickCount() - start) < ms) {
        DWORD got = f(ITER);
        runs++; InterlockedIncrement(&g_beat);
        if (got != want) {
            SAY("[%s] WRONG run=%lu got=%08lx want=%08lx\r\nRESULT: FAIL (wrong value)\r\n", name, runs, got, want);
            ExitProcess(5);
        }
        if (el >= next) { SAY("[%s] %lu ms, %lu runs ok\r\n", name, el, runs); next += 10000; }
    }
    SAY("[%s] PASS, %lu runs\r\n", name, runs);
}

typedef struct { Fn f; DWORD want; volatile LONG bad, runs; } Job;
static DWORD WINAPI looper(void* p) {
    Job* j = p;
    while (!g_stop) { if (j->f(ITER) != j->want) j->bad++; j->runs++; InterlockedIncrement(&g_beat); }
    return 0;
}

void start(void) {
    typedef LONG (WINAPI *RtlVer)(OSVERSIONINFOW*);
    static OSVERSIONINFOW v; static CONTEXT ctx; static Job job;
    SYSTEM_INFO si; HANDLE t[8]; int nt = 0; DWORD id;
    g_log = CreateFileA("a32test.log", GENERIC_WRITE, FILE_SHARE_READ, 0, CREATE_ALWAYS, 0, 0);
    AddVectoredExceptionHandler(1, onException);
    v.dwOSVersionInfoSize = sizeof v;
    RtlVer rv = (RtlVer)(void*)GetProcAddress(GetModuleHandleA("ntdll.dll"), "RtlGetVersion");
    if (rv) rv(&v);
    GetSystemInfo(&si);
    SAY("a32test 1  Windows %lu.%lu.%lu  cpus=%lu\r\n", v.dwMajorVersion, v.dwMinorVersion, v.dwBuildNumber, si.dwNumberOfProcessors);

    BYTE* arm = makeCode(kArmLoop, sizeof kArmLoop);
    BYTE* thumb = makeCode(kThumbLoop, sizeof kThumbLoop);
    BYTE* fault = makeCode(kArmFault, sizeof kArmFault);
    Fn fArm = (Fn)(void*)arm, fThumb = (Fn)(void*)(thumb + 1), fFault = (Fn)(void*)fault;
    DWORD want = reference(ITER);
    g_codeBase = (DWORD)arm;
    CreateThread(0, 0, watchdog, 0, 0, &id);

    g_phase = "short"; SAY("[short] A32 one call: %s\r\n", fArm(1000) == reference(1000) ? "ok" : "WRONG");

    // Contention: one busy thread per CPU plus high priority threads waking every tick.
    for (DWORD i = 0; i < si.dwNumberOfProcessors && nt < 4; i++) t[nt++] = CreateThread(0, 0, busy, 0, 0, &id);
    for (int i = 0; i < 2; i++) { t[nt] = CreateThread(0, 0, waker, 0, 0, &id); SetThreadPriority(t[nt++], THREAD_PRIORITY_HIGHEST); }
    soak("thumb-control", fThumb, want, 10000);
    soak("a32-soak", fArm, want, 60000);
    g_stop = 1; WaitForMultipleObjects(nt, t, TRUE, 10000); g_stop = 0;

    g_phase = "a32-fault"; g_expect = (LONG)(DWORD)fault;
    int okFaults = 0;
    for (int i = 0; i < 1000; i++) if (fFault(0x10) == 0x5a) okFaults++;
    g_expect = 0;
    SAY("[a32-fault] %d/1000 resumed, handler ran %ld times, pc=%08lx (code %08lx) cpsr=%08lx T=%lu\r\n",
        okFaults, g_faults, g_faultPc, (DWORD)fault, g_faultCpsr, (g_faultCpsr >> 5) & 1);
    BOOL faultOk = okFaults == 1000 && g_faults == 1000;

    // Suspend / read context / write it back / resume while the thread runs A32.
    g_phase = "a32-suspend"; job.f = fArm; job.want = want;
    HANDLE h = CreateThread(0, 0, looper, &job, 0, &id);
    int inside = 0, tset = 0, apiBad = 0;
    for (int i = 0; i < 2000; i++) {
        Sleep(1);
        if (SuspendThread(h) == (DWORD)-1) { apiBad++; continue; }
        ctx.ContextFlags = CONTEXT_CONTROL | CONTEXT_INTEGER;
        if (GetThreadContext(h, &ctx)) {
            DWORD pc = ctx.Pc & ~1u;
            if (pc >= (DWORD)arm && pc < (DWORD)arm + sizeof kArmLoop) {
                inside++; if (ctx.Cpsr & 0x20) tset++;
                if (!SetThreadContext(h, &ctx)) apiBad++;
            }
        } else apiBad++;
        ResumeThread(h);
    }
    g_stop = 1;
    BOOL ended = WaitForSingleObject(h, 20000) == WAIT_OBJECT_0;
    SAY("[a32-suspend] sampled inside A32 %d times, T set %d, api errors %d, runs %ld, wrong %ld, ended=%d\r\n",
        inside, tset, apiBad, job.runs, job.bad, ended);
    BOOL suspOk = inside > 0 && !tset && !apiBad && !job.bad && ended;

    SAY("SUMMARY soak=PASS fault=%s suspend=%s\r\n", faultOk ? "PASS" : "FAIL", suspOk ? "PASS" : "FAIL");
    put(faultOk && suspOk ? "RESULT: PASS\r\n" : "RESULT: PARTIAL\r\n");
    ExitProcess(faultOk && suspOk ? 0 : 1);
}
