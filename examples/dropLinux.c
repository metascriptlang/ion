#include <gtk/gtk.h>
#include "dropLinux.h"

static GtkWidget *s_root;
static GtkDropTarget *s_target;

void dlBind(void *root) {
    s_root = root;
    GListModel *controllers = gtk_widget_observe_controllers(s_root);
    for (guint i = 0; i < g_list_model_get_n_items(controllers); i++) {
        GObject *c = g_list_model_get_item(controllers, i);
        if (GTK_IS_DROP_TARGET(c)) s_target = GTK_DROP_TARGET(c);
        g_object_unref(c);
    }
    g_object_unref(controllers);
}

int dlHasTarget(void) { return s_target != NULL; }

double dlScale(void) { return gdk_surface_get_scale(gtk_native_get_surface(gtk_widget_get_native(s_root))); }

static int emit(GValue *value, double x, double y) {
    gboolean taken = FALSE;
    g_signal_emit_by_name(s_target, "drop", value, x, y, &taken);
    g_value_unset(value);
    return taken;
}

static int dropFiles(GFile **files, gsize n, double x, double y) {
    GValue value = G_VALUE_INIT;
    g_value_init(&value, GDK_TYPE_FILE_LIST);
    g_value_take_boxed(&value, gdk_file_list_new_from_array(files, n));
    for (gsize i = 0; i < n; i++) g_object_unref(files[i]);
    return emit(&value, x, y);
}

int dlDropFiles(const char *paths, double x, double y) {
    char **parts = g_strsplit(paths, "\n", -1);
    gsize n = g_strv_length(parts);
    GFile **files = g_new(GFile *, n);
    for (gsize i = 0; i < n; i++) files[i] = g_file_new_for_path(parts[i]);
    int taken = dropFiles(files, n, x, y);
    g_free(files);
    g_strfreev(parts);
    return taken;
}

int dlDropUri(const char *uri, double x, double y) {
    GFile *files[1] = { g_file_new_for_uri(uri) };
    return dropFiles(files, 1, x, y);
}

int dlDropText(const char *text, double x, double y) {
    GValue value = G_VALUE_INIT;
    g_value_init(&value, G_TYPE_STRING);
    g_value_set_string(&value, text);
    return emit(&value, x, y);
}
