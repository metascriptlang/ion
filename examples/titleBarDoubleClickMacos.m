#import <Cocoa/Cocoa.h>
#include "titleBarDoubleClickMacos.h"

static NSWindow *s_window;

void dcBind(void *root) { s_window = ((__bridge NSView *)root).window; }

void dcSetAction(const char *action) {
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSMutableDictionary *args = [[d volatileDomainForName:NSArgumentDomain] mutableCopy] ?: [NSMutableDictionary new];
    if (action[0] == 0) [args removeObjectForKey:@"AppleActionOnDoubleClick"];
    else args[@"AppleActionOnDoubleClick"] = @(action);
    [d removeVolatileDomainForName:NSArgumentDomain];
    [d setVolatileDomain:args forName:NSArgumentDomain];
}

int dcZoomed(void) { return s_window.isZoomed; }
int dcMinimized(void) { return s_window.isMiniaturized; }
void dcRestore(void) { [s_window deminiaturize:nil]; }
int dcHasFill(void) { return [s_window respondsToSelector:NSSelectorFromString(@"_zoomFill:")]; }

int dcFillsScreen(void) {
    NSRect f = s_window.frame, v = s_window.screen.visibleFrame;
    return fabs(f.origin.x - v.origin.x) < 2 && fabs(f.origin.y - v.origin.y) < 2
        && fabs(f.size.width - v.size.width) < 2 && fabs(f.size.height - v.size.height) < 2;
}
