#import <Cocoa/Cocoa.h>
#include "imageCursorMacos.h"

static NSView *contentHost(NSView *v) {
    if ([NSStringFromClass(v.class) isEqualToString:@"IonContentHost"]) return v;
    for (NSView *sub in v.subviews) {
        NSView *h = contentHost(sub);
        if (h != nil) return h;
    }
    return nil;
}

static NSCursor *imageCursor(void *root) {
    NSView *h = contentHost((__bridge NSView *)root);
    return h == nil ? nil : [h valueForKey:@"imageCursor"];
}

static NSString *s_described = @"";

const char *icDescribe(void *root, int px, int py) {
    NSCursor *c = imageCursor(root);
    if (c == nil) return "none";
    NSBitmapImageRep *rep = nil;
    for (NSImageRep *r in c.image.representations) if ([r isKindOfClass:[NSBitmapImageRep class]]) rep = (NSBitmapImageRep *)r;
    NSUInteger p[4] = {0, 0, 0, 0};
    if (rep != nil) [rep getPixel:p atX:px y:py];
    s_described = [NSString stringWithFormat:@"%gx%gpt %ldx%ldpx hot=%g,%g px(%d,%d)=%lu,%lu,%lu,%lu",
        c.image.size.width, c.image.size.height, (long)rep.pixelsWide, (long)rep.pixelsHigh,
        c.hotSpot.x, c.hotSpot.y, px, py, (unsigned long)p[0], (unsigned long)p[1], (unsigned long)p[2], (unsigned long)p[3]];
    return s_described.UTF8String;
}

int icCurrentIsImage(void *root) {
    NSCursor *c = imageCursor(root);
    if (c == nil) return -1;
    NSWindow *w = ((__bridge NSView *)root).window;
    [NSApp activateIgnoringOtherApps:YES];
    [w makeKeyAndOrderFront:nil];
    NSRect f = w.frame;
    CGFloat top = NSMaxY(NSScreen.screens.firstObject.frame);
    CGWarpMouseCursorPosition(CGPointMake(NSMidX(f), top - NSMidY(f)));
    [w invalidateCursorRectsForView:contentHost((__bridge NSView *)root)];
    return NSCursor.currentCursor == c ? 1 : 0;
}
