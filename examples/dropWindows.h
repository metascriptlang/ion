#ifndef ION_EXAMPLE_DROP_WINDOWS_H
#define ION_EXAMPLE_DROP_WINDOWS_H

// For examples/dropWindows.ms. dwBind takes an Ion window id and finds the IDropTarget Ion
// registered on its HWND. dwDropFiles and dwDropText hand that target DragEnter and Drop at
// (x, y) in client pixels with a shell data object holding CF_HDROP (UTF-8 paths separated by
// '\n') or CF_UNICODETEXT, as Explorer or a browser hands it; they return the drop effect.
int dwBind(int window);
int dwDropFiles(const char *paths, int x, int y);
int dwDropText(const char *text, int x, int y);

#endif
