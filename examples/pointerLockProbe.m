#import <Cocoa/Cocoa.h>
#include "pointerLockProbe.h"

void *ionWindowRoot(int id);

static NSPoint s_at;

// Another number than the accelerated one, so that the check can tell them apart.
int ppCounted(int step) { return step * 3; }

static NSWindow *windowOf(int id) { return ((__bridge NSView *)ionWindowRoot(id)).window; }

static CGPoint cursor(void) {
    CGEventRef e = CGEventCreate(NULL);
    CGPoint p = CGEventGetLocation(e);
    CFRelease(e);
    return p;
}

int ppReady(int window) {
    [NSApp activateIgnoringOtherApps:YES];
    [windowOf(window) makeKeyAndOrderFront:nil];
    return 1;
}

int ppCursorX(void) { return (int)lround(cursor().x); }
int ppCursorY(void) { return (int)lround(cursor().y); }

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
int ppCursorHidden(void) { return !CGCursorIsVisible(); }
#pragma clang diagnostic pop

static void postMouse(int window, NSEventType type, CGEventType cg, int dx, int dy) {
    NSWindow *w = windowOf(window);
    NSEvent *e = [NSEvent mouseEventWithType:type location:s_at modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                                windowNumber:w.windowNumber context:nil eventNumber:0 clickCount:1 pressure:0];
    CGEventRef c = CGEventCreateCopy(e.CGEvent);
    CGEventSetType(c, cg);
    CGEventSetIntegerValueField(c, kCGMouseEventDeltaX, dx);
    CGEventSetIntegerValueField(c, kCGMouseEventDeltaY, dy);
    CGEventSetDoubleValueField(c, kCGEventUnacceleratedPointerMovementX, ppCounted(dx));
    CGEventSetDoubleValueField(c, kCGEventUnacceleratedPointerMovementY, ppCounted(dy));
    [NSApp postEvent:[NSEvent eventWithCGEvent:c] atStart:NO];
    CFRelease(c);
}

void ppPlace(int window, int x, int y) {
    NSWindow *w = windowOf(window);
    NSView *content = w.contentView;
    CGFloat scale = w.backingScaleFactor;
    NSPoint p = NSMakePoint(x / scale, content.isFlipped ? y / scale : NSHeight(content.bounds) - y / scale);
    s_at = [content convertPoint:p toView:nil];
    NSPoint screen = [w convertPointToScreen:s_at];
    CGWarpMouseCursorPosition(CGPointMake(screen.x, NSHeight(NSScreen.screens[0].frame) - screen.y));
    CGAssociateMouseAndMouseCursorPosition(true);
    postMouse(window, NSEventTypeMouseMoved, kCGEventMouseMoved, 0, 0);
}

void ppMoveBy(int window, int dx, int dy) {
    if (!ppCursorHidden()) {
        s_at.x += dx;
        s_at.y -= dy;
    }
    postMouse(window, NSEventTypeMouseMoved, kCGEventMouseMoved, dx, dy);
}

void ppPrimary(int window, int down) {
    postMouse(window, down ? NSEventTypeLeftMouseDown : NSEventTypeLeftMouseUp, down ? kCGEventLeftMouseDown : kCGEventLeftMouseUp, 0, 0);
}

void ipScroll(void *root, int x, int y, int unitPixels, int down, int right, int mods);
void ppWheelUp(int window) { ipScroll(ionWindowRoot(window), 100, 75, 0, -1, 0, 0); }
