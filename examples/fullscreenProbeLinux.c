#include "fullscreenProbe.h"

#include <gtk/gtk.h>
#include <stdio.h>

void *ionWindowRoot(int id);

static GtkWidget *rootOf(int id) { return GTK_WIDGET(ionWindowRoot(id)); }
static GtkWindow *windowOf(int id) { return GTK_WINDOW(gtk_widget_get_root(rootOf(id))); }

int fpCoversMonitor(int window) {
    GdkSurface *surface = gtk_native_get_surface(GTK_NATIVE(windowOf(window)));
    GdkMonitor *monitor = gdk_display_get_monitor_at_surface(gdk_surface_get_display(surface), surface);
    if (monitor == NULL) return 0;
    GdkRectangle m;
    gdk_monitor_get_geometry(monitor, &m);
    return gtk_widget_get_width(rootOf(window)) == m.width && gtk_widget_get_height(rootOf(window)) == m.height;
}

const char *fpFrames(int window) {
    static char said[80];
    snprintf(said, sizeof said, "content %dx%d", gtk_widget_get_width(rootOf(window)), gtk_widget_get_height(rootOf(window)));
    return said;
}

int fpFramed(int window) {
    return gtk_window_get_decorated(windowOf(window)) && !gtk_window_is_fullscreen(windowOf(window));
}

int fpMaximized(int window) { return gtk_window_is_maximized(windowOf(window)); }
int fpVisible(int window) { return gtk_widget_get_mapped(GTK_WIDGET(windowOf(window))); }
int fpContentHasKeys(int window) { return gtk_window_get_focus(windowOf(window)) == NULL; }
int fpUserEnters(int window) { gtk_window_fullscreen(windowOf(window)); return 1; }
int fpShellMoves(int window) { (void)window; return 0; }
