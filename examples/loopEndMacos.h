#ifndef ION_EXAMPLE_LOOP_END_MACOS_H
#define ION_EXAMPLE_LOOP_END_MACOS_H

// For examples/loopEndMacos.ms: send this process a quit Apple Event, as `osascript -e 'quit app'`
// or a logout does; returns 0 when it could not be sent.
int leSendQuitAppleEvent(void);
// Sends this process SIGTERM, as `kill <pid>` does.
void leSendSigterm(void);
// This process's id, to compare with the sender a quit Apple Event names.
int lePid(void);

#endif
