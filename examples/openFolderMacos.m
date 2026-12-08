#import <Cocoa/Cocoa.h>
#include "openFolderMacos.h"

static NSString *s_seen = @"";

void ofInspectAfter(int ms, int cancel) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)ms * NSEC_PER_MSEC), dispatch_get_main_queue(), ^{
        NSWindow *m = NSApp.modalWindow;
        if (![m isKindOfClass:[NSOpenPanel class]]) {
            s_seen = m == nil ? @"no modal window" : NSStringFromClass(m.class);
            if (m != nil) [NSApp abortModal];
            return;
        }
        NSOpenPanel *p = (NSOpenPanel *)m;
        s_seen = [NSString stringWithFormat:@"NSOpenPanel prompt=%@ files=%d dirs=%d create=%d",
                  p.prompt, p.canChooseFiles, p.canChooseDirectories, p.canCreateDirectories];
        if (cancel) [p cancel:nil];
    });
}

const char *ofSeen(void) { return s_seen.UTF8String; }
