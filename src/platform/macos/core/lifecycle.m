// Ion macOS — process lifecycle: SDL init/quit + URL handler install.

#import "../state.h"
#import "../../bridge.h"
#import "../internal.h"

int ionInit(void) {
    static int s_initialized;
    if (s_initialized) return 1;
    // SDL otherwise sends SDL_EVENT_QUIT behind a close request on the last window, also one the app holds.
    SDL_SetHint(SDL_HINT_QUIT_ON_LAST_WINDOW_CLOSE, "0");
    // SDL's default takes the menu bar away from a Space the app asked for and keeps it in one the user asked for.
    SDL_SetHint(SDL_HINT_VIDEO_MAC_FULLSCREEN_MENU_VISIBILITY, "1");
    if (!SDL_Init(SDL_INIT_VIDEO)) return 0;
    s_initialized = 1;
    // Install AFTER SDL_Init so SDL's NSApp delegate setup doesn't override us.
    // Cold-start URLs survive: the kAEGetURL AppleEvent sits in the queue until
    // the first SDL_WaitEventTimeout pumps the Cocoa run loop, by which time
    // our handler is registered.
    ionInstallURLHandler();
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    NSDictionary<NSNotificationName, NSString *> *messages = @{
        NSApplicationDidBecomeActiveNotification: @"app.active",
        NSApplicationDidResignActiveNotification: @"app.inactive",
        NSApplicationDidHideNotification: @"app.hidden",
        NSApplicationDidUnhideNotification: @"app.shown",
    };
    for (NSNotificationName name in messages) {
        NSString *message = messages[name];
        [center addObserverForName:name object:NSApp queue:nil usingBlock:^(NSNotification *note) {
            (void)note;
            ionEnqueueMessage(message, @"");
        }];
    }
    return 1;
}

int ionRequestX11(void) {
    return 0;
}

// LaunchServices starts one instance of a bundle and delivers later URLs to it.
int ionRequestSingleInstance(void) {
    return 1;
}

void ionQuit(void) {
    SDL_Quit();
}
