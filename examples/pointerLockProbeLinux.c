#include "pointerLockProbe.h"
#include "titleBarLinux.h"

#include <gdk/x11/gdkx.h>
#include <gtk/gtk.h>

void *ionWindowRoot(int id);

G_GNUC_BEGIN_IGNORE_DEPRECATIONS
static Display *display(void) { return gdk_x11_display_get_xdisplay(gdk_display_get_default()); }

static Window toplevel(int id) {
    return gdk_x11_surface_get_xid(gtk_native_get_surface(gtk_widget_get_native(GTK_WIDGET(ionWindowRoot(id)))));
}
G_GNUC_END_IGNORE_DEPRECATIONS

static void cursor(int *x, int *y) {
    Window root, child;
    int inX, inY;
    unsigned mask;
    XQueryPointer(display(), DefaultRootWindow(display()), &root, &child, x, y, &inX, &inY, &mask);
}

int ppReady(int window) {
    tlBind(ionWindowRoot(window));
    return tlFakePointer();
}

int ppCursorX(void) { int x, y; cursor(&x, &y); return x; }
int ppCursorY(void) { int x, y; cursor(&x, &y); return y; }
int ppCursorHidden(void) { return -1; }

void ppPlace(int window, int x, int y) {
    int atX, atY;
    Window child;
    double shadowX, shadowY;
    tlBind(ionWindowRoot(window));
    XTranslateCoordinates(display(), toplevel(window), DefaultRootWindow(display()), 0, 0, &atX, &atY, &child);
    gtk_native_get_surface_transform(gtk_widget_get_native(GTK_WIDGET(ionWindowRoot(window))), &shadowX, &shadowY);
    tlPointer(atX + (int)shadowX + tlRootX() + x, atY + (int)shadowY + tlRootY() + y, 0);
}

void ppMoveBy(int window, int dx, int dy) { (void)window; tlPointerBy(dx, dy); }
int ppCounted(int step) { return step; }

void ppPrimary(int window, int down) { (void)window; tlPrimary(down); }
void ppWheelUp(int window) { (void)window; tlWheelUp(); }
