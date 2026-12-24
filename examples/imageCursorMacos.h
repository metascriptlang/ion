#ifndef ION_EXAMPLE_IMAGE_CURSOR_MACOS_H
#define ION_EXAMPLE_IMAGE_CURSOR_MACOS_H

// The image cursor of the content host under `root` (windowRoot) as
// "<w>x<h>pt <pw>x<ph>px hot=<x>,<y> px(<x>,<y>)=<r>,<g>,<b>,<a>", or "none".
const char *icDescribe(void *root, int px, int py);
// The shape the content host under `root` registers for its cursor rect: "arrow", "openHand",
// "closedHand", "operationNotAllowed" or "other".
const char *icShape(void *root);
// Moves the pointer to the centre of root's window and returns 1 when NSCursor.currentCursor is
// then the host's image cursor, 0 when not, -1 when there is none.
int icCurrentIsImage(void *root);

#endif
