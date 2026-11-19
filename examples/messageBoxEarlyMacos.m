#import <Cocoa/Cocoa.h>
#include "messageBoxEarlyMacos.h"

static NSString *s_seen = @"";

static void collectButtons(NSView *v, NSMutableArray<NSString *> *out) {
    if ([v isKindOfClass:[NSButton class]] && ((NSButton *)v).title.length) [out addObject:((NSButton *)v).title];
    for (NSView *sub in v.subviews) collectButtons(sub, out);
}

void emAnswerAfter(int ms) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        NSWindow *m = NSApp.modalWindow;
        NSMutableArray<NSString *> *labels = [NSMutableArray array];
        if (m.isVisible) collectButtons(m.contentView, labels);
        s_seen = [labels componentsJoinedByString:@"|"];
        NSButton *ok = nil;
        NSMutableArray<NSView *> *stack = [NSMutableArray arrayWithObject:m.contentView ?: [NSView new]];
        while (stack.count && ok == nil) {
            NSView *v = stack.lastObject;
            [stack removeLastObject];
            if ([v isKindOfClass:[NSButton class]] && [((NSButton *)v).title isEqualToString:@"OK"]) ok = (NSButton *)v;
            [stack addObjectsFromArray:v.subviews];
        }
        if (ok != nil) [ok performClick:nil];
        else if (m != nil) [NSApp abortModal];
    });
}

const char *emSeen(void) { return s_seen.UTF8String; }

void emPostActive(void) {
    [NSNotificationCenter.defaultCenter postNotificationName:NSApplicationDidBecomeActiveNotification object:NSApp];
}
