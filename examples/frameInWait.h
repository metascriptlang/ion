#ifndef ION_EXAMPLE_FRAME_IN_WAIT_H
#define ION_EXAMPLE_FRAME_IN_WAIT_H

// After `ms`, asks for a frame of the window from the platform's own loop, where ionPollEvent waits.
void fwAskLater(int window, int ms);
double fwAskedMs(void);

#endif
