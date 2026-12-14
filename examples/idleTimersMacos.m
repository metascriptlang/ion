#import <Cocoa/Cocoa.h>
#include "idleTimersMacos.h"

void itHide(void) { [NSApp hide:nil]; }

static id<NSObject> s_activity;

void itHoldActivity(void) {
    s_activity = [NSProcessInfo.processInfo beginActivityWithOptions:NSActivityUserInitiated reason:@"idleTimersMacos"];
}
