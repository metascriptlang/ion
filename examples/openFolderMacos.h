#ifndef ION_EXAMPLE_OPEN_FOLDER_MACOS_H
#define ION_EXAMPLE_OPEN_FOLDER_MACOS_H

// After `ms`, records the app's modal panel as "<class> prompt=<p> files=<0|1> dirs=<0|1> create=<0|1>"
// and, when `cancel` is 1, cancels it.
void ofInspectAfter(int ms, int cancel);
const char *ofSeen(void);

#endif
