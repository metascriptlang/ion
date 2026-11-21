#ifndef ION_EXAMPLE_TITLE_BAR_MACOS_H
#define ION_EXAMPLE_TITLE_BAR_MACOS_H

// For examples/titleBarMacos.ms. tbBind takes a window's compositor root; the getters read its
// NSWindow back: 1 when the style mask has the full-size content view, the titlebar is
// transparent, the title is hidden, the three traffic lights show, and the root covers the
// whole window, titlebar strip included.
void tbBind(void *root);
int  tbFullSize(void);
int  tbTransparent(void);
int  tbTitleHidden(void);
int  tbButtonsShown(void);
int  tbRootCoversStrip(void);
// Posts a primary press at (x, yFromTop) in the window's points, a drag of dx to the right in
// 20 steps over 400 ms and a release, from another thread; tbMoved is how far the window's
// left edge moved, in points, once tbDone is nonzero.
void tbDrag(int x, int yFromTop, int dx);
// The same drag in the window tbBindStandard took (standard 1) or the bound one (0).
void tbDragIn(int standard, int x, int yFromTop, int dx);
void tbBindStandard(void *root);
// 1 while Ion holds a primary press in the bound window for startWindowDrag.
int  tbPrimaryHeld(void);
int  tbDone(void);
int  tbMoved(void);

#endif
