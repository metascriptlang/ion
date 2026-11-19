#include <gtk/gtk.h>
#include "messageBoxEarlyLinux.h"

static GString *s_seen;
static GtkWidget *s_ok;

static void collect(GtkWidget *w) {
    if (GTK_IS_BUTTON(w)) {
        const char *label = gtk_button_get_label(GTK_BUTTON(w));
        if (label != NULL) {
            if (s_seen->len) g_string_append_c(s_seen, '|');
            g_string_append(s_seen, label);
            if (g_strcmp0(label, "OK") == 0) s_ok = w;
        }
    }
    for (GtkWidget *c = gtk_widget_get_first_child(w); c != NULL; c = gtk_widget_get_next_sibling(c)) collect(c);
}

static gboolean answer(gpointer data) {
    (void)data;
    GListModel *tops = gtk_window_get_toplevels();
    for (guint i = 0; i < g_list_model_get_n_items(tops); i++) {
        GtkWidget *w = g_list_model_get_item(tops, i);
        if (gtk_widget_get_visible(w)) collect(w);
        g_object_unref(w);
    }
    if (s_ok != NULL) gtk_widget_activate(s_ok);
    return G_SOURCE_REMOVE;
}

void elAnswerAfter(int ms) {
    s_seen = g_string_new("");
    g_timeout_add((guint)ms, answer, NULL);
}

const char *elSeen(void) { return s_seen->str; }
