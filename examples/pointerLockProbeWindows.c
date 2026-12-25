#include "pointerLockProbe.h"

#include <windows.h>

HWND ionWinHwnd(int id);

static POINT s_kept;
static int s_down;

static void press(int down) {
    INPUT in = { INPUT_MOUSE };
    in.mi.dwFlags = down ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP;
    SendInput(1, &in, sizeof in);
    s_down = down;
}

static void putBack(void) {
    if (s_down) press(0);
    ClipCursor(NULL);
    SetCursorPos(s_kept.x, s_kept.y);
}

int ppReady(int window) {
    (void)window;
    GetCursorPos(&s_kept);
    return atexit(putBack) == 0;
}

int ppCursorX(void) { POINT p; GetCursorPos(&p); return p.x; }
int ppCursorY(void) { POINT p; GetCursorPos(&p); return p.y; }

int ppCursorHidden(void) {
    CURSORINFO info = { sizeof info };
    return GetCursorInfo(&info) ? info.hCursor == NULL : -1;
}

void ppPlace(int window, int x, int y) {
    POINT p = { x, y };
    ClientToScreen(ionWinHwnd(window), &p);
    SetCursorPos(p.x, p.y);
}

void ppMoveBy(int window, int dx, int dy) {
    (void)window;
    INPUT in = { INPUT_MOUSE };
    in.mi.dx = dx;
    in.mi.dy = dy;
    in.mi.dwFlags = MOUSEEVENTF_MOVE;
    SendInput(1, &in, sizeof in);
}

int ppCounted(int step) { return step; }

void ppPrimary(int window, int down) { (void)window; press(down); }

void ppWheelUp(int window) {
    (void)window;
    INPUT in = { INPUT_MOUSE };
    in.mi.mouseData = WHEEL_DELTA;
    in.mi.dwFlags = MOUSEEVENTF_WHEEL;
    SendInput(1, &in, sizeof in);
}
