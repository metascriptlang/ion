// Ion Linux — shared state + helper declarations.
//
// Mirrors macos/state.h + windows/state.h: globals live in state.c, other
// implementation files reach them via these extern declarations.

#ifndef ION_LINUX_STATE_H
#define ION_LINUX_STATE_H

#include <gtk/gtk.h>
#include <webkit/webkit.h>

#include "../common/windowRegistry.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    IonWindowId   id;
    GtkWidget    *window;          // GtkWindow
    GtkWidget    *root;            // GtkFixed filling the window; ionWindowRoot
    unsigned long contentXid;      // ionWindowContentXid, 0 until asked for
    GtkIMContext *im;
    int           imComposing;     // the IM shows a non-empty preedit
    GQueue        keyQueue;        // key, text and preedit records behind a press awaiting the IM's answer
    guint         keyQueueTimer;   // fires ION_IME_ANSWER_TIMEOUT_MS after the oldest held press
    GdkEvent     *imAwaited[16];   // events the IM filtered asynchronously and may re-deliver
    int           imAwaitedNext;
    int           iconified;
    int           titleBarOverlay;
    int           wantAbove;       // ionSetWindowAlwaysOnTop, applied once the surface is mapped
    int           contentFocused;  // last focus record pushed
    int           textInputOff;
    int           clientW, clientH;
    int           wantW, wantH;    // requested client size, until the decorations around it are measured
    int           normalW, normalH;
    int           wantMaximized;   // asked for while full screen: 1 maximize, -1 restore, 0 neither
    GtkCssProvider *background;
    int           pointerKnown;
    double        lastX, lastY;
    int           pointerLocked, lockRaw;
    double        raw[2];          // counted by the device since the last motion
    int           lockX, lockY;    // where a locked cursor is held, pixels of the toplevel
    int           lockFromX, lockFromY; // the cursor before the lock, pixels of the screen
} IonLinuxWindowState;

typedef struct {
    WebKitWebView *view;   // holds one reference of its own (g_object_ref_sink)
    int            x, y;   // last ionWebviewSetBounds, device pixels
} IonLinuxWebviewState;

IonLinuxWindowState *ionLinuxWindowState(IonWindowId id);

extern GtkWidget *s_mainWindow;

// Cold-start deep link URL extracted from /proc/self/cmdline at ionInit time.
// Empty when the app was not launched with a URL arg.
extern char s_coldStartUrl[2048];

void ionEnqueueMessage(const char *name, const char *payload);

#ifdef __cplusplus
}
#endif

#endif
