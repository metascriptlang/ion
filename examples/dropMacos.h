#ifndef ION_EXAMPLE_DROP_MACOS_H
#define ION_EXAMPLE_DROP_MACOS_H

// For examples/dropMacos.ms. dpBind takes a window's compositor root. dpDropFiles and dpDropText
// hand its NSWindow a drop at (x, yFromTop) in points through performDragOperation:, with a
// private pasteboard holding file URLs (paths separated by '\n') or a string, as a drag from
// Finder or a browser leaves it; they return what performDragOperation: returned.
void   dpBind(void *root);
// 1 while SDL posts file and text drops, the condition under which it registers its windows for
// dragged file URLs and UTF-8 text (SDL_video.c IsAcceptingDragAndDrop).
int    dpAcceptsFiles(void);
int    dpDropFiles(const char *paths, double x, double yFromTop);
int    dpDropText(const char *text, double x, double yFromTop);
double dpScale(void);

#endif
