#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#include "frameOnDemandMacos.h"

static int s_links, s_ticks;

static void wrap(Class c, SEL sel, id (^around)(IMP)) {
    Method m = class_getInstanceMethod(c, sel);
    method_setImplementation(m, imp_implementationWithBlock(around(method_getImplementation(m))));
}

void odCount(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        wrap(NSView.class, @selector(displayLinkWithTarget:selector:), ^id(IMP was) {
            return ^id(NSView *view, id target, SEL action) {
                s_links++;
                return ((id (*)(id, SEL, id, SEL))was)(view, @selector(displayLinkWithTarget:selector:), target, action);
            };
        });
        SEL tick = NSSelectorFromString(@"tick:");
        wrap(NSClassFromString(@"IonFrameTarget"), tick, ^id(IMP was) {
            return ^(id target, id link) {
                s_ticks++;
                ((void (*)(id, SEL, id))was)(target, tick, link);
            };
        });
    });
    s_links = s_ticks = 0;
}

int odLinks(void) { return s_links; }
int odTicks(void) { return s_ticks; }
int odHz(void) { return (int)NSScreen.mainScreen.maximumFramesPerSecond; }
