#define COBJMACROS
#include <windows.h>
#include <ole2.h>
#include <shlobj.h>
#include <shellapi.h>
#include <stdlib.h>
#include <string.h>
#include "dropWindows.h"

HWND ionWinHwnd(int id);

static HWND s_hwnd;
static IDropTarget *s_target;

int dwBind(int window) {
    s_hwnd = ionWinHwnd(window);
    s_target = s_hwnd ? (IDropTarget *)GetPropW(s_hwnd, L"OleDropTargetInterface") : NULL;
    return s_target != NULL;
}

static wchar_t *wide(const char *utf8) {
    int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, NULL, 0);
    wchar_t *w = (wchar_t *)calloc((size_t)n + 1, sizeof *w);
    MultiByteToWideChar(CP_UTF8, 0, utf8, -1, w, n);
    return w;
}

static int drop(CLIPFORMAT format, HGLOBAL global, int x, int y) {
    IDataObject *data = NULL;
    if (FAILED(SHCreateDataObject(NULL, 0, NULL, NULL, &IID_IDataObject, (void **)&data))) return -1;
    FORMATETC f = { format, NULL, DVASPECT_CONTENT, -1, TYMED_HGLOBAL };
    STGMEDIUM m = { TYMED_HGLOBAL };
    m.hGlobal = global;
    IDataObject_SetData(data, &f, &m, TRUE);
    POINT p = { x, y };
    ClientToScreen(s_hwnd, &p);
    POINTL at = { p.x, p.y };
    DWORD effect = DROPEFFECT_COPY | DROPEFFECT_LINK;
    IDropTarget_DragEnter(s_target, data, MK_LBUTTON, at, &effect);
    effect = DROPEFFECT_COPY | DROPEFFECT_LINK;
    IDropTarget_Drop(s_target, data, 0, at, &effect);
    IDataObject_Release(data);
    return (int)effect;
}

int dwDropFiles(const char *paths, int x, int y) {
    wchar_t *all = wide(paths);
    size_t n = wcslen(all);
    for (size_t i = 0; i < n; i++) if (all[i] == L'\n') all[i] = 0;
    HGLOBAL g = GlobalAlloc(GHND, sizeof(DROPFILES) + (n + 2) * sizeof(wchar_t));
    DROPFILES *df = (DROPFILES *)GlobalLock(g);
    df->pFiles = sizeof(DROPFILES);
    df->fWide = TRUE;
    memcpy((char *)df + sizeof(DROPFILES), all, n * sizeof(wchar_t));
    GlobalUnlock(g);
    free(all);
    return drop(CF_HDROP, g, x, y);
}

int dwDropText(const char *text, int x, int y) {
    wchar_t *w = wide(text);
    size_t n = wcslen(w);
    HGLOBAL g = GlobalAlloc(GHND, (n + 1) * sizeof(wchar_t));
    memcpy(GlobalLock(g), w, (n + 1) * sizeof(wchar_t));
    GlobalUnlock(g);
    free(w);
    return drop(CF_UNICODETEXT, g, x, y);
}
