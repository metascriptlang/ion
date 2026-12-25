#include "fullscreenProbe.h"

#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <stdio.h>

HWND ionWinHwnd(int id);

static MONITORINFO monitorOf(HWND h) {
    MONITORINFO mi = {sizeof mi};
    GetMonitorInfoW(MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST), &mi);
    return mi;
}

int fpCoversMonitor(int window) {
    HWND h = ionWinHwnd(window);
    RECT c, outer, m = monitorOf(h).rcMonitor;
    GetClientRect(h, &c);
    MapWindowPoints(h, NULL, (POINT *)&c, 2);
    GetWindowRect(h, &outer);
    POINT taskbar = {(m.left + m.right) / 2, m.bottom - 4};
    return EqualRect(&c, &m) && EqualRect(&outer, &m) && GetAncestor(WindowFromPoint(taskbar), GA_ROOT) == h;
}

const char *fpFrames(int window) {
    static char said[160];
    RECT c, m = monitorOf(ionWinHwnd(window)).rcMonitor;
    GetClientRect(ionWinHwnd(window), &c);
    snprintf(said, sizeof said, "content %ldx%ld, monitor %ldx%ld", c.right, c.bottom, m.right - m.left, m.bottom - m.top);
    return said;
}

int fpFramed(int window) {
    const LONG_PTR frame = WS_CAPTION | WS_THICKFRAME;
    return (GetWindowLongPtrW(ionWinHwnd(window), GWL_STYLE) & frame) == frame;
}

int fpMaximized(int window) {
    HWND h = ionWinHwnd(window);
    RECT c, work = monitorOf(h).rcWork;
    GetClientRect(h, &c);
    return IsZoomed(h) && c.right == work.right - work.left;
}

int fpVisible(int window) { return IsWindowVisible(ionWinHwnd(window)) != 0; }
int fpContentHasKeys(int window) { return GetFocus() == ionWinHwnd(window); }
int fpUserEnters(int window) { (void)window; return 0; }

int fpShellMoves(int window) {
    SetWindowPos(ionWinHwnd(window), NULL, 40, 30, 500, 300, SWP_NOZORDER | SWP_NOACTIVATE);
    return 1;
}
