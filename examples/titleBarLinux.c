#include "titleBarLinux.h"

#include <gdk/x11/gdkx.h>
#include <gtk/gtk.h>
#include <math.h>
#include <string.h>
#include <wayland-client.h>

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

enum { FAKE_AUTHENTICATE = 0, FAKE_MOTION = 1, FAKE_BUTTON = 2, FAKE_AXIS = 3, FAKE_MOTION_ABSOLUTE = 9 };
static const struct wl_interface *s_plain[3];
static const struct wl_message s_requests[] = {
    {"authenticate", "ss", s_plain}, {"pointer_motion", "ff", s_plain}, {"button", "uu", s_plain}, {"axis", "uf", s_plain},
    {"touch_down", "2uff", s_plain}, {"touch_motion", "2uff", s_plain}, {"touch_up", "2u", s_plain}, {"touch_cancel", "2", s_plain},
    {"touch_frame", "2", s_plain}, {"pointer_motion_absolute", "3ff", s_plain},
};
static const struct wl_interface s_fakeInput = {"org_kde_kwin_fake_input", 3, 10, s_requests, 0, NULL};
static struct wl_display *s_wayland;
static struct wl_proxy *s_fake;

static void onGlobal(void *data, struct wl_registry *registry, uint32_t name, const char *interface, uint32_t version) {
    (void)data;
    if (version >= 3 && strcmp(interface, s_fakeInput.name) == 0) s_fake = wl_registry_bind(registry, name, &s_fakeInput, 3);
}

static void onGlobalRemove(void *data, struct wl_registry *registry, uint32_t name) { (void)data; (void)registry; (void)name; }

int tlFakePointer(void) {
    static const struct wl_registry_listener listener = {onGlobal, onGlobalRemove};
    s_wayland = wl_display_connect(NULL);
    if (s_wayland == NULL) return 0;
    wl_registry_add_listener(wl_display_get_registry(s_wayland), &listener, NULL);
    wl_display_roundtrip(s_wayland);
    if (s_fake == NULL) return 0;
    wl_proxy_marshal_flags(s_fake, FAKE_AUTHENTICATE, NULL, 3, 0, "titleBarLinux", "move and resize the probe's window");
    return wl_display_roundtrip(s_wayland) >= 0 ? 1 : 0;
}

void tlPrimary(int down) {
    const uint32_t left = 0x110;
    wl_proxy_marshal_flags(s_fake, FAKE_BUTTON, NULL, 3, 0, left, down ? 1u : 0u);
    wl_display_roundtrip(s_wayland);
}

void tlPointer(int x, int y, int button) {
    wl_proxy_marshal_flags(s_fake, FAKE_MOTION_ABSOLUTE, NULL, 3, 0, wl_fixed_from_int(x), wl_fixed_from_int(y));
    if (button != 0) tlPrimary(button == 1);
    wl_display_roundtrip(s_wayland);
}

void tlWheelUp(void) {
    wl_proxy_marshal_flags(s_fake, FAKE_AXIS, NULL, 3, 0, 0u, wl_fixed_from_int(-10));
    wl_display_roundtrip(s_wayland);
}

void tlPointerBy(int dx, int dy) {
    wl_proxy_marshal_flags(s_fake, FAKE_MOTION, NULL, 3, 0, wl_fixed_from_int(dx), wl_fixed_from_int(dy));
    wl_display_roundtrip(s_wayland);
}
