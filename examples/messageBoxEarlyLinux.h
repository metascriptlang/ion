#ifndef ION_EXAMPLE_MESSAGE_BOX_EARLY_LINUX_H
#define ION_EXAMPLE_MESSAGE_BOX_EARLY_LINUX_H

// For examples/messageBoxEarlyLinux.ms. After ms, records the button labels of every visible
// toplevel ("|"-joined, "" when none is up) and activates the one labelled OK.
void elAnswerAfter(int ms);
const char *elSeen(void);

#endif
