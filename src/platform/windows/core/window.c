#include "../state.h"
#include "../utf8.h"
#include "../internal.h"
#include "../../bridge.h"
#include "../../common/protoReg.h"
#include "../../common/frameClock.h"
#include "../../common/windowRegistry.h"
#include "../../common/windowEvents.h"
#include "../../common/windowFrame.h"

#include <dwmapi.h>
#include <limits.h>
#include <shellapi.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <windowsx.h>

#ifndef DWMWA_USE_IMMERSIVE_DARK_MODE
#define DWMWA_USE_IMMERSIVE_DARK_MODE 20
#endif

static const wchar_t kIonClassName[] = L"IonMainWindow";
static const char kMainLabel[] = "main";
static int s_classRegistered = 0;
#define ION_MODAL_TIMER 1
static HWINEVENTHOOK s_cloakHook = NULL;

IonWinWindow *ionWinWindow(IonWindowId id) {
    IonWindowSlot *slot = ion_registry_get(id);
    IonWinWindow *w = slot ? (IonWinWindow *)slot->platformState : NULL;
    return w != NULL && w->hwnd != NULL ? w : NULL;
}

static IonWinWindow *windowOfHwnd(HWND hwnd) {
    for (IonWindowId id = ion_registry_next(ION_WINDOW_INVALID); id != ION_WINDOW_INVALID; id = ion_registry_next(id)) {
        IonWinWindow *w = ionWinWindow(id);
        if (w != NULL && w->hwnd == hwnd) return w;
    }
    return NULL;
}

static IonWinWindow *windowOfProc(HWND hwnd) {
    return (IonWinWindow *)GetWindowLongPtrW(hwnd, GWLP_USERDATA);
}

static void refreshMainWindow(void) {
    IonWinWindow *pick = ionWinWindow(ion_registry_find(kMainLabel));
    for (IonWindowId id = ion_registry_next(ION_WINDOW_INVALID); pick == NULL && id != ION_WINDOW_INVALID;
         id = ion_registry_next(id))
        pick = ionWinWindow(id);
    HWND main = pick ? pick->hwnd : NULL;
    if (main == s_mainHwnd) return;
    s_mainHwnd = main;
    ionTrayRehost(main);
    ionNotifyRehost();
}

void ionWinReleaseDestroyed(IonWindowId id) {
    IonWindowSlot *slot = ion_registry_get(id);
    IonWinWindow *w = slot ? (IonWinWindow *)slot->platformState : NULL;
    if (w == NULL || w->hwnd != NULL) return;
    free(w);
    ion_registry_free(id);
}

static DWORD frameStyle(int decorated, int resizable) {
    DWORD style = decorated ? WS_OVERLAPPEDWINDOW : WS_POPUP;
    if (!resizable) style &= ~(DWORD)(WS_THICKFRAME | WS_MAXIMIZEBOX);
    return style;
}

// Outer size of a window whose client area is cw x ch device-independent
// pixels at `dpi`. winit window_state.rs:507-511 (AdjustWindowRectExForDpi on
// the window's style, exstyle and DPI). No AdjustWindowRectEx fallback: this
// file already needs GetDpiForSystem/GetDpiForWindow, which arrive in the
// same Windows 10 1607 as AdjustWindowRectExForDpi.
static void clientToOuter(DWORD style, DWORD exStyle, UINT dpi, int cw, int ch, int *ow, int *oh) {
    RECT r = {0, 0, MulDiv(cw, (int)dpi, 96), MulDiv(ch, (int)dpi, 96)};
    AdjustWindowRectExForDpi(&r, style, FALSE, exStyle, dpi);
    *ow = r.right - r.left;
    *oh = r.bottom - r.top;
}

static DWORD windowedStyle(const IonWinWindow *w) {
    return w->fullscreen ? w->windowedStyle : (DWORD)GetWindowLongPtrW(w->hwnd, GWL_STYLE);
}

static int overlaid(const IonWinWindow *w, DWORD style) {
    return w->titleBarOverlay && (style & WS_CAPTION) == WS_CAPTION;
}

// gpui window.rs WindowBorderOffset: Windows 11 draws the window's border along its top edge too and
// says how thick it is; Windows 10 has no such attribute and no such line.
static int topBorder(HWND hwnd) {
    const DWORD visibleFrameBorderThickness = 37;
    UINT thickness = 0;
    return SUCCEEDED(DwmGetWindowAttribute(hwnd, visibleFrameBorderThickness, &thickness, sizeof thickness)) ? (int)thickness : 0;
}

// Grows a client rectangle in screen pixels to the window around it.
static void addFrame(const IonWinWindow *w, HWND hwnd, DWORD style, RECT *r) {
    LONG top = r->top;
    AdjustWindowRectExForDpi(r, style, FALSE, (DWORD)GetWindowLongPtrW(hwnd, GWL_EXSTYLE), GetDpiForWindow(hwnd));
    if (overlaid(w, style)) r->top = top - topBorder(hwnd);
}

static SIZE outerSize(const IonWinWindow *w, HWND hwnd, int cw, int ch) {
    UINT dpi = GetDpiForWindow(hwnd);
    RECT r = {0, 0, MulDiv(cw > 0 ? cw : 1, (int)dpi, 96), MulDiv(ch > 0 ? ch : 1, (int)dpi, 96)};
    addFrame(w, hwnd, windowedStyle(w), &r);
    return (SIZE){r.right - r.left, r.bottom - r.top};
}

static void setClientSize(IonWinWindow *w, HWND hwnd, int cw, int ch) {
    if (w->fullscreen) {
        SIZE size = outerSize(w, hwnd, cw, ch);
        RECT *r = &w->windowed.rcNormalPosition;
        SetRect(r, r->left, r->top, r->left + size.cx, r->top + size.cy);
        w->windowed.showCmd = SW_SHOWNORMAL;
        return;
    }
    if (IsZoomed(hwnd) || IsIconic(hwnd)) ShowWindow(hwnd, SW_RESTORE);
    SIZE outer = outerSize(w, hwnd, cw, ch);
    SetWindowPos(hwnd, NULL, 0, 0, outer.cx, outer.cy, SWP_NOMOVE | SWP_NOZORDER | SWP_NOACTIVATE);
}

// rcNormalPosition is in workspace coordinates (MSDN WINDOWPLACEMENT): offset from the work area of
// its monitor, so a taskbar on the top or left shifts it against screen coordinates.
static POINT workspaceOffset(const RECT *r) {
    MONITORINFO mi = {sizeof mi};
    if (!GetMonitorInfoW(MonitorFromRect(r, MONITOR_DEFAULTTONEAREST), &mi)) return (POINT){0, 0};
    return (POINT){mi.rcWork.left - mi.rcMonitor.left, mi.rcWork.top - mi.rcMonitor.top};
}

static void setFrameStyle(HWND hwnd, DWORD style) {
    const DWORD frame = WS_OVERLAPPEDWINDOW | WS_POPUP;
    DWORD now = (DWORD)GetWindowLongPtrW(hwnd, GWL_STYLE);
    SetWindowLongPtrW(hwnd, GWL_STYLE, (LONG_PTR)((now & ~frame) | (style & frame)));
}

// The shell lowers the taskbar under a window that covers its monitor.
static void fillMonitor(HWND hwnd) {
    MONITORINFO mi = {sizeof mi};
    if (!GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &mi)) return;
    const RECT *r = &mi.rcMonitor;
    SetWindowPos(hwnd, NULL, r->left, r->top, r->right - r->left, r->bottom - r->top,
                 SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

// winit event_loop.rs WM_WINDOWPOSCHANGING: whoever moves or sizes a full-screen window (Win+Shift+Arrow, a
// new scale), it covers the monitor it lands on.
static void keepOnMonitor(HWND hwnd, WINDOWPOS *pos) {
    const UINT still = SWP_NOMOVE | SWP_NOSIZE;
    RECT r;
    MONITORINFO mi = {sizeof mi};
    if ((pos->flags & still) == still || !GetWindowRect(hwnd, &r)) return;
    int x = pos->flags & SWP_NOMOVE ? r.left : pos->x, y = pos->flags & SWP_NOMOVE ? r.top : pos->y;
    int cx = pos->flags & SWP_NOSIZE ? r.right - r.left : pos->cx, cy = pos->flags & SWP_NOSIZE ? r.bottom - r.top : pos->cy;
    SetRect(&r, x, y, x + cx, y + cy);
    if (!GetMonitorInfoW(MonitorFromRect(&r, MONITOR_DEFAULTTONULL), &mi)) return;
    pos->x = mi.rcMonitor.left;
    pos->y = mi.rcMonitor.top;
    pos->cx = mi.rcMonitor.right - mi.rcMonitor.left;
    pos->cy = mi.rcMonitor.bottom - mi.rcMonitor.top;
    pos->flags &= ~still;
}

// tao window.rs set_fullscreen, Borderless.
static void enterFullscreen(IonWinWindow *w) {
    HWND h = w->hwnd;
    if (IsIconic(h)) ShowWindow(h, SW_RESTORE);
    w->windowed.length = sizeof w->windowed;
    if (!GetWindowPlacement(h, &w->windowed)) return;
    if (w->showMaximized) w->windowed.showCmd = SW_SHOWMAXIMIZED;
    w->showMaximized = 0;
    w->windowedStyle = windowedStyle(w);
    w->fullscreen = 1;
    setFrameStyle(h, WS_POPUP);
    fillMonitor(h);
}

static void leaveFullscreen(IonWinWindow *w) {
    HWND h = w->hwnd;
    WINDOWPLACEMENT back = w->windowed;
    w->fullscreen = 0;
    if (!IsWindowVisible(h)) {
        w->showMaximized = back.showCmd == SW_SHOWMAXIMIZED;
        back.showCmd = SW_HIDE;
    }
    setFrameStyle(h, w->windowedStyle);
    SetWindowPlacement(h, &back);
    SetWindowPos(h, NULL, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED);
}

// tao event_loop.rs WM_NCCALCSIZE: a pixel left on the edge of an auto-hidden taskbar lets it open.
static void leaveAutoHiddenTaskbar(HWND hwnd, RECT *r) {
    MONITORINFO mi = {sizeof mi};
    if (!GetMonitorInfoW(MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST), &mi)) return;
    for (UINT edge = ABE_LEFT; edge <= ABE_BOTTOM; edge++) {
        APPBARDATA bar = {sizeof bar};
        bar.uEdge = edge;
        bar.rc = mi.rcMonitor;
        if (SHAppBarMessage(ABM_GETAUTOHIDEBAREX, &bar) == 0) continue;
        if (edge == ABE_LEFT) r->left += 1;
        if (edge == ABE_TOP) r->top += 1;
        if (edge == ABE_RIGHT) r->right -= 1;
        if (edge == ABE_BOTTOM) r->bottom -= 1;
    }
}

// gpui events.rs handle_calc_client_size: the frame keeps its sides and bottom, so Windows still
// resizes, snaps and shadows the window, and the content takes the caption. A maximized window
// overhangs its monitor by the frame on every side.
static LRESULT overlayClientRect(IonWinWindow *w, WPARAM wParam, LPARAM lParam) {
    RECT *r = wParam ? &((NCCALCSIZE_PARAMS *)lParam)->rgrc[0] : (RECT *)lParam;
    RECT outer = *r;
    LRESULT result = DefWindowProcW(w->hwnd, WM_NCCALCSIZE, wParam, lParam);
    if (!IsZoomed(w->hwnd)) {
        r->top = outer.top + topBorder(w->hwnd);
        return result;
    }
    r->top = outer.top + (r->left - outer.left);
    leaveAutoHiddenTaskbar(w->hwnd, r);
    return result;
}

// DefWindowProc answers the frame that is left; the top resize edge and the app's maximize button lie
// over the content. HTMAXBUTTON is what makes Windows 11 open its snap layouts.
static LRESULT overlayHit(IonWinWindow *w, WPARAM wParam, LPARAM lParam) {
    HWND hwnd = w->hwnd;
    LRESULT hit = DefWindowProcW(hwnd, WM_NCHITTEST, wParam, lParam);
    if (hit != HTCLIENT || !w->resizable) return hit;
    POINT pt = {GET_X_LPARAM(lParam), GET_Y_LPARAM(lParam)};
    ScreenToClient(hwnd, &pt);
    int dpi = (int)GetDpiForWindow(hwnd);
    int edge = GetSystemMetricsForDpi(SM_CYSIZEFRAME, dpi) + GetSystemMetricsForDpi(SM_CXPADDEDBORDER, dpi);
    if (!IsZoomed(hwnd) && pt.y < edge) return HTTOP;
    POINT logical = {MulDiv(pt.x, 96, dpi), MulDiv(pt.y, 96, dpi)};
    return PtInRect(&w->maxButton, logical) ? HTMAXBUTTON : HTCLIENT;
}

static BOOL systemAppsDark(void) {
    DWORD light = 1, size = sizeof light;
    LSTATUS rc = RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                              L"AppsUseLightTheme", RRF_RT_REG_DWORD, NULL, &light, &size);
    return rc == ERROR_SUCCESS && light == 0;
}

static void applySystemTheme(HWND hwnd) {
    BOOL dark = systemAppsDark();
    HRESULT hr = DwmSetWindowAttribute(hwnd, DWMWA_USE_IMMERSIVE_DARK_MODE, &dark, sizeof dark);
    if (FAILED(hr)) fprintf(stderr, "[ion] dark title bar: DwmSetWindowAttribute failed (0x%08lx)\n", (unsigned long)hr);
}

static void reportFrameWindow(IonWinWindow *w) {
    ion_frame_window_state(w->id, w->active, !w->minimized && !w->cloaked);
}

static void CALLBACK onCloak(HWINEVENTHOOK hook, DWORD event, HWND hwnd, LONG idObject,
                             LONG idChild, DWORD thread, DWORD time) {
    (void)hook; (void)idChild; (void)thread; (void)time;
    if (idObject != OBJID_WINDOW) return;
    IonWinWindow *w = windowOfHwnd(hwnd);
    if (w == NULL) return;
    w->cloaked = event == EVENT_OBJECT_CLOAKED;
    reportFrameWindow(w);
}

static void installCloakHook(void) {
    if (s_cloakHook != NULL) return;
    s_cloakHook = SetWinEventHook(EVENT_OBJECT_CLOAKED, EVENT_OBJECT_UNCLOAKED, NULL, onCloak,
                                  GetCurrentProcessId(), 0, WINEVENT_OUTOFCONTEXT);
    if (s_cloakHook == NULL) fprintf(stderr, "[ion] cloak hook failed (%lu)\n", GetLastError());
}

static void destroyed(IonWinWindow *w) {
    HWND hwnd = w->hwnd;
    ionWindowUnlockPointer(w->id);
    ionWebView2RevokeDrop(hwnd);
    if (w->automationDisconnect != NULL) w->automationDisconnect(hwnd);
    ionWebView2DetachAutomation(hwnd, &w->uia);
    ionWebView2CloseWindow(w->id);
    ionCompDetach(w);
    ion_frame_window_close(w->id);
    ion_registry_get(w->id)->closed = 1;
    ion_wevt_push(w->id, ION_EVT_DESTROYED);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
    w->hwnd = NULL;
    refreshMainWindow();
    if (ionWindowCount() == 0 && s_cloakHook != NULL) {
        UnhookWinEvent(s_cloakHook);
        s_cloakHook = NULL;
    }
}

static int edgesOfSizing(int side) {
    switch (side) {
        case WMSZ_LEFT:        return ION_EDGE_LEFT;
        case WMSZ_RIGHT:       return ION_EDGE_RIGHT;
        case WMSZ_TOP:         return ION_EDGE_TOP;
        case WMSZ_BOTTOM:      return ION_EDGE_BOTTOM;
        case WMSZ_TOPLEFT:     return ION_EDGE_TOP | ION_EDGE_LEFT;
        case WMSZ_TOPRIGHT:    return ION_EDGE_TOP | ION_EDGE_RIGHT;
        case WMSZ_BOTTOMLEFT:  return ION_EDGE_BOTTOM | ION_EDGE_LEFT;
        case WMSZ_BOTTOMRIGHT: return ION_EDGE_BOTTOM | ION_EDGE_RIGHT;
        default:               return 0;
    }
}

static void decorationSize(const IonWinWindow *w, int *dw, int *dh) {
    RECT r = {0, 0, 0, 0};
    addFrame(w, w->hwnd, windowedStyle(w), &r);
    *dw = r.right - r.left;
    *dh = r.bottom - r.top;
}

// winit event_loop.rs WM_SIZING, with a base the cells start from.
static void snapSizing(IonWinWindow *w, int side, RECT *r) {
    int dw, dh;
    decorationSize(w, &dw, &dh);
    IonBox box = {r->left, r->top, r->right - r->left, r->bottom - r->top};
    ion_sizing_snap(&box, edgesOfSizing(side), dw, dh, w->cellW, w->cellH, w->baseW, w->baseH);
    *r = (RECT){box.x, box.y, box.x + box.width, box.y + box.height};
}

// tao event_loop.rs WM_ERASEBKGND: the fill lands on the DWM redirection surface, which shows
// wherever the composition tree has no content yet.
static void paintBackground(IonWinWindow *w, HDC dc) {
    RECT rc;
    if (!GetClientRect(w->hwnd, &rc)) return;
    HBRUSH brush = CreateSolidBrush(RGB((w->background >> 16) & 0xff, (w->background >> 8) & 0xff, w->background & 0xff));
    FillRect(dc, &rc, brush);
    DeleteObject(brush);
}

// Matches lifecycle.c's secondary→primary deep-link forward marker. Kept
// as a file-local constant; if more COPYDATA channels appear we'll lift
// this to internal.h.
#define ION_COPYDATA_DEEPLINK  0x494f4e44  /* 'IOND' */

// Window proc:
//   input messages       → input/input.c (surfaces, webview forwarding, IME)
//   WM_SIZE / DPI / MOVE → composition tree + webview bounds
//   WM_ION_TRAY_CB       → tray icon callback (Shell_NotifyIcon → tray.c)
//   WM_ION_NOTIFY_CB     → notification balloon callback (→ notify.c)
//   WM_CLOSE/WM_DESTROY  → tear down this window's WebView2 and compositor
//
// Tray + notify route their Shell_NotifyIcon callbacks here because
// HWND_MESSAGE windows don't reliably receive them on Win10/11.
static LRESULT CALLBACK ionWndProc(HWND hwnd, UINT msg, WPARAM wParam, LPARAM lParam) {
    LRESULT handled;
    IonWinWindow *w = windowOfProc(hwnd);
    if (w != NULL && ionWinHandleInput(w, msg, wParam, lParam, &handled)) return handled;
    switch (msg) {
        case WM_ION_TRAY_CB:
            // wParam = uID (1 = tray), lParam = mouse msg (e.g., WM_LBUTTONUP).
            ionTrayHandleCallback((UINT)lParam);
            return 0;
        case WM_ION_NOTIFY_CB:
            // wParam = uID (2 = notify), lParam = NIN_* balloon event code.
            ionNotifyHandleCallback((UINT)lParam);
            return 0;
        case WM_HOTKEY: {
            // wParam = hotkey id (from ionRegisterHotkey), lParam packs
            // modifiers+vk (we don't need either — id is enough).
            char buf[16];
            snprintf(buf, sizeof(buf), "%u", (unsigned)wParam);
            ionEnqueueMessage("hotkey", buf);
            return 0;
        }
        case WM_ACTIVATEAPP: {
            // Every top-level window of the thread gets this when the app gains or loses the
            // foreground; one message per change.
            static int s_appActive = -1;
            int active = wParam ? 1 : 0;
            if (active != s_appActive) {
                s_appActive = active;
                ionEnqueueMessage(active ? "app.active" : "app.inactive", "");
            }
            return DefWindowProcW(hwnd, msg, wParam, lParam);
        }
        case WM_COPYDATA: {
            // Secondary ion instance forwarding a deep link URL — see
            // lifecycle.c forwardToPrimaryAndExit. Payload is UTF-8 string,
            // NUL-terminated. Enqueue as "deeplink" IPC + raise window.
            COPYDATASTRUCT *cds = (COPYDATASTRUCT *)lParam;
            if (cds != NULL && cds->dwData == ION_COPYDATA_DEEPLINK && cds->lpData != NULL) {
                ionEnqueueMessage("deeplink", (const char *)cds->lpData);
                ShowWindow(s_mainHwnd, SW_SHOWNORMAL);
                SetForegroundWindow(s_mainHwnd);
            }
            return TRUE;
        }
        default:
            break;
    }
    if (w == NULL) return DefWindowProcW(hwnd, msg, wParam, lParam);
    switch (msg) {
        case WM_NCCALCSIZE:
        case WM_NCHITTEST:
            if (!overlaid(w, (DWORD)GetWindowLongPtrW(hwnd, GWL_STYLE))) return DefWindowProcW(hwnd, msg, wParam, lParam);
            return msg == WM_NCCALCSIZE ? overlayClientRect(w, wParam, lParam) : overlayHit(w, wParam, lParam);
        case WM_ACTIVATE:
            w->active = LOWORD(wParam) != WA_INACTIVE;
            if (!w->active) ionWindowUnlockPointer(w->id);
            if (w->active != w->focused) {
                w->focused = w->active;
                ion_wevt_push(w->id, w->focused ? ION_EVT_FOCUSED : ION_EVT_BLURRED);
            }
            reportFrameWindow(w);
            return DefWindowProcW(hwnd, msg, wParam, lParam);
        case WM_WINDOWPOSCHANGING:
            if (w->fullscreen) keepOnMonitor(hwnd, (WINDOWPOS *)lParam);
            return DefWindowProcW(hwnd, msg, wParam, lParam);
        case WM_DISPLAYCHANGE:
            if (w->fullscreen) fillMonitor(hwnd);
            return DefWindowProcW(hwnd, msg, wParam, lParam);
        case WM_SIZE:
            w->minimized = wParam == SIZE_MINIMIZED;
            reportFrameWindow(w);
            if (w->minimized) return 0;
            if (w->pointerLocked) ionWinHoldPointer(w);
            ionWinPushResize(w);
            ion_wevt_push(w->id, ION_EVT_RESIZED);
            return 0;
        case WM_SIZING:
            if (w->cellW > 0 || w->cellH > 0) snapSizing(w, (int)wParam, (RECT *)lParam);
            return TRUE;
        case WM_ERASEBKGND:
            if (w->background < 0) return DefWindowProcW(hwnd, msg, wParam, lParam);
            paintBackground(w, (HDC)wParam);
            return 1;
        case WM_DPICHANGED: {
            const RECT *r = (const RECT *)lParam;
            RECT before, after;
            GetClientRect(hwnd, &before);
            SetWindowPos(hwnd, NULL, r->left, r->top, r->right - r->left, r->bottom - r->top,
                         SWP_NOZORDER | SWP_NOACTIVATE);
            GetClientRect(hwnd, &after);
            if (EqualRect(&before, &after)) ionWinPushResize(w);
            return 0;
        }
        case WM_ENTERSIZEMOVE:
        case WM_ENTERMENULOOP:
            SetTimer(hwnd, ION_MODAL_TIMER, USER_TIMER_MINIMUM, NULL);
            return DefWindowProcW(hwnd, msg, wParam, lParam);
        case WM_EXITSIZEMOVE:
        case WM_EXITMENULOOP:
            KillTimer(hwnd, ION_MODAL_TIMER);
            return DefWindowProcW(hwnd, msg, wParam, lParam);
        case WM_TIMER:
            if (wParam != ION_MODAL_TIMER) return DefWindowProcW(hwnd, msg, wParam, lParam);
            ionModalPump();
            return 0;
        case WM_MOVE:
            ionWebView2ParentMoved(w->id);
            if (w->pointerLocked) ionWinHoldPointer(w);
            if (!IsIconic(hwnd)) ion_wevt_push(w->id, ION_EVT_MOVED);
            return 0;
        case WM_SETTINGCHANGE:
            if (lParam != 0 && lstrcmpW((LPCWSTR)lParam, L"ImmersiveColorSet") == 0) applySystemTheme(hwnd);
            return DefWindowProcW(hwnd, msg, wParam, lParam);
        case WM_GETOBJECT: {
            long long answer = 0;
            if (w->automationGetObject != NULL &&
                w->automationGetObject(hwnd, (unsigned long long)wParam, (long long)lParam, &answer))
                return (LRESULT)answer;
            if (ionWebView2HostAutomation(hwnd, &w->uia, wParam, lParam, &handled)) return handled;
            return DefWindowProcW(hwnd, msg, wParam, lParam);
        }
        case WM_CLOSE:
            // The app closes the window (ionCloseWindow) unless it prevents the close.
            ion_wevt_push(w->id, ION_EVT_CLOSE_REQUESTED);
            return 0;
        case WM_DESTROY:
            destroyed(w);
            return 0;
        default:
            return DefWindowProcW(hwnd, msg, wParam, lParam);
    }
}

static int ensureWindowClass(void) {
    if (s_classRegistered) return 1;
    if (s_hInstance == NULL) return 0;

    WNDCLASSEXW wc = {0};
    wc.cbSize        = sizeof(WNDCLASSEXW);
    wc.style         = CS_HREDRAW | CS_VREDRAW;
    wc.lpfnWndProc   = ionWndProc;
    wc.hInstance     = s_hInstance;
    wc.hCursor       = LoadCursorW(NULL, IDC_ARROW);
    wc.hbrBackground = (HBRUSH)(COLOR_WINDOW + 1);
    wc.lpszClassName = kIonClassName;

    if (RegisterClassExW(&wc) == 0) return 0;
    s_classRegistered = 1;
    return 1;
}

static IonWinWindow *allocWindow(const char *label) {
    ionWinReleaseDestroyed(ion_registry_find(label));
    IonWindowId id = ion_registry_alloc(label);
    if (id == ION_WINDOW_INVALID) {
        fprintf(stderr, "[ion] ionCreateWindow '%s': label empty, taken or too long, or %d windows open\n",
                label ? label : "", ION_MAX_WINDOWS);
        return NULL;
    }
    IonWinWindow *w = (IonWinWindow *)calloc(1, sizeof *w);
    if (w == NULL) {
        ion_registry_free(id);
        return NULL;
    }
    w->id = id;
    w->active = 1;
    w->cursor = ION_CURSOR_ARROW;
    w->background = -1;
    ion_registry_get(id)->platformState = w;
    return w;
}

static void freeWindow(IonWinWindow *w) {
    ion_registry_free(w->id);
    free(w);
}

IonWindowId ionCreateWindow(const char *label, const char *title, int width, int height, int flags) {
    if (!ensureWindowClass()) return ION_WINDOW_INVALID;
    IonWinWindow *w = allocWindow(label);
    if (w == NULL) return ION_WINDOW_INVALID;

    DWORD style = frameStyle((flags & ION_WIN_DECORATIONS) != 0, (flags & ION_WIN_RESIZABLE) != 0);
    DWORD exStyle = (flags & ION_WIN_ALWAYS_ON_TOP) ? WS_EX_TOPMOST : 0;
    w->resizable = (flags & ION_WIN_RESIZABLE) != 0;
    w->titleBarOverlay = (flags & ION_WIN_TITLEBAR_OVERLAY) != 0;
    int ow, oh;
    clientToOuter(style, exStyle, GetDpiForSystem(),
                  width > 0 ? width : 1280, height > 0 ? height : 720, &ow, &oh);

    wchar_t *wtitle = ionUtf8ToWide(title && title[0] ? title : "ion");
    if (wtitle == NULL) { freeWindow(w); return ION_WINDOW_INVALID; }
    HWND hwnd = CreateWindowExW(exStyle, kIonClassName, wtitle, style,
                                CW_USEDEFAULT, CW_USEDEFAULT, ow, oh, NULL, NULL, s_hInstance, NULL);
    free(wtitle);
    if (hwnd == NULL) { freeWindow(w); return ION_WINDOW_INVALID; }
    applySystemTheme(hwnd);

    w->hwnd = hwnd;
    if (!ionCompAttach(w)) {
        w->hwnd = NULL;
        DestroyWindow(hwnd);
        freeWindow(w);
        return ION_WINDOW_INVALID;
    }
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, (LONG_PTR)w);
    // The window's own DPI is known only now (a secondary monitor may differ
    // from the system DPI): size the client area again with it.
    if (w->titleBarOverlay) SetWindowPos(hwnd, NULL, 0, 0, 0, 0, SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    setClientSize(w, hwnd, width > 0 ? width : 1280, height > 0 ? height : 720);
    ion_frame_window_open(w->id);
    ionWebView2RegisterDrop(hwnd);
    installCloakHook();
    refreshMainWindow();
    if (flags & ION_WIN_VISIBLE) {
        ShowWindow(hwnd, SW_SHOW);
        UpdateWindow(hwnd);
    }
    ionWinPushResize(w);

    if (s_coldStartUrl[0] != '\0') {
        ionEnqueueMessage("deeplink", s_coldStartUrl);
        s_coldStartUrl[0] = '\0';
    }
    return w->id;
}

void ionCloseWindow(IonWindowId id) {
    HWND hwnd = ionWinHwnd(id);
    if (hwnd != NULL) DestroyWindow(hwnd);
}

HWND ionGetMainHwnd(void) {
    return s_mainHwnd;
}

// ---- Bundle resource path -------------------------------------------------
//
// On macOS this returns Contents/Resources/ inside the .app bundle, or "" in
// dev mode. Windows has no bundle concept — convention is to look in a
// `resources/` subfolder next to the .exe.

msString ionResourcePath(void) {
    wchar_t exePath[MAX_PATH];
    DWORD n = GetModuleFileNameW(NULL, exePath, MAX_PATH);
    if (n == 0 || n >= MAX_PATH) return MS_EMPTY_STRING;

    // Strip filename to keep directory.
    for (DWORD i = n; i > 0; i--) {
        if (exePath[i - 1] == L'\\' || exePath[i - 1] == L'/') {
            exePath[i] = 0;
            break;
        }
    }

    // Append "resources" subfolder.
    wcsncat_s(exePath, MAX_PATH, L"resources", _TRUNCATE);

    // Only return path if directory exists; matches macOS "" fallback in dev.
    DWORD attrs = GetFileAttributesW(exePath);
    if (attrs == INVALID_FILE_ATTRIBUTES || !(attrs & FILE_ATTRIBUTE_DIRECTORY)) {
        return MS_EMPTY_STRING;
    }

    char resources[MAX_PATH * 4];  // ample room for UTF-8
    int needed = WideCharToMultiByte(CP_UTF8, 0, exePath, -1,
                                     resources, sizeof(resources),
                                     NULL, NULL);
    if (needed <= 0) return MS_EMPTY_STRING;
    return cStringToMs(resources);
}

HWND ionWinHwnd(IonWindowId id) {
    IonWinWindow *w = ionWinWindow(id);
    return w ? w->hwnd : NULL;
}

int ionWindowCount(void) {
    int n = 0;
    for (IonWindowId id = ion_registry_next(ION_WINDOW_INVALID); id != ION_WINDOW_INVALID; id = ion_registry_next(id))
        if (ionWinWindow(id) != NULL) n++;
    return n;
}

int ionWindowPixelWidth(IonWindowId id) {
    RECT rc;
    HWND hwnd = ionWinHwnd(id);
    return hwnd && GetClientRect(hwnd, &rc) ? rc.right - rc.left : 0;
}

int ionWindowPixelHeight(IonWindowId id) {
    RECT rc;
    HWND hwnd = ionWinHwnd(id);
    return hwnd && GetClientRect(hwnd, &rc) ? rc.bottom - rc.top : 0;
}

void ionShowWindow(IonWindowId id) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL) return;
    ShowWindow(w->hwnd, w->showMaximized ? SW_SHOWMAXIMIZED : SW_SHOW);
    w->showMaximized = 0;
}
void ionHideWindow(IonWindowId id)     { HWND h = ionWinHwnd(id); if (h) ShowWindow(h, SW_HIDE); }
void ionMinimizeWindow(IonWindowId id) { HWND h = ionWinHwnd(id); if (h) ShowWindow(h, SW_MINIMIZE); }

void ionMaximizeWindow(IonWindowId id) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL) return;
    if (w->fullscreen) w->windowed.showCmd = SW_SHOWMAXIMIZED;
    else ShowWindow(w->hwnd, SW_MAXIMIZE);
}

void ionUnmaximizeWindow(IonWindowId id) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL || !ionWindowIsMaximized(id)) return;
    if (w->fullscreen) w->windowed.showCmd = SW_SHOWNORMAL;
    else ShowWindow(w->hwnd, SW_RESTORE);
}

int ionWindowIsMaximized(IonWindowId id) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL) return 0;
    return w->fullscreen ? w->windowed.showCmd == SW_SHOWMAXIMIZED : IsZoomed(w->hwnd) != 0;
}

void ionSetWindowFullscreen(IonWindowId id, int on) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL || w->fullscreen == (on != 0)) return;
    RECT before, after;
    GetClientRect(w->hwnd, &before);
    if (on) enterFullscreen(w);
    else leaveFullscreen(w);
    GetClientRect(w->hwnd, &after);
    if (EqualRect(&before, &after)) ion_wevt_push(id, ION_EVT_RESIZED);
}

int ionWindowIsFullscreen(IonWindowId id) {
    IonWinWindow *w = ionWinWindow(id);
    return w != NULL && w->fullscreen;
}

// A background process cannot always take the foreground; winit
// window.rs:1832-1867 synthesises an Alt key press to get the permission.
void ionFocusWindow(IonWindowId id) {
    HWND h = ionWinHwnd(id);
    if (h == NULL || !IsWindowVisible(h) || IsIconic(h) || GetForegroundWindow() == h) return;
    if (SetForegroundWindow(h) && GetForegroundWindow() == h) return;
    INPUT in[2] = {{0}};
    in[0].type = in[1].type = INPUT_KEYBOARD;
    in[0].ki.wVk = in[1].ki.wVk = VK_MENU;
    in[1].ki.dwFlags = KEYEVENTF_KEYUP;
    SendInput(2, in, sizeof(INPUT));
    SetForegroundWindow(h);
}

void ionSetWindowTitle(IonWindowId id, const char *t) {
    HWND h = ionWinHwnd(id);
    wchar_t *w = h ? ionUtf8ToWide(t ? t : "") : NULL;
    if (w == NULL) return;
    SetWindowTextW(h, w);
    free(w);
}

void ionSetWindowSize(IonWindowId id, int w, int h) {
    IonWinWindow *window = ionWinWindow(id);
    if (window) setClientSize(window, window->hwnd, w, h);
}

// The outer (frame) top-left, in virtual-screen pixels: winit window.rs:560-585
// set_outer_position, which also leaves the maximized state.
void ionSetWindowPosition(IonWindowId id, int x, int y) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL) return;
    HWND h = w->hwnd;
    if (w->fullscreen) {
        RECT *r = &w->windowed.rcNormalPosition;
        OffsetRect(r, x - r->left, y - r->top);
        POINT shift = workspaceOffset(r);
        OffsetRect(r, -shift.x, -shift.y);
        w->windowed.showCmd = SW_SHOWNORMAL;
        return;
    }
    if (IsZoomed(h)) ShowWindow(h, SW_RESTORE);
    SetWindowPos(h, NULL, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

// winit window_state.rs:405-423 (HWND_TOPMOST / HWND_NOTOPMOST).
void ionSetWindowAlwaysOnTop(IonWindowId id, int on) {
    HWND h = ionWinHwnd(id);
    if (h) SetWindowPos(h, on ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0, 0,
                        SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

// tao windows/window.rs request_user_attention.
void ionWindowRequestUserAttention(IonWindowId id, int type) {
    HWND h = ionWinHwnd(id);
    if (!h || (h == GetActiveWindow() && !IsIconic(h))) return;
    FLASHWINFO info = { sizeof(info), h, FLASHW_STOP, 0, 0 };
    if (type == ION_ATTENTION_CRITICAL) { info.dwFlags = FLASHW_ALL | FLASHW_TIMERNOFG; info.uCount = UINT_MAX; }
    if (type == ION_ATTENTION_INFORMATIONAL) { info.dwFlags = FLASHW_TRAY; info.uCount = 4; }
    FlashWindowEx(&info);
}

int ionSetBadgeCount(int count) {
    (void)count;
    return 0;
}

void ionBeep(void) {
    MessageBeep(MB_OK);
}

void ionWindowSetAutomation(IonWindowId id, IonAutomationGetObject getObject, IonAutomationDisconnect disconnect) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL) return;
    w->automationGetObject = getObject;
    w->automationDisconnect = getObject != NULL ? disconnect : NULL;
}

// Same two frames createWindow picks (caption + frame, or WS_POPUP). The
// client area keeps its size and screen position; a maximized or minimized
// window only has its frame refreshed. winit window_state.rs:496-514.
int ionWindowTitleBarHeight(IonWindowId id) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL || !overlaid(w, (DWORD)GetWindowLongPtrW(w->hwnd, GWL_STYLE))) return 0;
    return GetSystemMetricsForDpi(SM_CYCAPTION, 96) + GetSystemMetricsForDpi(SM_CYSIZEFRAME, 96) +
           GetSystemMetricsForDpi(SM_CXPADDEDBORDER, 96);
}

int ionWindowTitleBarLeading(IonWindowId id) {
    (void)id;
    return 0;
}

// tao's drag_window (platform_impl/windows/window.rs handle_os_dragging): DefWindowProc runs the
// caption's move loop from a non-client press at the cursor.
void ionWindowStartDrag(IonWindowId id) {
    IonWinWindow *w = ionWinWindow(id);
    POINT pt;
    if (w == NULL || !(GetKeyState(VK_LBUTTON) & 0x8000) || !GetCursorPos(&pt)) return;
    ReleaseCapture();
    w->dragging = 1;
    PostMessageW(w->hwnd, WM_NCLBUTTONDOWN, HTCAPTION, MAKELPARAM(pt.x, pt.y));
}

void ionWindowTitleBarDoubleClick(IonWindowId id) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL || !w->resizable) return;
    if (ionWindowIsMaximized(id)) ionUnmaximizeWindow(id);
    else ionMaximizeWindow(id);
}

void ionWindowSetMaximizeButton(IonWindowId id, int x, int y, int width, int height) {
    IonWinWindow *w = ionWinWindow(id);
    if (w != NULL) SetRect(&w->maxButton, x, y, x + width, y + height);
}

void ionSetWindowDecorations(IonWindowId id, int on) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL) return;
    HWND h = w->hwnd;
    DWORD style = frameStyle(on != 0, w->resizable);
    if (w->fullscreen) {
        int dw, dh, newDw, newDh;
        decorationSize(w, &dw, &dh);
        w->windowedStyle = style;
        decorationSize(w, &newDw, &newDh);
        w->windowed.rcNormalPosition.right += newDw - dw;
        w->windowed.rcNormalPosition.bottom += newDh - dh;
        return;
    }
    if (((DWORD)GetWindowLongPtrW(h, GWL_STYLE) & WS_CAPTION) == (style & WS_CAPTION)) return;
    RECT client;
    GetClientRect(h, &client);
    POINT origin = {0, 0};
    ClientToScreen(h, &origin);
    setFrameStyle(h, style);
    UINT flags = SWP_NOZORDER | SWP_NOACTIVATE | SWP_FRAMECHANGED;
    RECT r = {origin.x, origin.y, origin.x + client.right, origin.y + client.bottom};
    if (IsZoomed(h) || IsIconic(h)) {
        flags |= SWP_NOMOVE | SWP_NOSIZE;
    } else {
        addFrame(w, h, style, &r);
    }
    SetWindowPos(h, NULL, r.left, r.top, r.right - r.left, r.bottom - r.top, flags);
}

void ionSetWindowContentProtected(IonWindowId id, int on) {
    HWND h = ionWinHwnd(id);
    if (h) SetWindowDisplayAffinity(h, on ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE);
}

msString ionFileOpenWindow(IonWindowId id) {
    HWND h = ionWinHwnd(id);
    return h ? ionWinFileOpen(h) : MS_EMPTY_STRING;
}

static BOOL CALLBACK collectWorkArea(HMONITOR monitor, HDC dc, LPRECT clip, LPARAM data) {
    (void)dc; (void)clip;
    struct { IonBox areas[16]; int count; } *list = (void *)data;
    MONITORINFO mi = {sizeof mi};
    if (list->count == 16 || !GetMonitorInfoW(monitor, &mi)) return TRUE;
    IonBox area = {mi.rcWork.left, mi.rcWork.top, mi.rcWork.right - mi.rcWork.left, mi.rcWork.bottom - mi.rcWork.top};
    int at = list->count++;
    if (mi.dwFlags & MONITORINFOF_PRIMARY) {
        list->areas[at] = list->areas[0];
        at = 0;
    }
    list->areas[at] = area;
    return TRUE;
}

int ionWindowFrameRead(IonWindowId id) {
    IonWinWindow *w = ionWinWindow(id);
    WINDOWPLACEMENT wp = {sizeof wp};
    if (w == NULL) return 0;
    if (w->fullscreen) wp = w->windowed;
    else if (!GetWindowPlacement(w->hwnd, &wp)) return 0;
    RECT r = wp.rcNormalPosition;
    POINT shift = workspaceOffset(&r);
    OffsetRect(&r, shift.x, shift.y);
    int dw, dh;
    decorationSize(w, &dw, &dh);
    UINT dpi = GetDpiForWindow(w->hwnd);
    int maximized = ionWindowIsMaximized(id) || w->showMaximized ||
                    (IsIconic(w->hwnd) && (wp.flags & WPF_RESTORETOMAXIMIZED));
    ion_window_frame_store(r.left, r.top, MulDiv(r.right - r.left - dw, 96, (int)dpi),
                           MulDiv(r.bottom - r.top - dh, 96, (int)dpi), maximized);
    return 1;
}

// The window first moves to x,y so a monitor of another DPI resizes it (WM_DPICHANGED), then its
// outer box at that DPI is fitted onto the work areas.
void ionWindowRestoreFrame(IonWindowId id, int x, int y, int width, int height, int maximized) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL) return;
    HWND h = w->hwnd;
    if (IsZoomed(h) || IsIconic(h)) ShowWindow(h, SW_RESTORE);
    SetWindowPos(h, NULL, x, y, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    SIZE outer = outerSize(w, h, width, height);
    struct { IonBox areas[16]; int count; } list = {0};
    EnumDisplayMonitors(NULL, NULL, collectWorkArea, (LPARAM)&list);
    IonBox box = ion_box_fit((IonBox){x, y, outer.cx, outer.cy}, list.areas, list.count);
    SetWindowPos(h, NULL, box.x, box.y, box.width, box.height, SWP_NOZORDER | SWP_NOACTIVATE);
    if (!maximized) return;
    if (IsWindowVisible(h)) ShowWindow(h, SW_MAXIMIZE);
    else w->showMaximized = 1;
}

void ionWindowSetResizeIncrements(IonWindowId id, int cellW, int cellH, int baseW, int baseH) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL) return;
    w->cellW = cellW > 0 ? cellW : 0;
    w->cellH = cellH > 0 ? cellH : 0;
    w->baseW = baseW > 0 ? baseW : 0;
    w->baseH = baseH > 0 ? baseH : 0;
}

void ionWindowSetBackgroundColor(IonWindowId id, int rgb) {
    IonWinWindow *w = ionWinWindow(id);
    if (w == NULL) return;
    w->background = rgb < 0 ? -1 : (rgb & 0xffffff);
    InvalidateRect(w->hwnd, NULL, TRUE);
    UpdateWindow(w->hwnd);
}
