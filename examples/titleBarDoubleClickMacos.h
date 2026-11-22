#ifndef ION_EXAMPLE_TITLE_BAR_DOUBLE_CLICK_MACOS_H
#define ION_EXAMPLE_TITLE_BAR_DOUBLE_CLICK_MACOS_H

// For examples/titleBarDoubleClickMacos.ms. dcBind takes a window's compositor root; the getters
// read its NSWindow back. dcSetAction puts AppleActionOnDoubleClick in this process's argument
// domain (in memory, the user's setting untouched); an empty string leaves it unset.
void dcBind(void *root);
void dcSetAction(const char *action);
int  dcZoomed(void);
int  dcMinimized(void);
void dcRestore(void);
// 1 when the window's frame is the screen's visible frame, as Fill leaves it.
int  dcFillsScreen(void);
int  dcHasFill(void);

#endif
