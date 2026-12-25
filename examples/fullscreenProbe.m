#import <Cocoa/Cocoa.h>
#include "fullscreenProbe.h"

void *ionWindowRoot(int id);

static NSWindow *windowOf(int id) { return ((__bridge NSView *)ionWindowRoot(id)).window; }

int fpCoversMonitor(int window) {
    NSWindow *w = windowOf(window);
    NSRect screen = w.screen.frame;
    // A window in a Space stops a point below the camera housing.
    if (w.screen.safeAreaInsets.top > 0) screen.size.height -= w.screen.safeAreaInsets.top + 1;
    return (w.styleMask & NSWindowStyleMaskFullScreen) && NSContainsRect(w.frame, screen) &&
           NSEqualSizes(w.contentView.frame.size, w.frame.size);
}

const char *fpFrames(int window) {
    NSWindow *w = windowOf(window);
    return [NSString stringWithFormat:@"window %@, content %@, screen %@, housing %g", NSStringFromRect(w.frame),
            NSStringFromSize(w.contentView.frame.size), NSStringFromRect(w.screen.frame), w.screen.safeAreaInsets.top].UTF8String;
}

int fpFramed(int window) {
    NSWindowStyleMask m = windowOf(window).styleMask;
    return (m & NSWindowStyleMaskTitled) && (m & NSWindowStyleMaskFullSizeContentView) && !(m & NSWindowStyleMaskFullScreen);
}

int fpMaximized(int window) { return windowOf(window).isZoomed; }
int fpVisible(int window) { return windowOf(window).isVisible; }

int fpContentHasKeys(int window) {
    return [NSStringFromClass([windowOf(window).firstResponder class]) isEqualToString:@"IonContentHost"];
}

int fpUserEnters(int window) {
    [windowOf(window) toggleFullScreen:nil];
    return 1;
}

int fpShellMoves(int window) { (void)window; return 0; }
