#include "../state.h"
#include "../internal.h"
#include "../../bridge.h"
#include "../../common/frameClock.h"
#include "../../common/webviewRegistry.h"
#include "../../common/windowEvents.h"
#include "../../common/windowRegistry.h"
#include "../../common/windowFrame.h"

#include <gtk/gtk.h>
#include <linux/limits.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <unistd.h>

static const char kMainLabel[] = "main";
static int s_hadWindow;

IonLinuxWindowState *ionLinuxWindowState(IonWindowId id) {
    IonWindowSlot *slot = ion_registry_get(id);
    return slot ? (IonLinuxWindowState *)slot->platformState : NULL;
}

static void refreshMainWindow(void) {
    IonLinuxWindowState *pick = ionLinuxWindowState(ion_registry_find(kMainLabel));
    for (IonWindowId i = ion_registry_next(ION_WINDOW_INVALID);
         pick == NULL && i != ION_WINDOW_INVALID;
         i = ion_registry_next(i)) {
        pick = ionLinuxWindowState(i);
    }
    s_mainWindow = pick ? pick->window : NULL;
}

static GdkSurface *surfaceOf(IonLinuxWindowState *st) {
    return gtk_native_get_surface(GTK_NATIVE(st->window));
}

double ionLinuxScale(IonLinuxWindowState *st) {
    GdkSurface *surface = surfaceOf(st);
    return surface ? gdk_surface_get_scale(surface) : 1.0;
}

void ionLinuxPresentMain(void) {
    if (s_mainWindow != NULL) gtk_window_present(GTK_WINDOW(s_mainWindow));
}

void ionLinuxSyncFrameState(IonLinuxWindowState *st) {
    int visible = gtk_widget_get_visible(st->window) && !st->iconified;
    ion_frame_window_state(st->id, gtk_window_is_active(GTK_WINDOW(st->window)), visible);
}

static gboolean onCloseRequest(GtkWindow *window, gpointer data) {
    (void)window;
    IonLinuxWindowState *st = (IonLinuxWindowState *)data;
    ion_wevt_push(st->id, ION_EVT_CLOSE_REQUESTED);
    return TRUE;
}

static void onActiveChanged(GObject *obj, GParamSpec *pspec, gpointer data) {
    (void)obj; (void)pspec;
    IonLinuxWindowState *st = (IonLinuxWindowState *)data;
    if (!gtk_window_is_active(GTK_WINDOW(st->window))) ionWindowUnlockPointer(st->id);
    ionLinuxSyncFrameState(st);
    ion_wevt_push(st->id, gtk_window_is_active(GTK_WINDOW(st->window))
                              ? ION_EVT_FOCUSED : ION_EVT_BLURRED);
    ionLinuxUpdateContentFocus(st);
}

static void onFocusWidgetChanged(GObject *obj, GParamSpec *pspec, gpointer data) {
    (void)obj; (void)pspec;
    ionLinuxUpdateContentFocus((IonLinuxWindowState *)data);
}

// KWin on Wayland ignores a maximize or restore asked for while the window is full screen, so it waits
// for the end. The size stays when the window was maximized over the whole monitor, so this tells the app.
static void onFullscreenChanged(GObject *window, GParamSpec *pspec, gpointer data) {
    (void)pspec;
    IonLinuxWindowState *st = (IonLinuxWindowState *)data;
    if (!gtk_window_is_fullscreen(GTK_WINDOW(window)) && st->wantMaximized != 0) {
        if (st->wantMaximized > 0) gtk_window_maximize(GTK_WINDOW(window));
        else gtk_window_unmaximize(GTK_WINDOW(window));
        st->wantMaximized = 0;
    }
    ion_wevt_push(st->id, ION_EVT_RESIZED);
}

static void onToplevelState(GObject *surface, GParamSpec *pspec, gpointer data) {
    (void)pspec;
    IonLinuxWindowState *st = (IonLinuxWindowState *)data;
    st->iconified = (gdk_toplevel_get_state(GDK_TOPLEVEL(surface)) & GDK_TOPLEVEL_STATE_MINIMIZED) != 0;
    ionLinuxSyncFrameState(st);
}

static void onSurfaceScale(GObject *surface, GParamSpec *pspec, gpointer data) {
    (void)surface; (void)pspec;
    IonLinuxWindowState *st = (IonLinuxWindowState *)data;
    ionLinuxX11PlaceContent(st->window, st->contentXid, st->root);
    ionLinuxPushResize(st, gtk_widget_get_width(st->root), gtk_widget_get_height(st->root));
}

static void onRealize(GtkWidget *window, gpointer data) {
    (void)window;
    IonLinuxWindowState *st = (IonLinuxWindowState *)data;
    GdkSurface *surface = surfaceOf(st);
    g_signal_connect(surface, "notify::state", G_CALLBACK(onToplevelState), st);
    g_signal_connect(surface, "notify::scale", G_CALLBACK(onSurfaceScale), st);
}

static void onMap(GtkWidget *window, gpointer data) {
    IonLinuxWindowState *st = (IonLinuxWindowState *)data;
    if (st->wantAbove) ionLinuxX11SetAbove(window, 1);
}

static gboolean sizedByDesktop(IonLinuxWindowState *st) {
    return gtk_window_is_maximized(GTK_WINDOW(st->window)) || gtk_window_is_fullscreen(GTK_WINDOW(st->window));
}

static void applyWantedSize(IonLinuxWindowState *st, int rootW, int rootH) {
    if (st->wantW <= 0 || rootW <= 0 || rootH <= 0 || sizedByDesktop(st)) return;
    int outerW = gtk_widget_get_width(st->window), outerH = gtk_widget_get_height(st->window);
    int w = st->wantW + (outerW - rootW), h = st->wantH + (outerH - rootH);
    st->wantW = st->wantH = 0;
    if (w != outerW || h != outerH) gtk_window_set_default_size(GTK_WINDOW(st->window), w, h);
}

static void onProbeResize(GtkDrawingArea *area, int width, int height, gpointer data) {
    (void)area;
    IonLinuxWindowState *st = (IonLinuxWindowState *)data;
    applyWantedSize(st, width, height);
    if (!sizedByDesktop(st)) {
        st->normalW = width;
        st->normalH = height;
    }
    ionLinuxX11PlaceContent(st->window, st->contentXid, GTK_WIDGET(area));
    ionLinuxPushResize(st, width, height);
    ion_wevt_push(st->id, ION_EVT_RESIZED);
}

static void installTransparentCss(void) {
    static int installed;
    if (installed) return;
    installed = 1;
    GtkCssProvider *css = gtk_css_provider_new();
    gtk_css_provider_load_from_string(css, "window.ionTransparent { background: transparent; }");
    gtk_style_context_add_provider_for_display(gdk_display_get_default(),
        GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
    g_object_unref(css);
}

IonWindowId ionCreateWindow(const char *label, const char *title,
                            int width, int height, int flags) {
    ionLinuxReleaseReadDestroyed();
    IonWindowId winId = ion_registry_alloc(label);
    if (winId == ION_WINDOW_INVALID) return ION_WINDOW_INVALID;

    IonLinuxWindowState *st = (IonLinuxWindowState *)calloc(1, sizeof *st);
    if (!st) {
        ion_registry_free(winId);
        return ION_WINDOW_INVALID;
    }
    st->id = winId;

    GtkWidget *win = gtk_window_new();
    st->window = win;
    gtk_window_set_title(GTK_WINDOW(win), (title && title[0]) ? title : "ion");
    st->wantW = width > 0 ? width : 1280;
    st->wantH = height > 0 ? height : 720;
    gtk_window_set_default_size(GTK_WINDOW(win), st->wantW, st->wantH);
    gtk_window_set_resizable(GTK_WINDOW(win), (flags & ION_WIN_RESIZABLE) != 0);
    gtk_window_set_decorated(GTK_WINDOW(win), (flags & ION_WIN_DECORATIONS) != 0);
    // tao window.rs gives a window an empty titlebar so that the client draws the frame: GTK then keeps
    // the shadow and the resize edges, and the server draws no titlebar. Only before the window is shown.
    st->titleBarOverlay = (flags & ION_WIN_TITLEBAR_OVERLAY) != 0;
    if (st->titleBarOverlay) {
        GtkWidget *hiddenBar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
        gtk_widget_set_visible(hiddenBar, FALSE);
        gtk_window_set_titlebar(GTK_WINDOW(win), hiddenBar);
    }
    if (flags & ION_WIN_ALWAYS_ON_TOP) st->wantAbove = 1;
    if (flags & ION_WIN_CENTERED) {
        fprintf(stderr, "[ion] createWindow: Centered ignored, GTK4 cannot place a window; the compositor does\n");
    }
    if (flags & ION_WIN_TRANSPARENT) {
        installTransparentCss();
        gtk_widget_add_css_class(win, "ionTransparent");
    }

    // The probe's resize signal is the only size notification GTK4 gives a plain
    // container; the overlay gives the root the probe's size.
    GtkWidget *overlay = gtk_overlay_new();
    GtkWidget *probe = gtk_drawing_area_new();
    gtk_widget_set_can_target(probe, FALSE);
    gtk_widget_set_hexpand(probe, TRUE);
    gtk_widget_set_vexpand(probe, TRUE);
    gtk_overlay_set_child(GTK_OVERLAY(overlay), probe);
    st->root = gtk_fixed_new();
    gtk_overlay_add_overlay(GTK_OVERLAY(overlay), st->root);
    gtk_overlay_set_clip_overlay(GTK_OVERLAY(overlay), st->root, TRUE);
    gtk_window_set_child(GTK_WINDOW(win), overlay);

    g_signal_connect(win, "close-request", G_CALLBACK(onCloseRequest), st);
    g_signal_connect(win, "notify::is-active", G_CALLBACK(onActiveChanged), st);
    g_signal_connect(win, "notify::focus-widget", G_CALLBACK(onFocusWidgetChanged), st);
    g_signal_connect(win, "notify::fullscreened", G_CALLBACK(onFullscreenChanged), st);
    g_signal_connect(win, "realize", G_CALLBACK(onRealize), st);
    g_signal_connect(win, "map", G_CALLBACK(onMap), st);
    g_signal_connect(probe, "resize", G_CALLBACK(onProbeResize), st);

    ionLinuxAttachInput(st);

    IonWindowSlot *slot = ion_registry_get(winId);
    slot->platformState = st;
    s_hadWindow = 1;
    ion_frame_window_open(winId);
    refreshMainWindow();

    if (flags & ION_WIN_VISIBLE) gtk_window_present(GTK_WINDOW(win));
    ionLinuxSyncFrameState(st);

    if (s_coldStartUrl[0] != '\0') {
        ionEnqueueMessage("deeplink", s_coldStartUrl);
        s_coldStartUrl[0] = '\0';
    }
    return winId;
}

void ionCloseWindow(IonWindowId winId) {
    IonWindowSlot *slot = ion_registry_get(winId);
    if (!slot || !slot->platformState) return;
    IonLinuxWindowState *st = (IonLinuxWindowState *)slot->platformState;

    for (int wv = ion_webview_next(-1); wv != ION_WEBVIEW_INVALID; wv = ion_webview_next(wv)) {
        if (ion_webview_get(wv)->window == winId) ionWebviewRelease(wv);
    }

    ion_frame_window_close(winId);
    ionWindowUnlockPointer(winId);
    GdkSurface *surface = surfaceOf(st);
    if (surface) g_signal_handlers_disconnect_by_data(surface, st);
    g_signal_handlers_disconnect_by_data(st->window, st);
    ionLinuxFrameDetach(st);
    ionLinuxDetachInput(st);
    ionWindowSetBackgroundColor(winId, -1);
    ionLinuxX11DestroyContent(st->window, st->contentXid);
    gtk_window_destroy(GTK_WINDOW(st->window));
    free(st);
    slot->platformState = NULL;
    slot->closed = 1;
    ion_wevt_push(winId, ION_EVT_DESTROYED);
    refreshMainWindow();
}

int ionLinuxAllWindowsClosed(void) {
    return s_hadWindow && ionWindowCount() == 0;
}

int ionWindowCount(void) {
    int n = 0;
    for (IonWindowId i = ion_registry_next(ION_WINDOW_INVALID); i != ION_WINDOW_INVALID; i = ion_registry_next(i)) {
        if (ionLinuxWindowState(i)) n++;
    }
    return n;
}

GtkWidget *ionGetMainWindow(void) {
    return s_mainWindow;
}

msString ionResourcePath(void) {
    char exePath[PATH_MAX];
    ssize_t n = readlink("/proc/self/exe", exePath, sizeof(exePath) - 1);
    if (n <= 0) return MS_EMPTY_STRING;
    exePath[n] = '\0';

    char *slash = strrchr(exePath, '/');
    if (slash == NULL) return MS_EMPTY_STRING;
    *(slash + 1) = '\0';

    char resources[PATH_MAX * 2];
    snprintf(resources, sizeof(resources), "%sresources", exePath);

    struct stat st;
    if (stat(resources, &st) != 0 || !S_ISDIR(st.st_mode)) return MS_EMPTY_STRING;
    return cStringToMs(resources);
}

void *ionWindowDevice(IonWindowId id) { (void)id; return NULL; }

void *ionWindowRoot(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    return st ? (void *)st->root : NULL;
}

int64_t ionWindowContentXid(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return 0;
    if (st->contentXid == 0) {
        st->contentXid = ionLinuxX11CreateContent(st->window);
        ionLinuxX11PlaceContent(st->window, st->contentXid, st->root);
    }
    return (int64_t)st->contentXid;
}

void ionWindowCommit(IonWindowId id) { (void)id; }

void ionWindowFocusContent(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    gtk_window_set_focus(GTK_WINDOW(st->window), NULL);
    ionLinuxUpdateContentFocus(st);
}

void ionWindowSetCursor(IonWindowId id, int cursor) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    const char *name = NULL;
    switch (cursor) {
        case ION_CURSOR_HAND:     name = "pointer"; break;
        case ION_CURSOR_IBEAM:    name = "text"; break;
        case ION_CURSOR_CROSS:    name = "crosshair"; break;
        case ION_CURSOR_RESIZE_H: name = "ew-resize"; break;
        case ION_CURSOR_RESIZE_V: name = "ns-resize"; break;
        case ION_CURSOR_GRAB:        name = "grab"; break;
        case ION_CURSOR_GRABBING:    name = "grabbing"; break;
        case ION_CURSOR_NOT_ALLOWED: name = "not-allowed"; break;
        default: break;
    }
    gtk_widget_set_cursor_from_name(st->root, name);
}

static GdkCursor *s_imageCursors[ION_CURSOR_IMAGES];
static int s_imageCursorCount = 0;

// GTK draws a texture cursor at the texture's size; how a scaled monitor sizes it is not measured.
int ionCursorCreate(const uint8_t *rgba, int width, int height, int hotX, int hotY) {
    if (s_imageCursorCount >= ION_CURSOR_IMAGES) return -2;
    GBytes *bytes = g_bytes_new(rgba, (gsize)width * (gsize)height * 4);
    GdkTexture *texture = gdk_memory_texture_new(width, height, GDK_MEMORY_R8G8B8A8, bytes, (gsize)width * 4);
    g_bytes_unref(bytes);
    if (texture == NULL) return -1;
    GdkCursor *c = gdk_cursor_new_from_texture(texture, hotX, hotY, NULL);
    g_object_unref(texture);
    if (c == NULL) return -1;
    s_imageCursors[s_imageCursorCount] = c;
    return s_imageCursorCount++;
}

void ionWindowSetImageCursor(IonWindowId id, int cursor) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (st && cursor >= 0 && cursor < s_imageCursorCount) gtk_widget_set_cursor(st->root, s_imageCursors[cursor]);
}

void ionShowWindow(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    gtk_window_present(GTK_WINDOW(st->window));
    ionLinuxSyncFrameState(st);
}

void ionHideWindow(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    ionWindowUnlockPointer(id);
    gtk_widget_set_visible(st->window, FALSE);
    ionLinuxSyncFrameState(st);
}

void ionFocusWindow(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (st) gtk_window_present(GTK_WINDOW(st->window));
}

void ionMinimizeWindow(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (st) gtk_window_minimize(GTK_WINDOW(st->window));
}

void ionMaximizeWindow(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    if (gtk_window_is_fullscreen(GTK_WINDOW(st->window))) st->wantMaximized = 1;
    else gtk_window_maximize(GTK_WINDOW(st->window));
}

void ionUnmaximizeWindow(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    if (gtk_window_is_fullscreen(GTK_WINDOW(st->window))) st->wantMaximized = -1;
    else gtk_window_unmaximize(GTK_WINDOW(st->window));
}

int ionWindowIsMaximized(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return 0;
    return st->wantMaximized != 0 ? st->wantMaximized > 0 : gtk_window_is_maximized(GTK_WINDOW(st->window));
}

void ionSetWindowFullscreen(IonWindowId id, int on) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    if (on) gtk_window_fullscreen(GTK_WINDOW(st->window));
    else gtk_window_unfullscreen(GTK_WINDOW(st->window));
}

int ionWindowIsFullscreen(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    return st && gtk_window_is_fullscreen(GTK_WINDOW(st->window)) ? 1 : 0;
}

void ionWindowSetMaximizeButton(IonWindowId id, int x, int y, int width, int height) {
    (void)id; (void)x; (void)y; (void)width; (void)height;
}

void ionSetWindowTitle(IonWindowId id, const char *title) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (st) gtk_window_set_title(GTK_WINDOW(st->window), title ? title : "");
}

void ionSetWindowSize(IonWindowId id, int width, int height) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    st->wantW = width > 0 ? width : 1;
    st->wantH = height > 0 ? height : 1;
    if (gtk_widget_get_mapped(st->window)) {
        applyWantedSize(st, gtk_widget_get_width(st->root), gtk_widget_get_height(st->root));
    } else {
        gtk_window_set_default_size(GTK_WINDOW(st->window), st->wantW, st->wantH);
    }
}

void ionSetWindowPosition(IonWindowId id, int x, int y) {
    (void)x; (void)y;
    if (!ionLinuxWindowState(id)) return;
    fprintf(stderr, "[ion] setPosition: unavailable, GTK4 has no gtk_window_move and Wayland gives clients no global position\n");
}

void ionSetWindowAlwaysOnTop(IonWindowId id, int on) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    st->wantAbove = on ? 1 : 0;
    if (!gtk_widget_get_mapped(st->window)) return;
    if (!ionLinuxX11SetAbove(st->window, st->wantAbove)) {
        fprintf(stderr, "[ion] setAlwaysOnTop: unavailable on Wayland, xdg-shell has no stacking request; run with GDK_BACKEND=x11\n");
    }
}

void ionWindowRequestUserAttention(IonWindowId id, int type) {
    if (!ionLinuxWindowState(id) || type == ION_ATTENTION_NONE) return;
    fprintf(stderr, "[ion] requestUserAttention: GTK 4 has no urgency request (gtk_window_set_urgency_hint was removed)\n");
}

int ionSetBadgeCount(int count) {
    (void)count;
    return 0;
}

void ionBeep(void) {
    gdk_display_beep(gdk_display_get_default());
}

void ionWindowSetAutomation(IonWindowId id, IonAutomationGetObject getObject, IonAutomationDisconnect disconnect) {
    (void)id; (void)getObject; (void)disconnect;
}

int ionWindowTitleBarHeight(IonWindowId id) {
    static int height;
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st || !st->titleBarOverlay || !gtk_window_get_decorated(GTK_WINDOW(st->window)) ||
        gtk_window_is_fullscreen(GTK_WINDOW(st->window))) return 0;
    if (height == 0) {
        GtkWidget *bar = g_object_ref_sink(gtk_header_bar_new());
        gtk_widget_measure(bar, GTK_ORIENTATION_VERTICAL, -1, NULL, &height, NULL, NULL);
        g_object_unref(bar);
    }
    return height;
}

int ionWindowTitleBarLeading(IonWindowId id) {
    (void)id;
    return 0;
}

// tao's drag_window (platform_impl/linux/event_loop.rs WindowRequest::DragWindow) on GTK 4: the
// compositor moves the toplevel from the pointer's position while button 1 stays down. It takes the
// release too, so the press ends here, as GtkWindowHandle resets its gestures after its own begin_move.
void ionWindowStartDrag(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(st->window));
    if (surface == NULL || !GDK_IS_TOPLEVEL(surface)) return;
    GdkDevice *pointer = gdk_seat_get_pointer(gdk_display_get_default_seat(gdk_surface_get_display(surface)));
    double x, y;
    GdkModifierType mask;
    if (pointer == NULL || !gdk_surface_get_device_position(surface, pointer, &x, &y, &mask) || !(mask & GDK_BUTTON1_MASK)) return;
    gdk_toplevel_begin_move(GDK_TOPLEVEL(surface), pointer, 1, x, y, GDK_CURRENT_TIME);
    ionLinuxReleasePrimary(st, mask);
}

// GtkWindowHandle's double click (gtkwindowhandle.c perform_titlebar_action): the window server's own
// action where it has one, else the setting. "menu" needs the click's event, which Ion does not keep.
void ionWindowTitleBarDoubleClick(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    GdkSurface *surface = st ? surfaceOf(st) : NULL;
    if (surface == NULL || gdk_toplevel_titlebar_gesture(GDK_TOPLEVEL(surface), GDK_TITLEBAR_GESTURE_DOUBLE_CLICK)) return;
    GtkWindow *win = GTK_WINDOW(st->window);
    char *action = NULL;
    g_object_get(gtk_widget_get_settings(st->window), "gtk-titlebar-double-click", &action, NULL);
    if (action == NULL) return;
    if (g_str_has_prefix(action, "toggle-maximize")) {
        if (gtk_window_is_maximized(win)) gtk_window_unmaximize(win);
        else if (gtk_window_get_resizable(win)) gtk_window_maximize(win);
    } else if (g_str_equal(action, "minimize")) {
        gtk_window_minimize(win);
    } else if (g_str_equal(action, "lower")) {
        gdk_toplevel_lower(GDK_TOPLEVEL(surface));
    }
    g_free(action);
}

void ionSetWindowDecorations(IonWindowId id, int on) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    if (gtk_widget_get_mapped(st->window) && gtk_widget_get_width(st->root) > 0 && !sizedByDesktop(st)) {
        st->wantW = gtk_widget_get_width(st->root);
        st->wantH = gtk_widget_get_height(st->root);
    }
    gtk_window_set_decorated(GTK_WINDOW(st->window), on ? TRUE : FALSE);
}

void ionSetWindowContentProtected(IonWindowId id, int on) {
    (void)id;
    ionSetContentProtected(on);
}

msString ionFileOpenWindow(IonWindowId id) {
    (void)id;
    return ionFileOpen();
}

int ionWindowPixelWidth(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    return st ? (int)lround(gtk_widget_get_width(st->root) * ionLinuxScale(st)) : 0;
}

int ionWindowPixelHeight(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    return st ? (int)lround(gtk_widget_get_height(st->root) * ionLinuxScale(st)) : 0;
}

int ionWindowFrameRead(IonWindowId id) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return 0;
    int w = st->wantW > 0 ? st->wantW : st->normalW, h = st->wantH > 0 ? st->wantH : st->normalH;
    ion_window_frame_store(0, 0, w, h, ionWindowIsMaximized(id));
    return 1;
}

void ionWindowRestoreFrame(IonWindowId id, int x, int y, int width, int height, int maximized) {
    (void)x; (void)y;
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    ionSetWindowSize(id, width, height);
    if (maximized) gtk_window_maximize(GTK_WINDOW(st->window));
}

void ionWindowSetResizeIncrements(IonWindowId id, int cellW, int cellH, int baseW, int baseH) {
    (void)cellW; (void)cellH; (void)baseW; (void)baseH;
    if (!ionLinuxWindowState(id)) return;
    fprintf(stderr, "[ion] setResizeIncrements: unavailable, GTK4 has no geometry hints\n");
}

void ionWindowSetBackgroundColor(IonWindowId id, int rgb) {
    IonLinuxWindowState *st = ionLinuxWindowState(id);
    if (!st) return;
    char cls[32];
    snprintf(cls, sizeof cls, "ionBackground%d", (int)id);
    if (rgb < 0) {
        if (st->background == NULL) return;
        gtk_style_context_remove_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(st->background));
        g_object_unref(st->background);
        st->background = NULL;
        gtk_widget_remove_css_class(st->window, cls);
        return;
    }
    if (st->background == NULL) {
        st->background = gtk_css_provider_new();
        gtk_style_context_add_provider_for_display(gdk_display_get_default(), GTK_STYLE_PROVIDER(st->background),
                                                   GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
        gtk_widget_add_css_class(st->window, cls);
    }
    char css[96];
    snprintf(css, sizeof css, "window.%s { background-color: #%06x; }", cls, (unsigned)(rgb & 0xffffff));
    gtk_css_provider_load_from_string(st->background, css);
}
