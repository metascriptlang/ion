#ifndef ION_EXAMPLE_TITLE_BAR_LINUX_H
#define ION_EXAMPLE_TITLE_BAR_LINUX_H

void tlBind(void *root);
// The content's top-left inside the window (without the shadow), its size, and the shadow's width.
int tlRootX(void);
int tlRootY(void);
int tlRootW(void);
int tlRootH(void);
int tlWindowH(void);
int tlShadow(void);
int tlHasClass(const char *name);
int tlIsWayland(void);
// The X11 content window's box against the content widget's place on its surface: 1 equal, 0 not.
int tlContentPlaced(long long xid);
void tlDoubleClickSetting(const char *action);
// KWin's fake_input, for the pointer of the KWin that runs the probe; 0 when it is not offered. KWin
// offers it to anyone only under KWIN_WAYLAND_NO_PERMISSION_CHECKS=1, which no desktop session sets.
int tlFakePointer(void);
// Screen position; button 0 moves only, 1 then presses, 2 then releases.
void tlPointer(int x, int y, int button);
void tlPointerBy(int dx, int dy);
void tlPrimary(int down);
// One notch of a wheel, away from the user: XWayland counts 10 of the axis as one.
void tlWheelUp(void);

#endif
