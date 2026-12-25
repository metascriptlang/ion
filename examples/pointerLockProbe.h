#ifndef ION_EXAMPLE_POINTER_LOCK_PROBE_H
#define ION_EXAMPLE_POINTER_LOCK_PROBE_H

// The cursor itself for examples/pointerLockCheck.ms: .m on macOS, Windows.c, Linux.c. Points are pixels of
// the screen. Windows moves the real cursor (SendInput) and Linux the one of the KWin that runs the probe
// (fake_input); macOS gives no program the cursor without a permission, so there the events are posted to
// the app's own queue with the movement a device would have put in them.
int ppReady(int window);
int ppCursorX(void);
int ppCursorY(void);
// 1 hidden, 0 shown, -1 when the platform does not say.
int ppCursorHidden(void);
// The cursor to a point of the window's content.
void ppPlace(int window, int x, int y);
void ppMoveBy(int window, int dx, int dy);
// What a device that moved the cursor by `step` through ppMoveBy has counted.
int ppCounted(int step);
void ppPrimary(int window, int down);
// One notch away from the user, over a point of the content.
void ppWheelUp(int window);

#endif
