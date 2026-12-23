#ifndef ION_EXAMPLE_TITLE_BAR_WINDOWS_H
#define ION_EXAMPLE_TITLE_BAR_WINDOWS_H

// Screen pixels between the window's rectangle and its client area: 0 left, 1 top, 2 right, 3 bottom.
int tbGap(int window, int side);
int tbClientWidth(int window);
int tbClientHeight(int window);
int tbX(int window);
int tbY(int window);
int tbDpi(int window);
// WM_NCHITTEST at a logical point of the client area.
int tbHit(int window, int x, int y);
int tbClientIsMonitor(int window);
// Whether the window lies over the middle of its monitor's bottom edge, where the taskbar is.
int tbCoversTaskbar(int window);
int tbClientIsWorkArea(int window);
int tbWorkWidth(int window);
// Real input: the pointer to a logical point of the client area, then button 0 none, 1 press, 2 release.
void tbPointer(int window, int x, int y, int button);
// Real input: the pointer by dx, dy screen pixels, then the same button.
void tbPointerBy(int dx, int dy, int button);
void tbSnapLeft(void);
void tbEscape(void);
// The pointer's distance below the window's top edge, in screen pixels.
int tbPointerBelowTop(int window);
int tbForeground(int window);
int tbScreenshot(const char *path);
void tbKeepPointer(void);
void tbRestorePointer(void);

#endif
