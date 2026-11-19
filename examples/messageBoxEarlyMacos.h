#ifndef ION_EXAMPLE_MESSAGE_BOX_EARLY_MACOS_H
#define ION_EXAMPLE_MESSAGE_BOX_EARLY_MACOS_H

// For examples/messageBoxEarlyMacos.ms. After ms, records the modal window's button titles
// ("|"-joined, "" when no alert is up) and clicks OK, or aborts the modal session without one.
void emAnswerAfter(int ms);
const char *emSeen(void);
// Posts NSApplicationDidBecomeActiveNotification for NSApp, as AppKit does on activation.
void emPostActive(void);

#endif
