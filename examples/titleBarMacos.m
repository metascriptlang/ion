#import <Cocoa/Cocoa.h>
#include "titleBarMacos.h"

#include <stdatomic.h>
#include <unistd.h>

static NSWindow *s_window;
static NSView *s_root;
static atomic_int s_done, s_moved;

void tbBind(void *root) {
    s_root = (__bridge NSView *)root;
    s_window = s_root.window;
}

int tbFullSize(void) { return (s_window.styleMask & NSWindowStyleMaskFullSizeContentView) != 0; }
int tbTransparent(void) { return s_window.titlebarAppearsTransparent; }
int tbTitleHidden(void) { return s_window.titleVisibility == NSWindowTitleHidden; }

int tbButtonsShown(void) {
    NSWindowButton kinds[] = {NSWindowCloseButton, NSWindowMiniaturizeButton, NSWindowZoomButton};
    for (int i = 0; i < 3; i++) {
        NSButton *b = [s_window standardWindowButton:kinds[i]];
        if (b == nil || b.hidden || b.window != s_window) return 0;
    }
    return 1;
}

int tbRootCoversStrip(void) {
    NSRect inWindow = [s_root convertRect:s_root.bounds toView:nil];
    return fabs(NSMaxY(inWindow) - NSHeight(s_window.contentView.frame)) < 0.5
        && NSHeight(s_window.contentView.frame) > NSHeight(s_window.contentLayoutRect);
}

static double leftEdge(void) {
    CGWindowID wid = (CGWindowID)s_window.windowNumber;
    CFArrayRef list = CGWindowListCopyWindowInfo(kCGWindowListOptionIncludingWindow, wid);
    double x = 0;
    if (list != NULL && CFArrayGetCount(list) > 0) {
        NSDictionary *info = (__bridge NSDictionary *)CFArrayGetValueAtIndex(list, 0);
        CGRect r;
        CGRectMakeWithDictionaryRepresentation((__bridge CFDictionaryRef)info[(id)kCGWindowBounds], &r);
        x = r.origin.x;
    }
    if (list != NULL) CFRelease(list);
    return x;
}

static NSEvent *mouse(NSEventType type, NSPoint at, NSInteger windowNumber) {
    return [NSEvent mouseEventWithType:type location:at modifierFlags:0
                             timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:windowNumber context:nil eventNumber:0
                            clickCount:1 pressure:type == NSEventTypeLeftMouseUp ? 0.0f : 1.0f];
}

void tbDrag(int x, int yFromTop, int dx) {
    atomic_store(&s_done, 0);
    __block NSPoint at;
    __block NSInteger number;
    dispatch_sync(dispatch_get_main_queue(), ^{
        [NSApp activateIgnoringOtherApps:YES];
        [s_window makeKeyAndOrderFront:nil];
        at = NSMakePoint(x, NSHeight(s_window.contentView.frame) - yFromTop);
        number = s_window.windowNumber;
    });
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        double before = leftEdge();
        [NSApp postEvent:mouse(NSEventTypeLeftMouseDown, at, number) atStart:NO];
        usleep(150000);
        for (int i = 1; i <= 20; i++) {
            usleep(20000);
            [NSApp postEvent:mouse(NSEventTypeLeftMouseDragged, NSMakePoint(at.x + dx * i / 20.0, at.y), number) atStart:NO];
        }
        [NSApp postEvent:mouse(NSEventTypeLeftMouseUp, NSMakePoint(at.x + dx, at.y), number) atStart:NO];
        usleep(300000);
        atomic_store(&s_moved, (int)lround(leftEdge() - before));
        atomic_store(&s_done, 1);
    });
}

int tbDone(void) { return atomic_load(&s_done); }
int tbMoved(void) { return atomic_load(&s_moved); }
