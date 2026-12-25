#ifndef ION_EXAMPLE_FULLSCREEN_PROBE_H
#define ION_EXAMPLE_FULLSCREEN_PROBE_H

// Native readbacks for examples/fullscreen.ms: .m on macOS, Windows.c, Linux.c.
int fpCoversMonitor(int window);
// What fpCoversMonitor compared, for the log.
const char *fpFrames(int window);
// A titled window with its frame, as created.
int fpFramed(int window);
int fpMaximized(int window);
int fpVisible(int window);
// The content still takes the keys once its window is the key window.
int fpContentHasKeys(int window);
// What the user does without the app: the green button on macOS, a move of the window by the shell on
// Windows. 0 where the platform gives the probe neither.
int fpUserEnters(int window);
int fpShellMoves(int window);

#endif
