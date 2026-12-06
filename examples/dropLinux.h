#ifndef ION_EXAMPLE_DROP_LINUX_H
#define ION_EXAMPLE_DROP_LINUX_H

// For examples/dropLinux.ms. dlBind takes a window's compositor root. Each dl*Drop emits "drop"
// on the root's GtkDropTarget with the value GTK hands it for a drag from a file manager
// (local files, paths separated by '\n'), a browser link (a non-local URI) or text, at (x, y)
// in logical pixels, and returns what the handler returned.
void   dlBind(void *root);
int    dlHasTarget(void);
int    dlDropFiles(const char *paths, double x, double y);
int    dlDropUri(const char *uri, double x, double y);
int    dlDropText(const char *text, double x, double y);
double dlScale(void);

#endif
