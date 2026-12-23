#include "titleBarLinux.h"

#include <gdk/x11/gdkx.h>
#include <gtk/gtk.h>
#include <math.h>
#include <string.h>

static GtkWidget *s_root;

static GtkWidget *window(void) { return GTK_WIDGET(gtk_widget_get_root(s_root)); }

static graphene_point_t place(void) {
    graphene_point_t at = GRAPHENE_POINT_INIT(-1, -1);
    (void)!gtk_widget_compute_point(s_root, window(), &GRAPHENE_POINT_INIT(0, 0), &at);
    return at;
}

void tlBind(void *root) { s_root = GTK_WIDGET(root); }
int tlRootX(void) { return (int)lroundf(place().x); }
int tlRootY(void) { return (int)lroundf(place().y); }
int tlRootW(void) { return gtk_widget_get_width(s_root); }
int tlRootH(void) { return gtk_widget_get_height(s_root); }
int tlWindowH(void) { return gtk_widget_get_height(window()); }

int tlShadow(void) {
    double x = 0, y = 0;
    gtk_native_get_surface_transform(GTK_NATIVE(window()), &x, &y);
    return (int)lround(x);
}

int tlHasClass(const char *name) { return gtk_widget_has_css_class(window(), name) ? 1 : 0; }
int tlIsWayland(void) { return strstr(G_OBJECT_TYPE_NAME(gdk_display_get_default()), "Wayland") != NULL ? 1 : 0; }

G_GNUC_BEGIN_IGNORE_DEPRECATIONS
int tlContentPlaced(long long xid) {
    Display *dpy = gdk_x11_display_get_xdisplay(gdk_display_get_default());
    XWindowAttributes a;
    if (xid == 0 || !XGetWindowAttributes(dpy, (Window)xid, &a)) return 0;
    double x = 0, y = 0;
    gtk_native_get_surface_transform(GTK_NATIVE(window()), &x, &y);
    double scale = gdk_surface_get_scale(gtk_native_get_surface(GTK_NATIVE(window())));
    return a.x == lround((place().x + x) * scale) && a.y == lround((place().y + y) * scale) &&
           a.width == lround(tlRootW() * scale) && a.height == lround(tlRootH() * scale);
}
G_GNUC_END_IGNORE_DEPRECATIONS

void tlDoubleClickSetting(const char *action) {
    g_object_set(gtk_settings_get_default(), "gtk-titlebar-double-click", action, NULL);
}
