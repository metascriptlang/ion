#include "../internal.h"

#include <gdk/x11/gdkx.h>
#include <X11/Xlib.h>
#include <X11/extensions/shape.h>
#include <X11/extensions/XInput2.h>
#include <math.h>

// gdk_x11_*_get_xid and get_xdisplay are deprecated since GTK 4.18 with no replacement.
G_GNUC_BEGIN_IGNORE_DEPRECATIONS
int ionLinuxX11SetAbove(GtkWidget *window, int on) {
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(window));
    if (surface == NULL || !GDK_IS_X11_SURFACE(surface)) return 0;
    Display *dpy = gdk_x11_display_get_xdisplay(gdk_surface_get_display(surface));

    XEvent e = {0};
    e.xclient.type = ClientMessage;
    e.xclient.window = gdk_x11_surface_get_xid(surface);
    e.xclient.message_type = XInternAtom(dpy, "_NET_WM_STATE", False);
    e.xclient.format = 32;
    e.xclient.data.l[0] = on ? 1 : 0;
    e.xclient.data.l[1] = (long)XInternAtom(dpy, "_NET_WM_STATE_ABOVE", False);
    e.xclient.data.l[3] = 1;
    XSendEvent(dpy, DefaultRootWindow(dpy), False,
               SubstructureRedirectMask | SubstructureNotifyMask, &e);
    XFlush(dpy);
    return 1;
}

int ionLinuxX11Display(void) {
    GdkDisplay *display = gdk_display_get_default();
    return display != NULL && GDK_IS_X11_DISPLAY(display);
}

static Display *xDisplayOf(GtkWidget *window) {
    return gdk_x11_display_get_xdisplay(gtk_widget_get_display(window));
}

unsigned long ionLinuxX11CreateContent(GtkWidget *window) {
    if (!GDK_IS_X11_DISPLAY(gtk_widget_get_display(window))) return 0;
    gtk_widget_realize(window);
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(window));
    if (surface == NULL) return 0;
    Display *dpy = xDisplayOf(window);
    XSetWindowAttributes none = {0};
    Window xid = XCreateWindow(dpy, gdk_x11_surface_get_xid(surface), 0, 0, 1, 1, 0, CopyFromParent,
                               InputOutput, CopyFromParent, 0, &none);
    // An empty input shape: the content draws but never takes the pointer, which would otherwise sit in
    // this child, so each wheel notch crossed through an implicit grab and GtkEventControllerScroll
    // never emitted (rtx, KDE/Xwayland, GTK 4.22.4, measured by ur-core 2026-12-16).
    XShapeCombineRectangles(dpy, xid, ShapeInput, 0, 0, NULL, 0, ShapeSet, Unsorted);
    XMapWindow(dpy, xid);
    XFlush(dpy);
    return xid;
}

void ionLinuxX11PlaceContent(GtkWidget *window, unsigned long xid, GtkWidget *content) {
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(window));
    graphene_point_t at;
    if (xid == 0 || surface == NULL ||
        !gtk_widget_compute_point(content, window, &GRAPHENE_POINT_INIT(0, 0), &at)) return;
    double shadowX, shadowY;
    gtk_native_get_surface_transform(GTK_NATIVE(window), &shadowX, &shadowY);
    double scale = gdk_surface_get_scale(surface);
    long w = lround(gtk_widget_get_width(content) * scale), h = lround(gtk_widget_get_height(content) * scale);
    Display *dpy = xDisplayOf(window);
    XMoveResizeWindow(dpy, xid, (int)lround((at.x + shadowX) * scale), (int)lround((at.y + shadowY) * scale),
                      (unsigned)(w > 0 ? w : 1), (unsigned)(h > 0 ? h : 1));
    XFlush(dpy);
}

void ionLinuxX11DestroyContent(GtkWidget *window, unsigned long xid) {
    if (xid == 0) return;
    Display *dpy = xDisplayOf(window);
    XDestroyWindow(dpy, xid);
    XFlush(dpy);
}

// WebKitGTK's PointerLockManagerX11.cpp: GTK4 has no grab, so Xlib confines a hidden cursor to the window,
// GTK keeps getting its events (owner_events), and each motion is undone by a warp.
int ionLinuxX11HoldPointer(GtkWidget *window, int x, int y, int *fromX, int *fromY) {
    Display *dpy = xDisplayOf(window);
    Window xid = gdk_x11_surface_get_xid(gtk_native_get_surface(GTK_NATIVE(window))), root, child;
    int inX, inY;
    unsigned mask;
    XQueryPointer(dpy, xid, &root, &child, fromX, fromY, &inX, &inY, &mask);
    GdkCursor *none = gdk_cursor_new_from_name("none", NULL);
    Cursor hidden = gdk_x11_display_get_xcursor(gtk_widget_get_display(window), none);
    XUngrabPointer(dpy, CurrentTime);
    int grabbed = XGrabPointer(dpy, xid, True, PointerMotionMask | ButtonPressMask | ButtonReleaseMask | EnterWindowMask | LeaveWindowMask,
                               GrabModeAsync, GrabModeAsync, xid, hidden, CurrentTime) == GrabSuccess;
    g_object_unref(none);
    if (grabbed) XWarpPointer(dpy, None, xid, 0, 0, 0, 0, x, y);
    XFlush(dpy);
    return grabbed;
}

void ionLinuxX11MovePointer(GtkWidget *window, int dx, int dy) {
    Display *dpy = xDisplayOf(window);
    XWarpPointer(dpy, None, None, 0, 0, 0, 0, dx, dy);
    XFlush(dpy);
}

static int s_xinput;

// Each valuator set in the mask has its value, packed: 0 and 1 are the movement (winit event_processor.rs).
// From the devices themselves: the master pointer's raw motion comes twice while it is grabbed with
// owner_events (the server's dix/events.c DeliverRawEvent).
static void addRawMotion(IonLinuxWindowState *st, const XIRawEvent *raw) {
    if (raw->deviceid != raw->sourceid) return;
    const double *value = raw->raw_values;
    for (int axis = 0; axis < 2 && axis < raw->valuators.mask_len * 8; axis++)
        if (XIMaskIsSet(raw->valuators.mask, axis)) st->raw[axis] += *value++;
}

static gboolean onLockedEvent(GdkDisplay *display, gpointer event, gpointer data) {
    (void)display;
    IonLinuxWindowState *st = (IonLinuxWindowState *)data;
    const XGenericEventCookie *c = &((XEvent *)event)->xcookie;
    if (c->type != GenericEvent || c->extension != s_xinput || c->data == NULL) return FALSE;
    if (c->evtype == XI_RawMotion) addRawMotion(st, (const XIRawEvent *)c->data);
    if (c->evtype == XI_ButtonPress) {
        const XIDeviceEvent *press = (const XIDeviceEvent *)c->data;
        ionLinuxLockedWheel(st, press->detail, (unsigned)press->mods.effective);
    }
    return FALSE;
}

// GDK has a mask of its own on the root for XIAllDevices, which stays.
static void selectRawMotion(Display *dpy, int on) {
    Window root = DefaultRootWindow(dpy);
    unsigned char bits[XIMaskLen(XI_LASTEVENT)] = {0};
    XIEventMask mask = {XIAllDevices, sizeof bits, bits};
    int count = 0;
    XIEventMask *selected = XIGetSelectedEvents(dpy, root, &count);
    for (int i = 0; i < count; i++)
        if (selected[i].deviceid == XIAllDevices) memcpy(bits, selected[i].mask, MIN(selected[i].mask_len, (int)sizeof bits));
    if (selected != NULL) XFree(selected);
    if (on) XISetMask(bits, XI_RawMotion);
    else XIClearMask(bits, XI_RawMotion);
    XISelectEvents(dpy, root, &mask, 1);
}

void ionLinuxX11WatchLock(IonLinuxWindowState *st, int on) {
    Display *dpy = xDisplayOf(st->window);
    GdkDisplay *display = gtk_widget_get_display(st->window);
    int event, error;
    XQueryExtension(dpy, "XInputExtension", &s_xinput, &event, &error);
    st->raw[0] = st->raw[1] = 0;
    if (on) g_signal_connect(display, "xevent", G_CALLBACK(onLockedEvent), st);
    else g_signal_handlers_disconnect_by_func(display, G_CALLBACK(onLockedEvent), st);
    if (st->lockRaw) selectRawMotion(dpy, on);
}

void ionLinuxX11ReleasePointer(GtkWidget *window, int x, int y) {
    Display *dpy = xDisplayOf(window);
    XWarpPointer(dpy, None, DefaultRootWindow(dpy), 0, 0, 0, 0, x, y);
    XUngrabPointer(dpy, CurrentTime);
    XFlush(dpy);
}
G_GNUC_END_IGNORE_DEPRECATIONS
