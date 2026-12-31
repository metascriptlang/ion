// Ion macOS — window lifecycle: create, close, resource path lookup.


#import "../state.h"
#import <QuartzCore/QuartzCore.h>
#import "../../bridge.h"
#import "../internal.h"
#include "../../common/frameClock.h"
#include "../../common/windowEvents.h"
#include "../../common/webviewRegistry.h"
#include "../../common/windowRegistry.h"
#include "../../common/windowFrame.h"

#include <math.h>
#include <objc/runtime.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// NSPanel without a title bar does not become key unless asked (Ghostty QuickTerminalWindow).
@interface IonPanel : NSPanel
@end

@interface NSWindow (IonZoomFill)
- (void)_zoomFill:(id)sender;
@end

@implementation IonPanel
- (BOOL)canBecomeKeyWindow  { return YES; }
- (BOOL)canBecomeMainWindow { return YES; }
@end

// WebKit gives the menu a key the page left only after a command reaches the responder it appends to the
// chain (WebViewImpl.mm WKResponderChainSink); SDL's window listener, the last one before it, drops them all.
static void passCommandsOn(NSWindow *window) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        IMP pass = imp_implementationWithBlock(^(NSResponder *listener, SEL command) {
            [listener.nextResponder doCommandBySelector:command];
        });
        class_replaceMethod([window.nextResponder class], @selector(doCommandBySelector:), pass, "v@::");
    });
}

static void leftFullscreen(IonWindowId winId);

static const char kMainLabel[] = "main";
static int s_hadWindow;

static void teardownWindow(IonMacWindowState *st) {
    if (!st) return;
    if (st->host) {
        ionMacFrameDetach(st->host);
        ionContentHostDestroy(st->host);
        st->host = nil;
    }
    [st->background removeFromSuperlayer];
    st->background = nil;
    st->nsWindow = nil;
    if (st->sdlWindow) {
        SDL_DestroyWindow(st->sdlWindow);
        st->sdlWindow = NULL;
    }
    // SDL leaves a window it wrapped open (SDL_WINDOW_EXTERNAL).
    [st->panel close];
    st->panel = nil;
}

// Electron's ElectronNSPanel and Ghostty's QuickTerminalWindow: a non-activating panel at the
// floating level that joins every Space, a fullscreen one too; SDL wraps it.
static SDL_Window *createPanel(IonMacWindowState *st, const char *title, int width, int height, int flags, Uint32 sdlFlags) {
    NSWindowStyleMask style = NSWindowStyleMaskNonactivatingPanel;
    if (flags & ION_WIN_DECORATIONS) style |= NSWindowStyleMaskTitled | NSWindowStyleMaskClosable;
    if (flags & ION_WIN_RESIZABLE)   style |= NSWindowStyleMaskResizable;
    IonPanel *panel = [[IonPanel alloc] initWithContentRect:NSMakeRect(0, 0, width, height)
                                                  styleMask:style
                                                    backing:NSBackingStoreBuffered
                                                      defer:NO];
    panel.floatingPanel = YES;
    panel.hidesOnDeactivate = NO;
    panel.releasedWhenClosed = NO;
    panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    if (title) panel.title = [NSString stringWithUTF8String:title] ?: @"";
    [panel center];
    SDL_PropertiesID props = SDL_CreateProperties();
    SDL_SetPointerProperty(props, SDL_PROP_WINDOW_CREATE_COCOA_WINDOW_POINTER, (__bridge void *)panel);
    SDL_SetNumberProperty(props, SDL_PROP_WINDOW_CREATE_FLAGS_NUMBER, sdlFlags);
    SDL_Window *window = SDL_CreateWindowWithProperties(props);
    SDL_DestroyProperties(props);
    if (window != NULL) st->panel = panel;
    return window;
}

// SDL rewrites the style mask from its own flags (SDL_SetWindowBordered), which drops the full-size
// content view, so every Ion call that goes through SDL's style applies the overlay again.
static void applyTitleBar(IonMacWindowState *st) {
    NSWindow *w = st->nsWindow;
    if (!st->titleBarOverlay || !(w.styleMask & NSWindowStyleMaskTitled)) return;
    w.styleMask |= NSWindowStyleMaskFullSizeContentView;
    w.titlebarAppearsTransparent = YES;
    w.titleVisibility = NSWindowTitleHidden;
}

static void syncMainGlobals(IonMacWindowState *st) {
    s_sdlWindow = st ? st->sdlWindow : NULL;
    s_nsWindow  = st ? st->nsWindow : nil;
}

IonWindowId ionCreateWindow(const char *label, const char *title,
                            int width, int height, int flags) {
    IonWindowId winId = ion_registry_alloc(label);
    if (winId == ION_WINDOW_INVALID) return ION_WINDOW_INVALID;

    IonMacWindowState *st = (IonMacWindowState *)calloc(1, sizeof(IonMacWindowState));
    if (!st) {
        ion_registry_free(winId);
        return ION_WINDOW_INVALID;
    }

    NSString *appName = (title && title[0])
        ? [NSString stringWithUTF8String:title]
        : @"ion";

    Uint32 sdlFlags = 0;
    if (flags & ION_WIN_RESIZABLE)     sdlFlags |= SDL_WINDOW_RESIZABLE;
    if (flags & ION_WIN_ALWAYS_ON_TOP) sdlFlags |= SDL_WINDOW_ALWAYS_ON_TOP;
    if (flags & ION_WIN_TRANSPARENT)   sdlFlags |= SDL_WINDOW_TRANSPARENT;
    if (!(flags & ION_WIN_DECORATIONS)) sdlFlags |= SDL_WINDOW_BORDERLESS;
    if (!(flags & ION_WIN_VISIBLE))     sdlFlags |= SDL_WINDOW_HIDDEN;

    st->sdlWindow = (flags & ION_WIN_PANEL)
        ? createPanel(st, title, width > 0 ? width : 1280, height > 0 ? height : 720, flags, sdlFlags)
        : SDL_CreateWindow(title ? title : "ion",
                           width  > 0 ? width  : 1280,
                           height > 0 ? height : 720,
                           sdlFlags);
    if (st->sdlWindow == NULL) {
        free(st);
        ion_registry_free(winId);
        return ION_WINDOW_INVALID;
    }

    // Build menu only once (first window). SDL would otherwise set its own
    // main menu each time, clobbering ours.
    if (!s_hadWindow) ionEnsureMenu(appName);

    SDL_PropertiesID props = SDL_GetWindowProperties(st->sdlWindow);
    void *winPtr = SDL_GetPointerProperty(props, SDL_PROP_WINDOW_COCOA_WINDOW_POINTER, NULL);
    if (winPtr == NULL) {
        SDL_DestroyWindow(st->sdlWindow);
        free(st);
        ion_registry_free(winId);
        return ION_WINDOW_INVALID;
    }
    st->nsWindow = (__bridge NSWindow *)winPtr;
    st->nsWindow.acceptsMouseMovedEvents = YES;
    st->titleBarOverlay = (flags & ION_WIN_TITLEBAR_OVERLAY) != 0;
    applyTitleBar(st);
    passCommandsOn(st->nsWindow);
    [NSNotificationCenter.defaultCenter addObserverForName:NSWindowDidExitFullScreenNotification object:st->nsWindow queue:nil
                                                usingBlock:^(NSNotification *n) { leftFullscreen(winId); }];
    st->host = ionContentHostCreate(winId, st->nsWindow);

    IonWindowSlot *slot = ion_registry_get(winId);
    slot->platformState = st;
    ion_frame_window_open(winId);
    ionSyncFrameState(winId);
    ionMacNoteFrame(winId);
    s_hadWindow = 1;

    if (strcmp(label, kMainLabel) == 0) syncMainGlobals(st);

    return winId;
}

void ionCloseWindow(IonWindowId winId) {
    IonWindowSlot *slot = ion_registry_get(winId);
    if (!slot || !slot->platformState) return;
    IonMacWindowState *st = (IonMacWindowState *)slot->platformState;
    int isMain = (strcmp(slot->label, kMainLabel) == 0);

    for (int wv = ion_webview_next(-1); wv != ION_WEBVIEW_INVALID; wv = ion_webview_next(wv)) {
        if (ion_webview_get(wv)->window == winId) ionWebviewRelease(wv);
    }

    ion_frame_window_close(winId);
    teardownWindow(st);
    free(st);
    slot->platformState = NULL;
    slot->closed = 1;
    ion_wevt_push(winId, ION_EVT_DESTROYED);

    if (isMain) syncMainGlobals(NULL);
}

// A destroyed window's registry slot stays until the loop has read its DESTROYED event,
// so the label lookup for that event still resolves.
void ionMacReleaseDestroyed(IonWindowId winId) {
    IonWindowSlot *slot = ion_registry_get(winId);
    if (slot && !slot->platformState) ion_registry_free(winId);
}

int ionMacAllWindowsClosed(void) {
    return s_hadWindow && ionWindowCount() == 0;
}

int ionWindowCount(void) {
    int n = 0;
    for (IonWindowId i = ion_registry_next(ION_WINDOW_INVALID); i != ION_WINDOW_INVALID; i = ion_registry_next(i)) {
        if (ionMacWindowState(i)) n++;
    }
    return n;
}

void ionSyncFrameState(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || !st->sdlWindow) return;
    SDL_WindowFlags f = SDL_GetWindowFlags(st->sdlWindow);
    int visible = !(f & (SDL_WINDOW_HIDDEN | SDL_WINDOW_MINIMIZED | SDL_WINDOW_OCCLUDED));
    ion_frame_window_state(winId, (f & SDL_WINDOW_INPUT_FOCUS) != 0, visible);
}

// ---- Bundle resource path --------------------------------------------------

msString ionResourcePath(void) {
    NSString *path = [[NSBundle mainBundle] resourcePath];
    // Unbundled dev binary: NSBundle returns the binary's dir, not a
    // real Resources/. Detect by suffix; fall back to empty.
    return [path hasSuffix:@"/Contents/Resources"] ? nsStringToMs(path) : MS_EMPTY_STRING;
}

void *ionWindowDevice(IonWindowId winId) {
    (void)winId;
    return NULL;
}

void *ionWindowRoot(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    return st && st->nsWindow ? (__bridge void *)[st->nsWindow contentView] : NULL;
}

int64_t ionWindowContentXid(IonWindowId winId) {
    (void)winId;
    return 0;
}

void ionWindowCommit(IonWindowId winId) {
    (void)winId;
}

void ionWindowFocusContent(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (st && st->host) [st->nsWindow makeFirstResponder:st->host];
}

void ionWindowSetImeRect(IonWindowId winId, int x, int y, int w, int h) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (st && st->host) ionContentHostSetImeRect(st->host, x, y, w, h);
}

void ionWindowSetTextInput(IonWindowId winId, int on) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (st && st->host) ionContentHostSetTextInput(st->host, on != 0);
}

void ionWindowSetCursor(IonWindowId winId, int cursor) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (st && st->host) ionContentHostSetCursor(st->host, cursor);
}

static NSCursor *s_imageCursors[ION_CURSOR_IMAGES];
static int s_imageCursorCount = 0;

// The bitmap is width x height pixels and the image width x height points, so a Retina screen
// scales it as it scales the rest of the window (winit's CustomCursor does the same).
int ionCursorCreate(const uint8_t *rgba, int width, int height, int hotX, int hotY) {
    if (s_imageCursorCount >= ION_CURSOR_IMAGES) return -2;
    NSBitmapImageRep *rep = [[NSBitmapImageRep alloc]
        initWithBitmapDataPlanes:NULL pixelsWide:width pixelsHigh:height bitsPerSample:8 samplesPerPixel:4
        hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace
        bitmapFormat:NSBitmapFormatAlphaNonpremultiplied bytesPerRow:width * 4 bitsPerPixel:32];
    if (rep == nil) return -1;
    memcpy(rep.bitmapData, rgba, (size_t)width * (size_t)height * 4);
    NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(width, height)];
    [image addRepresentation:rep];
    s_imageCursors[s_imageCursorCount] = [[NSCursor alloc] initWithImage:image hotSpot:NSMakePoint(hotX, hotY)];
    return s_imageCursorCount++;
}

void ionWindowSetImageCursor(IonWindowId winId, int cursor) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (st && st->host && cursor >= 0 && cursor < s_imageCursorCount) ionContentHostSetImageCursor(st->host, s_imageCursors[cursor]);
}

void ionWindowSetEditCommands(IonWindowId winId, int roles) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (st && st->host) ionContentHostSetEditCommands(st->host, roles);
}

void ionWindowSetOptionAsAlt(IonWindowId winId, int sides) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (st && st->host) ionContentHostSetOptionAsAlt(st->host, sides);
}

// ---- Window properties ----------------------------------------------------

void ionShowWindow(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (st && st->sdlWindow) SDL_ShowWindow(st->sdlWindow);
}

void ionHideWindow(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (st && st->sdlWindow) SDL_HideWindow(st->sdlWindow);
}

void ionFocusWindow(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st) return;
    // A panel takes the keys and leaves the app inactive (Electron NativeWindowMac::Focus).
    if (st->panel) {
        [st->panel makeKeyAndOrderFront:nil];
        return;
    }
    if (st->sdlWindow) SDL_RaiseWindow(st->sdlWindow);
    if (st->nsWindow)  [st->nsWindow makeKeyAndOrderFront:nil];
    [NSApp activateIgnoringOtherApps:YES];
}

void ionMinimizeWindow(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (st && st->sdlWindow) SDL_MinimizeWindow(st->sdlWindow);
}

static BOOL fullscreen(IonMacWindowState *st) {
    return st->inSpace || (SDL_GetWindowFlags(st->sdlWindow) & SDL_WINDOW_FULLSCREEN) != 0;
}

static BOOL maximized(IonMacWindowState *st) {
    return (SDL_GetWindowFlags(st->sdlWindow) & SDL_WINDOW_MAXIMIZED) != 0;
}

void ionMaximizeWindow(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || !st->sdlWindow) return;
    if (fullscreen(st)) st->normalMaximized = 1;
    else SDL_MaximizeWindow(st->sdlWindow);
}

int ionWindowIsMaximized(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || !st->sdlWindow) return 0;
    return fullscreen(st) ? st->normalMaximized : maximized(st);
}

void ionUnmaximizeWindow(IonWindowId winId) {
    if (!ionWindowIsMaximized(winId)) return;
    IonMacWindowState *st = ionMacWindowState(winId);
    if (fullscreen(st)) st->normalMaximized = 0;
    else SDL_RestoreWindow(st->sdlWindow);
}

void ionSetWindowFullscreen(IonWindowId winId, int on) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || !st->sdlWindow) return;
    ionMacNoteFrame(winId);
    SDL_SetWindowFullscreen(st->sdlWindow, on != 0);
}

int ionWindowIsFullscreen(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    return st && st->sdlWindow && fullscreen(st) ? 1 : 0;
}

// SDL's windowDidExitFullScreen, which runs before this, sets the style mask from its own flags, without the
// overlay titlebar. It sends no SDL_EVENT_WINDOW_LEAVE_FULLSCREEN when the window was asked back while it
// still animated into its Space (examples/fullscreen.ms).
static void leftFullscreen(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || st->nsWindow == nil) return;
    st->inSpace = 0;
    applyTitleBar(st);
    if (st->normalMaximized != maximized(st)) {
        if (st->normalMaximized) SDL_MaximizeWindow(st->sdlWindow);
        else SDL_RestoreWindow(st->sdlWindow);
    }
    if (!st->normalMaximized) [st->nsWindow setFrame:st->normalFrame display:YES];
}

void ionWindowSetMaximizeButton(IonWindowId winId, int x, int y, int width, int height) {
    (void)winId; (void)x; (void)y; (void)width; (void)height;
}

void ionSetWindowTitle(IonWindowId winId, const char *title) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || !st->sdlWindow) return;
    SDL_SetWindowTitle(st->sdlWindow, title ? title : "");
}

void ionSetWindowSize(IonWindowId winId, int width, int height) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || !st->sdlWindow) return;
    if (width < 1) width = 1;
    if (height < 1) height = 1;
    if (fullscreen(st)) {
        NSRect *f = &st->normalFrame;
        CGFloat grow = height - st->normalContent.height;
        *f = NSMakeRect(f->origin.x, f->origin.y - grow, f->size.width + width - st->normalContent.width, f->size.height + grow);
        st->normalContent = NSMakeSize(width, height);
        st->normalMaximized = 0;
        return;
    }
    if (maximized(st)) SDL_RestoreWindow(st->sdlWindow);
    SDL_SetWindowSize(st->sdlWindow, width, height);
}

void ionSetWindowPosition(IonWindowId winId, int x, int y) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || st->nsWindow == nil) return;
    CGFloat top = NSScreen.screens[0].frame.size.height - y;
    if (fullscreen(st)) {
        st->normalFrame.origin = NSMakePoint(x, top - st->normalFrame.size.height);
        st->normalMaximized = 0;
        return;
    }
    [st->nsWindow setFrameTopLeftPoint:NSMakePoint(x, top)];
}

void ionSetWindowAlwaysOnTop(IonWindowId winId, int on) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (st && st->sdlWindow) SDL_SetWindowAlwaysOnTop(st->sdlWindow, on ? true : false);
}

void ionWindowRequestUserAttention(IonWindowId winId, int type) {
    if (ionMacWindowState(winId) == NULL || type == ION_ATTENTION_NONE) return;
    [NSApp requestUserAttention:type == ION_ATTENTION_CRITICAL ? NSCriticalRequest : NSInformationalRequest];
}

int ionSetBadgeCount(int count) {
    NSApp.dockTile.badgeLabel = count > 0 ? [NSString stringWithFormat:@"%d", count] : nil;
    return 1;
}

void ionBeep(void) {
    NSBeep();
}

void ionWindowSetAutomation(IonWindowId id, IonAutomationGetObject getObject, IonAutomationDisconnect disconnect) {
    (void)id; (void)getObject; (void)disconnect;
}

void ionSetWindowDecorations(IonWindowId winId, int on) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || !st->sdlWindow) return;
    SDL_SetWindowBordered(st->sdlWindow, on ? true : false);
    applyTitleBar(st);
}

int ionWindowTitleBarHeight(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || !st->titleBarOverlay || st->nsWindow == nil) return 0;
    NSWindow *w = st->nsWindow;
    return (int)ceil(NSHeight(w.contentView.frame) - NSHeight(w.contentLayoutRect));
}

int ionWindowTitleBarLeading(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (ionWindowTitleBarHeight(winId) <= 0) return 0;
    NSButton *zoom = [st->nsWindow standardWindowButton:NSWindowZoomButton];
    if (zoom == nil || zoom.hidden || zoom.window != st->nsWindow) return 0;
    return (int)ceil(NSMaxX([zoom convertRect:zoom.bounds toView:nil]));
}

void ionWindowStartDrag(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    NSEvent *down = ionMacPrimaryDown();
    if (!st || down == nil || down.window != st->nsWindow) return;
    [st->nsWindow performWindowDragWithEvent:down];
}

// Chromium's custom draggable area (components/remote_cocoa/app_shim/native_widget_mac_nswindow.mm,
// sendEvent:): the user's AppleActionOnDoubleClick, Zoom when unset.
void ionWindowTitleBarDoubleClick(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || st->nsWindow == nil) return;
    NSWindow *w = st->nsWindow;
    NSString *action = [NSUserDefaults.standardUserDefaults stringForKey:@"AppleActionOnDoubleClick"];
    if ([action isEqualToString:@"Fill"] && [w respondsToSelector:@selector(_zoomFill:)]) {
        [w _zoomFill:nil];
    } else if (action == nil || [action isEqualToString:@"Maximize"]) {
        [w performZoom:nil];
    } else if ([action isEqualToString:@"Minimize"]) {
        [w performMiniaturize:nil];
    }
}

void ionSetWindowContentProtected(IonWindowId winId, int on) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || st->nsWindow == nil) return;
    st->nsWindow.sharingType = on ? NSWindowSharingNone : NSWindowSharingReadOnly;
}

// ---- Frame, resize steps, background ----------------------------------------

static CGFloat primaryHeight(void) {
    return NSScreen.screens[0].frame.size.height;
}

void ionMacNoteFrame(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    NSWindow *w = st ? st->nsWindow : nil;
    if (w == nil) return;
    if (w.styleMask & NSWindowStyleMaskFullScreen) st->inSpace = 1;
    if (w.isMiniaturized || fullscreen(st)) return;
    st->normalMaximized = maximized(st);
    if (st->normalMaximized) return;
    st->normalFrame = w.frame;
    st->normalContent = [w contentRectForFrameRect:w.frame].size;
}

int ionWindowFrameRead(IonWindowId winId) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || st->nsWindow == nil) return 0;
    ionMacNoteFrame(winId);
    NSRect f = st->normalFrame;
    ion_window_frame_store((int)lround(f.origin.x), (int)lround(primaryHeight() - NSMaxY(f)),
                           (int)lround(st->normalContent.width), (int)lround(st->normalContent.height),
                           ionWindowIsMaximized(winId));
    return 1;
}

void ionWindowRestoreFrame(IonWindowId winId, int x, int y, int width, int height, int maximize) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || st->nsWindow == nil) return;
    NSWindow *w = st->nsWindow;
    if (maximized(st)) SDL_RestoreWindow(st->sdlWindow);
    NSRect outer = [w frameRectForContentRect:NSMakeRect(0, 0, width > 0 ? width : 1, height > 0 ? height : 1)];
    IonBox areas[16];
    int count = 0;
    for (NSScreen *screen in NSScreen.screens) {
        if (count == 16) break;
        NSRect v = screen.visibleFrame;
        areas[count++] = (IonBox){(int)v.origin.x, (int)(primaryHeight() - NSMaxY(v)), (int)v.size.width, (int)v.size.height};
    }
    IonBox box = ion_box_fit((IonBox){x, y, (int)outer.size.width, (int)outer.size.height}, areas, count);
    NSSize content = [w contentRectForFrameRect:NSMakeRect(0, 0, box.width, box.height)].size;
    ionSetWindowSize(winId, (int)lround(content.width), (int)lround(content.height));
    ionSetWindowPosition(winId, box.x, box.y);
    ionMacNoteFrame(winId);
    if (maximize) SDL_MaximizeWindow(st->sdlWindow);
}

// winit window_delegate.rs set_resize_increments_inner: contentResizeIncrements, in points.
void ionWindowSetResizeIncrements(IonWindowId winId, int cellW, int cellH, int baseW, int baseH) {
    (void)baseW; (void)baseH;
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || st->nsWindow == nil) return;
    CGFloat scale = st->nsWindow.backingScaleFactor > 0 ? st->nsWindow.backingScaleFactor : 1;
    st->nsWindow.contentResizeIncrements = NSMakeSize(cellW > 0 ? cellW / scale : 1, cellH > 0 ? cellH / scale : 1);
}

// tao macos/window.rs set_background_color. SDL3View keeps its own layer opaque black, so the
// colour also goes in a sublayer under every subview (measured 2026-11-05, examples/windowFrame.ms).
void ionWindowSetBackgroundColor(IonWindowId winId, int rgb) {
    IonMacWindowState *st = ionMacWindowState(winId);
    if (!st || st->nsWindow == nil) return;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (rgb < 0) {
        st->nsWindow.backgroundColor = NSColor.windowBackgroundColor;
        [st->background removeFromSuperlayer];
        st->background = nil;
    } else {
        NSColor *color = [NSColor colorWithSRGBRed:((rgb >> 16) & 0xff) / 255.0 green:((rgb >> 8) & 0xff) / 255.0
                                              blue:(rgb & 0xff) / 255.0 alpha:1.0];
        st->nsWindow.backgroundColor = color;
        st->nsWindow.contentView.wantsLayer = YES;
        CALayer *host = st->nsWindow.contentView.layer;
        if (st->background == nil) {
            st->background = [CALayer layer];
            st->background.frame = host.bounds;
            st->background.autoresizingMask = kCALayerWidthSizable | kCALayerHeightSizable;
            [host insertSublayer:st->background atIndex:0];
        }
        st->background.backgroundColor = color.CGColor;
    }
    [CATransaction commit];
}
