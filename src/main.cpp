// Dream City. Screensaver: /s  /p <hwnd>  /c     Developer: /w [seed] [time]
//   /shot <seed> <time> <file.png> [w h] [warmup seconds]     /bench <seed> <time> <seconds> <log.txt>
#include "renderer.h"
#include <windowsx.h>
#include <shellapi.h>
#include <psapi.h>
#include <algorithm>
#include <cmath>
#include <cstdio>
#include <memory>
#include <random>
#include <stdexcept>

namespace {
enum class Mode { Saver, Preview, Window, Bench };
Mode g_mode;
bool g_quit = false, g_reload = false;
POINT g_mouse{}; bool g_haveMouse = false; ULONGLONG g_start;

double now() {
    static LARGE_INTEGER f = [] { LARGE_INTEGER x; QueryPerformanceFrequency(&x); return x; }();
    LARGE_INTEGER t; QueryPerformanceCounter(&t); return (double)t.QuadPart / f.QuadPart;
}

LRESULT CALLBACK proc(HWND h, UINT m, WPARAM w, LPARAM l) {
    switch (m) {
    case WM_DESTROY: g_quit = true; return 0;
    case WM_ERASEBKGND: { RECT r; GetClientRect(h, &r); FillRect((HDC)w, &r, (HBRUSH)GetStockObject(BLACK_BRUSH)); return 1; }
    case WM_KEYDOWN:
        if (g_mode == Mode::Window && w == VK_F5) { g_reload = true; return 0; }
        if (g_mode == Mode::Window && w != VK_ESCAPE) return 0;
        [[fallthrough]];
    case WM_SYSKEYDOWN: case WM_LBUTTONDOWN: case WM_RBUTTONDOWN: case WM_MBUTTONDOWN: case WM_XBUTTONDOWN: case WM_MOUSEWHEEL:
        if (g_mode == Mode::Saver || (m == WM_KEYDOWN && g_mode != Mode::Preview)) { g_quit = true; return 0; }
        break;
    case WM_MOUSEMOVE:
        if (g_mode == Mode::Saver) {
            POINT p; GetCursorPos(&p);
            // Windows sends a stray move on startup; then require a deliberate nudge
            if (!g_haveMouse || GetTickCount64() - g_start < 700) { g_mouse = p; g_haveMouse = true; }
            else if (std::abs(p.x - g_mouse.x) + std::abs(p.y - g_mouse.y) > 12) g_quit = true;
        }
        return 0;
    case WM_SETCURSOR:
        if (g_mode == Mode::Saver || g_mode == Mode::Bench) { SetCursor(nullptr); return TRUE; }
        break;
    case WM_ACTIVATEAPP:
        if (g_mode == Mode::Saver && !w && GetTickCount64() - g_start > 1500) g_quit = true;
        break;
    case WM_SYSCOMMAND:
        if (g_mode == Mode::Saver && ((w & 0xFFF0) == SC_SCREENSAVE || (w & 0xFFF0) == SC_CLOSE)) return 0;
        break;
    }
    return DefWindowProcW(h, m, w, l);
}

int run(Mode mode, HWND parent, uint32_t seed, double t0, double seconds, const wchar_t* logPath) {
    g_mode = mode; g_start = GetTickCount64(); g_haveMouse = GetCursorPos(&g_mouse) != 0;
    HINSTANCE inst = GetModuleHandleW(nullptr);
    WNDCLASSW wc{}; wc.lpfnWndProc = proc; wc.hInstance = inst; wc.lpszClassName = L"DreamCityWnd";
    wc.hbrBackground = (HBRUSH)GetStockObject(BLACK_BRUSH); wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    RegisterClassW(&wc);

    HWND hwnd; bool full = mode == Mode::Saver || mode == Mode::Bench;
    if (mode == Mode::Preview) {
        RECT r; if (!GetClientRect(parent, &r)) return 1;
        hwnd = CreateWindowExW(0, wc.lpszClassName, L"", WS_CHILD | WS_VISIBLE, 0, 0, r.right, r.bottom, parent, nullptr, inst, nullptr);
    } else if (full) {
        int vx = GetSystemMetrics(SM_XVIRTUALSCREEN), vy = GetSystemMetrics(SM_YVIRTUALSCREEN), vw = GetSystemMetrics(SM_CXVIRTUALSCREEN), vh = GetSystemMetrics(SM_CYVIRTUALSCREEN);
        int w = GetSystemMetrics(SM_CXSCREEN), h = GetSystemMetrics(SM_CYSCREEN);
        // black sheet over every other monitor, the city on the primary one
        if (vw != w || vh != h) CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, wc.lpszClassName, L"", WS_POPUP | WS_VISIBLE, vx, vy, vw, vh, nullptr, nullptr, inst, nullptr);
        hwnd = CreateWindowExW(WS_EX_TOPMOST, wc.lpszClassName, L"Dream City", WS_POPUP | WS_VISIBLE, 0, 0, w, h, nullptr, nullptr, inst, nullptr);
        SetForegroundWindow(hwnd); SetCursor(nullptr);
    } else {
        RECT r{0, 0, 1720, 720}; AdjustWindowRect(&r, WS_OVERLAPPEDWINDOW & ~(WS_THICKFRAME | WS_MAXIMIZEBOX), FALSE);
        hwnd = CreateWindowExW(0, wc.lpszClassName, L"Dream City", (WS_OVERLAPPEDWINDOW & ~(WS_THICKFRAME | WS_MAXIMIZEBOX)) | WS_VISIBLE, CW_USEDEFAULT, CW_USEDEFAULT, r.right - r.left, r.bottom - r.top, nullptr, nullptr, inst, nullptr);
    }
    if (!hwnd) return 1;

    Options o; o.liveShaders = mode == Mode::Window;
    wchar_t fq[16]; if (mode == Mode::Bench && GetEnvironmentVariableW(L"DREAM_Q", fq, 16)) { o.quality = _wtof(fq); o.autoQuality = false; }
    RECT rc; GetClientRect(hwnd, &rc);
    auto make = [&] { return std::make_unique<Renderer>(hwnd, rc.right, rc.bottom, seed, o); };
    auto r = make();
    int lost = 0; double t = t0, begin = now(), last = begin, title = 0; MSG msg;
    std::vector<float> times; double gpuMax = 0, qMin = 9, qMax = 0;
    while (!g_quit) {
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) { if (msg.message == WM_QUIT) g_quit = true; TranslateMessage(&msg); DispatchMessageW(&msg); }
        if (g_quit || (mode == Mode::Preview && !IsWindow(parent))) break;
        if (g_reload) { g_reload = false; std::string e; if (!r->reloadShaders(e)) { OutputDebugStringA(e.c_str()); SetWindowTextA(hwnd, e.substr(0, 200).c_str()); title = now() + 8; } }
        double n = now(), dt = n - last; last = n;
        if (mode == Mode::Bench && n - begin > 2) { times.push_back((float)(dt * 1000)); gpuMax = std::max(gpuMax, r->gpuMs()); qMin = std::min(qMin, r->quality()); qMax = std::max(qMax, r->quality()); }
        dt = std::clamp(dt, 0.001, 0.05); t += dt;
        double in = std::clamp((n - begin) / 3, 0.0, 1.0);
        bool ok = true;
        try { r->frame(t, dt, in * in * (3 - 2 * in)); ok = r->present(); } catch (const std::runtime_error&) { ok = false; }
        if (!ok) {                      // driver reset or similar: rebuild a few times, then bow out
            if (++lost > 3) return 1;
            r.reset(); Sleep(500); r = make();
        }
        if (mode == Mode::Window && n > title) { char b[160]; sprintf_s(b, "Dream City  seed %u  t %.0f  height %.0f m  gpu %.2f ms  q %.2f  %.1fM motes", seed, t, direct(seed, t).pos.y, r->gpuMs(), r->quality(), r->motes() / 1e6); SetWindowTextA(hwnd, b); title = n + 0.5; }
        if (mode == Mode::Bench && n - begin > seconds) break;
    }
    if (logPath && !times.empty()) {
        double sum = 0; for (float f : times) sum += f;
        std::sort(times.begin(), times.end());
        auto pc = [&](double p) { return times[(size_t)(p * (times.size() - 1))]; };
        PROCESS_MEMORY_COUNTERS pm{sizeof pm}; GetProcessMemoryInfo(GetCurrentProcess(), &pm, sizeof pm);
        FILE* f; if (!_wfopen_s(&f, logPath, L"w")) {
            fprintf(f, "%ldx%ld frames %zu  avg %.2f ms (%.1f fps)  p50 %.2f  p99 %.2f  max %.2f\ngpu now %.2f ms, peak avg %.2f ms  quality %.2f..%.2f  motes %.1fM  private %.0f MB\n",
                rc.right, rc.bottom, times.size(), sum / times.size(), 1000 * times.size() / sum, pc(.5), pc(.99), times.back(), r->gpuMs(), gpuMax, qMin, qMax, r->motes() / 1e6, pm.PagefileUsage / 1048576.0);
            fprintf(f, "stages: occluders %.2f  motes %.2f  rest %.2f ms\n", r->stageMs()[0], r->stageMs()[1], r->stageMs()[2]);
            fclose(f);
        }
    }
    return 0;
}

// /seq <seed> <time> <frames> <fps> <prefix>: consecutive small frames, for spotting pops
int sequence(wchar_t** a) {
    Options o; o.autoQuality = false; o.quality = 4;
    Renderer r(nullptr, 860, 360, (uint32_t)_wtoi(a[2]), o);
    double t = _wtof(a[3]), dt = 1 / _wtof(a[5]); int n = _wtoi(a[4]);
    for (int i = -20; i < n; i++) {
        r.frame(t + i * dt, dt, 1); r.sync();
        if (i >= 0) { wchar_t p[300]; swprintf_s(p, L"%s%04d.png", a[6], i); r.savePng(p); }
    }
    return 0;
}

// /clear <first seed> <seeds> <log.txt>: flies 20 minutes per seed and reports how near the camera gets to anything solid
int clearances(wchar_t** a) {
    FILE* f; if (_wfopen_s(&f, a[4], L"w")) return 1;
    Options o; o.autoQuality = false; o.quality = 0.01; double lowTime = 0, total = 0;
    for (int s = _wtoi(a[2]), n = s + _wtoi(a[3]); s < n; s++) {
        Renderer r(nullptr, 64, 27, (uint32_t)s, o); double best = 1e9, at = 0, was = 0; std::string lows;
        for (double t = 0; t < 1200; t += 0.5) {
            r.frame(t, 0.5, 1); double c = r.clearance(); if (c < best) { best = c; at = t; }
            double low = direct((uint32_t)s, t).low; lowTime += low > 0.95; total++;
            if (low > 0.95 && was <= 0.95) lows += " " + std::to_string((int)t);
            was = low;
        }
        fprintf(f, "seed %d  nearest %.1f m at t=%.1f  (height %.0f)  low from%s\n", s, best, at, direct((uint32_t)s, at).pos.y, lows.c_str());
    }
    fprintf(f, "time spent low %.1f%%\n", 100 * lowTime / total); fclose(f);
    return 0;
}

// /lows <seeds> <log.txt>: when each seed's low passes begin
int lowTimes(wchar_t** a) {
    FILE* f; if (_wfopen_s(&f, a[3], L"w")) return 1;
    for (int s = 1; s <= _wtoi(a[2]); s++) {
        double was = 0; fprintf(f, "%d", s);
        for (double t = 0; t < 3600; t++) { double low = direct((uint32_t)s, t).low; if (low > 0.95 && was <= 0.95) fprintf(f, " %.0f", t); was = low; }
        fprintf(f, "\n");
    }
    fclose(f); return 0;
}

// /look <landmark type, or 100 for a park> <which> <distance> <height> <out.png> [seed] [angle] [t]: finds a landmark by the flight path and photographs it
int lookAt(int argc, wchar_t** a) {
    int type = _wtoi(a[2]), which = _wtoi(a[3]); double dist = _wtof(a[4]), high = _wtof(a[5]), angle = argc > 8 ? _wtof(a[8]) : 0, t = argc > 9 ? _wtof(a[9]) : 60; uint32_t seed = argc > 7 ? (uint32_t)_wtoi(a[7]) : 1;
    Scene s = direct(seed, t); int x0 = (int)(s.pos.x / 96);
    for (int x = x0 + 4; x < x0 + 4000; x++) {
        double z, y; flightPath(seed, (x + 0.5) * 96, z, y);
        for (int zc = (int)(z / 96) - 5; zc <= (int)(z / 96) + 5; zc++) {
            double lo = 1e18, hi = -1e18; for (int i = 0; i <= 4; i++) { double q, h; flightPath(seed, (x + i * 0.25) * 96, q, h); lo = std::min(lo, q); hi = std::max(hi, q); }
            int is = megaAt(x, zc, seed, (float)std::max(0.0, std::max(lo - zc * 96 - 48, 48 - hi + zc * 96))); if (is < 0 && parkCell(x, zc, seed) && (x & 62) != 32) is = 100;      // 100 = a park
            if (is != type || which-- > 0) continue;
            double tx = (x + 0.5) * 96, tz = (zc + 0.5) * 96, ty = argc > 10 ? _wtof(a[10]) : high * 0.8;
            s.pos = {tx - dist * std::cos(angle), high, tz - dist * std::sin(angle)}; V3 f{tx - s.pos.x, ty - high, tz - s.pos.z}; double n = std::sqrt(f.x * f.x + f.y * f.y + f.z * f.z); f = {f.x / n, f.y / n, f.z / n};
            double h = std::hypot(f.x, f.z); s.fwd = f; s.right = {-f.z / h, 0, f.x / h}; s.up = {-f.y * f.x / h, h, -f.y * f.z / h}; s.swell = 0; s.low = high < 130;
            Options o; o.autoQuality = false; o.quality = 1.5; Renderer r(nullptr, 1720, 1080, seed, o); r.look = &s;
            for (int i = 20; i >= 0; i--) { r.frame(t - i / 60.0, 1 / 60.0, 1); r.sync(); }
            r.savePng(a[6]); return 0;
        }
    }
    return 2;
}

int shot(int argc, wchar_t** a) {
    uint32_t seed = (uint32_t)_wtoi(a[2]); double t = _wtof(a[3]);
    int w = argc > 6 ? _wtoi(a[5]) : 3440, h = argc > 6 ? _wtoi(a[6]) : 1440;
    double warm = argc > 7 ? _wtof(a[7]) : 2;
    Options o; o.autoQuality = false; o.debug = GetEnvironmentVariableW(L"DREAM_DEBUG", nullptr, 0) > 0;
    Renderer r(nullptr, w, h, seed, o);
    const double dt = 1 / 60.0; int n = std::max(1, (int)(warm / dt));
    for (int i = n; i >= 0; i--) { r.frame(t - i * dt, dt, 1); r.sync(); }
    r.savePng(a[4]);
    FILE* f; if (!_wfopen_s(&f, (std::wstring(a[4]) + L".txt").c_str(), L"w")) {
        Scene s = direct(seed, t);
        fprintf(f, "gpu %.2f ms  motes %.1fM  swell %.2f  low %.2f  y %.0f  blocks to river %d  next swells at", r.gpuMs(), r.motes() / 1e6, s.swell, s.low, s.pos.y, (32 - (int)(s.pos.x / 96)) & 63);
        for (int k = 0; k < 4; k++) fprintf(f, " %.0f", swellCentre(seed, k));
        fprintf(f, "\n%s", r.debugMessages().c_str()); fclose(f);
    }
    return 0;
}
}

int WINAPI wWinMain(HINSTANCE, HINSTANCE, PWSTR, int) {
    (void)CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    int argc; wchar_t** a = CommandLineToArgvW(GetCommandLineW(), &argc);
    std::wstring m = argc > 1 ? a[1] : L"/c";
    for (auto& c : m) c = (wchar_t)towlower(c);
    if (!m.empty() && m[0] == L'-') m[0] = L'/';
    uint32_t seed = std::random_device{}() & 0xFFFFFF;
    try {
        if (m == L"/shot" && argc > 4) return shot(argc, a);
        if (m == L"/look" && argc > 6) return lookAt(argc, a);
        if (m == L"/seq" && argc > 6) return sequence(a);
        if (m == L"/lows" && argc > 3) return lowTimes(a);
        if (m == L"/clear" && argc > 4) return clearances(a);
        if (m == L"/bench" && argc > 5) return run(Mode::Bench, nullptr, (uint32_t)_wtoi(a[2]), _wtof(a[3]), _wtof(a[4]), a[5]);
        if (m == L"/w") return run(Mode::Window, nullptr, argc > 2 ? (uint32_t)_wtoi(a[2]) : seed, argc > 3 ? _wtof(a[3]) : 0, 0, nullptr);
        if (m.starts_with(L"/p")) {     // "/p 1234" or "/p:1234"
            const wchar_t* h = m.size() > 3 ? a[1] + 3 : argc > 2 ? a[2] : L"0";
            return run(Mode::Preview, (HWND)(UINT_PTR)_wcstoui64(h, nullptr, 10), seed, 20, 0, nullptr);
        }
        if (m.starts_with(L"/s")) {
            HANDLE mx = CreateMutexW(nullptr, FALSE, L"DreamCitySaver");
            if (mx && GetLastError() == ERROR_ALREADY_EXISTS) return 0;
            return run(Mode::Saver, nullptr, seed, 0, 0, nullptr);
        }
    } catch (const std::exception& e) {
        // never leave a dialog behind a locked screen; only developer modes report
        if (m == L"/w") MessageBoxA(nullptr, e.what(), "Dream City", MB_ICONERROR);
        else if (m == L"/shot") { FILE* f; if (!_wfopen_s(&f, (std::wstring(a[4]) + L".txt").c_str(), L"w")) { fputs(e.what(), f); fclose(f); } }
        return 1;
    }
    HWND owner = m.size() > 3 && m.starts_with(L"/c:") ? (HWND)(UINT_PTR)_wcstoui64(a[1] + 3, nullptr, 10) : nullptr;
    MessageBoxW(owner, L"Dream City\n\nAn endless city made of light. Every run is different.\nThere is nothing to set up.", L"Dream City", MB_OK);
    return 0;
}
