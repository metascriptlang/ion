#include "titleBarWindows.h"

#include <windows.h>
#include <stdio.h>
#include <stdlib.h>

HWND ionWinHwnd(int id);

static POINT s_kept;

static RECT outer(HWND h) { RECT r; GetWindowRect(h, &r); return r; }

static RECT client(HWND h) {
    RECT r;
    GetClientRect(h, &r);
    MapWindowPoints(h, NULL, (POINT *)&r, 2);
    return r;
}

static MONITORINFO monitorOf(HWND h) {
    MONITORINFO mi = { sizeof mi };
    GetMonitorInfoW(MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST), &mi);
    return mi;
}

int tbGap(int window, int side) {
    HWND h = ionWinHwnd(window);
    RECT o = outer(h), c = client(h);
    if (side == 0) return c.left - o.left;
    if (side == 1) return c.top - o.top;
    if (side == 2) return o.right - c.right;
    return o.bottom - c.bottom;
}

int tbClientWidth(int window) { RECT c = client(ionWinHwnd(window)); return c.right - c.left; }
int tbClientHeight(int window) { RECT c = client(ionWinHwnd(window)); return c.bottom - c.top; }
int tbX(int window) { return outer(ionWinHwnd(window)).left; }
int tbY(int window) { return outer(ionWinHwnd(window)).top; }
int tbDpi(int window) { return (int)GetDpiForWindow(ionWinHwnd(window)); }

static POINT screenPoint(HWND h, int x, int y) {
    int dpi = (int)GetDpiForWindow(h);
    POINT p = { MulDiv(x, dpi, 96), MulDiv(y, dpi, 96) };
    ClientToScreen(h, &p);
    return p;
}

int tbHit(int window, int x, int y) {
    HWND h = ionWinHwnd(window);
    POINT p = screenPoint(h, x, y);
    return (int)SendMessageW(h, WM_NCHITTEST, 0, MAKELPARAM(p.x, p.y));
}

int tbClientIsMonitor(int window) {
    HWND h = ionWinHwnd(window);
    RECT c = client(h);
    MONITORINFO mi = monitorOf(h);
    return EqualRect(&c, &mi.rcMonitor) ? 1 : 0;
}

int tbCoversTaskbar(int window) {
    HWND h = ionWinHwnd(window);
    RECT m = monitorOf(h).rcMonitor;
    POINT p = { (m.left + m.right) / 2, m.bottom - 4 };
    return GetAncestor(WindowFromPoint(p), GA_ROOT) == h ? 1 : 0;
}

int tbClientIsWorkArea(int window) {
    HWND h = ionWinHwnd(window);
    RECT c = client(h);
    MONITORINFO mi = monitorOf(h);
    return EqualRect(&c, &mi.rcWork) ? 1 : 0;
}

int tbWorkWidth(int window) {
    MONITORINFO mi = monitorOf(ionWinHwnd(window));
    return mi.rcWork.right - mi.rcWork.left;
}

static int s_held;

static void pressLeft(int down) {
    INPUT press = { INPUT_MOUSE };
    press.mi.dwFlags = down ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP;
    SendInput(1, &press, sizeof press);
    s_held = down;
}

static void releaseAtExit(void) { if (s_held) pressLeft(0); }

static void pointerTo(POINT p, int button) {
    INPUT in = { INPUT_MOUSE };
    in.mi.dx = MulDiv(p.x - GetSystemMetrics(SM_XVIRTUALSCREEN), 65536, GetSystemMetrics(SM_CXVIRTUALSCREEN)) + 32;
    in.mi.dy = MulDiv(p.y - GetSystemMetrics(SM_YVIRTUALSCREEN), 65536, GetSystemMetrics(SM_CYVIRTUALSCREEN)) + 32;
    in.mi.dwFlags = MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK;
    SendInput(1, &in, sizeof in);
    if (button != 0) pressLeft(button == 1);
}

void tbPointer(int window, int x, int y, int button) { pointerTo(screenPoint(ionWinHwnd(window), x, y), button); }

void tbPointerBy(int dx, int dy, int button) {
    POINT p;
    GetCursorPos(&p);
    p.x += dx;
    p.y += dy;
    pointerTo(p, button);
}

static void keys(const WORD *vk, int count) {
    INPUT in[8] = {0};
    for (int i = 0; i < count; i++) {
        in[i].type = in[2 * count - 1 - i].type = INPUT_KEYBOARD;
        in[i].ki.wVk = in[2 * count - 1 - i].ki.wVk = vk[i];
        in[2 * count - 1 - i].ki.dwFlags = KEYEVENTF_KEYUP;
    }
    SendInput((UINT)(2 * count), in, sizeof in[0]);
}

void tbSnapLeft(void) { WORD vk[] = { VK_LWIN, VK_LEFT }; keys(vk, 2); }
void tbEscape(void) { WORD vk[] = { VK_ESCAPE }; keys(vk, 1); }

int tbPointerBelowTop(int window) {
    POINT p;
    GetCursorPos(&p);
    return p.y - outer(ionWinHwnd(window)).top;
}

int tbForeground(int window) { return GetForegroundWindow() == ionWinHwnd(window) ? 1 : 0; }

int tbScreenshot(const char *path) {
    int w = GetSystemMetrics(SM_CXSCREEN), h = GetSystemMetrics(SM_CYSCREEN);
    HDC screen = GetDC(NULL), dc = CreateCompatibleDC(screen);
    BITMAPINFOHEADER bi = { sizeof bi, w, h, 1, 24, BI_RGB };
    void *bits = NULL;
    HBITMAP bmp = CreateDIBSection(dc, (BITMAPINFO *)&bi, DIB_RGB_COLORS, &bits, NULL, 0);
    HGDIOBJ old = SelectObject(dc, bmp);
    BitBlt(dc, 0, 0, w, h, screen, 0, 0, SRCCOPY | CAPTUREBLT);
    GdiFlush();
    DWORD size = (DWORD)((w * 3 + 3) / 4 * 4 * h);
    BITMAPFILEHEADER bf = { 0x4D42, sizeof bf + sizeof bi + size, 0, 0, sizeof bf + sizeof bi };
    FILE *f = fopen(path, "wb");
    int ok = f != NULL && fwrite(&bf, sizeof bf, 1, f) == 1 && fwrite(&bi, sizeof bi, 1, f) == 1 && fwrite(bits, size, 1, f) == 1;
    if (f != NULL) fclose(f);
    SelectObject(dc, old);
    DeleteObject(bmp);
    DeleteDC(dc);
    ReleaseDC(NULL, screen);
    return ok;
}

void tbKeepPointer(void) { GetCursorPos(&s_kept); atexit(releaseAtExit); }
void tbRestorePointer(void) { SetCursorPos(s_kept.x, s_kept.y); }
