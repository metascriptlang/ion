// Ion macOS — event pump + IPC + window-lifecycle accessors.
//
// Priority order each turn:
//   1. drain a queued window-lifecycle event  → return 3
//   2. drain a queued IPC message              → return 2
//   3. a coalesced ionWakeLoop, once per pump  → return 6
//   4. wait in Cocoa until an NSEvent is queued or msc's next timer is due, then pump SDL
//      and classify SDL_EVENT_WINDOW_* → push to wevt queue
//   5. drain input, wevt and IPC again — events that arrived during the wait
//   6. frame records for windows due one, on the vsync tick (core/frame.m) → return 4
//   7. a coalesced ionWakeLoop, if none was taken since the pump → return 6
//   8. msc has work (its kqueue turned readable, or a timer is due) → return 5
//
// The wait is Ion's own, as MsgWaitForMultipleObjectsEx is on Windows: SDL_WaitEventTimeout
// returns only once an SDL event is queued, and only while a window exists to wake it
// (SDL_events.c SDL_WaitEventTimeoutNS), but Ion's producers (WKScriptMessageHandler,
// IonContentHost input, deep links, hotkeys, tray, notifications, the display link) run on
// the main run loop without one. Each of them, every other thread, and an SDL event watch call
// ionMacNudge.
//
// A live resize, a menu's tracking and a modal panel run AppKit's own loop in a mode other than the
// default, inside step 4's wait or pump; ionMacModalPump runs msc, the records and the frame due
// there instead, from a run loop source and timer in the common modes, as tao wakes its loop.
// A loop that MS code opens (messageBox, openFile) is left alone, as tao delivers nothing while
// its handler runs (app_state.rs wakeup, in_callback).
//
// A title-bar close pushes close-requested and leaves the window to the app (ionCloseWindow).
// Cmd+Q, the Quit item and a quit Apple Event → return 7, the app's call; SIGINT, SIGTERM and
// the last window gone → return 1, once the queued lifecycle events have been delivered.

#import "../state.h"
#import "../../bridge.h"
#import "../internal.h"
#include "../../common/queue.h"
#include "../../common/windowEvents.h"
#include "../../common/windowRegistry.h"
#include "../../common/inputEvents.h"
#include "../../common/frameClock.h"
#include "../../common/mscLoop.h"
#include "runtime/promise/dispatch.h"

#include <errno.h>
#include <float.h>
#include <libproc.h>
#include <stdio.h>
#include <string.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <sys/event.h>
#include <unistd.h>

static IonWindowId s_last_wevt_id   = ION_WINDOW_INVALID;
static int         s_last_wevt_type = 0;
static int         s_quit = 0;
static int         s_exitAsked = 0;
static atomic_int  s_signalled;
static char        s_quitSource[192];
static char        s_endReason[192];
static atomic_int  s_wakePending;
static int         s_wakeTaken;
static atomic_int  s_nudgePending;
static CFRunLoopSourceRef _Atomic s_modalSource;
static CFRunLoopTimerRef s_modalTimer;
static int         s_polling;

static atomic_int      s_mscReady;
static int             s_mscTimed;
static Uint64          s_mscDeadline;
static int             s_mscDrained;
static pthread_mutex_t s_mscLock = PTHREAD_MUTEX_INITIALIZER;
static pthread_cond_t  s_mscCond = PTHREAD_COND_INITIALIZER;

static IonWindowId windowIdForSdlWindowId(SDL_WindowID sdlWindowId) {
    SDL_Window *w = SDL_GetWindowFromID(sdlWindowId);
    if (w == NULL) return ION_WINDOW_INVALID;
    for (IonWindowId i = ion_registry_next(ION_WINDOW_INVALID);
         i != ION_WINDOW_INVALID;
         i = ion_registry_next(i)) {
        IonMacWindowState *st = ionMacWindowState(i);
        if (st && st->sdlWindow == w) return i;
    }
    return ION_WINDOW_INVALID;
}

// Nudges coalesce into one queued NSEvent per loop turn, so a flood from another thread does
// not fill the event queue. postEvent:atStart: is safe off the main thread. The loop clears
// the flag only after its pump, and reads every source after that: a nudge posted during the
// pump is dequeued by it, and a flag cleared before the pump would then wait on nothing.
static void postNudge(void) {
    @autoreleasepool {
        NSEvent *ev = [NSEvent otherEventWithType:NSEventTypeApplicationDefined
                                         location:NSZeroPoint
                                    modifierFlags:0
                                        timestamp:0
                                     windowNumber:0
                                          context:nil
                                          subtype:0
                                            data1:0
                                            data2:0];
        [NSApp postEvent:ev atStart:NO];
    }
}

void ionMacNudge(void) {
    CFRunLoopSourceRef source = atomic_load(&s_modalSource);
    if (source != NULL) {
        CFRunLoopSourceSignal(source);
        CFRunLoopWakeUp(CFRunLoopGetMain());
    }
    if (atomic_exchange(&s_nudgePending, 1)) return;
    postNudge();
}

void ionWakeLoop(void) {
    if (atomic_exchange(&s_wakePending, 1)) return;
    ionMacNudge();
}

// Electron's NodeBindingsMac shape, the twin of the IOCP watcher in windows/webview/poll.c:
// a thread watches msc's kqueue from a kqueue of its own (a kqueue descriptor turns readable
// while events are pending, without consuming them), nudges the loop, and parks until
// ionLoopArm has run msc, so it does not spin on the events still pending.
// SDL's SIGINT/SIGTERM handler only sets a flag that the next pump turns into SDL_EVENT_QUIT
// (SDL_quit.c SDL_HandleSIG), so the same kqueue records those signals, without taking them
// from the handler, and posts a pump. kevent reports a signal as it is sent, possibly before
// the handler has run, and a coalesced nudge may already be spent, so the post waits 10 ms
// and is not coalesced; signals are too rare to flood the queue.
static void *mscWatcher(void *arg) {
    int mscFd = (int)(intptr_t)arg;
    int kq = kqueue();
    struct kevent changes[3];
    EV_SET(&changes[0], mscFd, EVFILT_READ, EV_ADD, 0, 0, NULL);
    EV_SET(&changes[1], SIGINT, EVFILT_SIGNAL, EV_ADD, 0, 0, NULL);
    EV_SET(&changes[2], SIGTERM, EVFILT_SIGNAL, EV_ADD, 0, 0, NULL);
    if (kq < 0 || kevent(kq, changes, 3, NULL, 0, NULL) < 0) {
        fprintf(stderr, "[ion] msc watcher: cannot watch msc's kqueue: %s\n", strerror(errno));
        abort();
    }
    for (;;) {
        struct kevent ready;
        int n = kevent(kq, NULL, 0, &ready, 1, NULL);
        if (n < 0) {
            if (errno == EINTR) continue;
            fprintf(stderr, "[ion] msc watcher: kevent failed: %s\n", strerror(errno));
            abort();
        }
        if (ready.filter == EVFILT_SIGNAL) {
            atomic_store(&s_signalled, (int)ready.ident);
            usleep(10000);
            postNudge();
            continue;
        }
        pthread_mutex_lock(&s_mscLock);
        s_mscDrained = 0;
        pthread_mutex_unlock(&s_mscLock);
        atomic_store(&s_mscReady, 1);
        ionMacNudge();
        pthread_mutex_lock(&s_mscLock);
        while (!s_mscDrained) pthread_cond_wait(&s_mscCond, &s_mscLock);
        pthread_mutex_unlock(&s_mscLock);
    }
    return NULL;
}

// SDL queues events of its own without an NSEvent to end the wait: SDL_EVENT_QUIT from
// applicationShouldTerminate (an AppleScript quit), display and device changes. A watch runs
// on every push, from whichever thread pushes. During a live resize SDL's 60 Hz timer in
// NSRunLoopCommonModes sends an exposed event with data1 1 for the app to draw from a watch
// (SDL_cocoawindow.m windowWillStartLiveResize:, SDL_video.c SDL_OnWindowLiveResizeUpdate).
// AppKit takes a quit Apple Event in _handleAEQuit and terminates from a block it runs later (macOS
// 26), where no Apple Event is current any more, so the sender is read in a handler wrapped around
// AppKit's own, which then runs as before.
static AEEventHandlerUPP s_appKitQuit;
static SRefCon           s_appKitQuitRefcon;
static char              s_quitAppleEvent[192];

static OSErr onQuitAppleEvent(const AppleEvent *event, AppleEvent *reply, SRefCon refcon) {
    (void)refcon;
    pid_t pid = 0;
    DescType type;
    Size size;
    if (AEGetAttributePtr(event, keySenderPIDAttr, typeSInt32, &type, &pid, sizeof pid, &size) != noErr) pid = 0;
    char name[64] = "";
    if (pid <= 0 || proc_name(pid, name, sizeof name) <= 0) strcpy(name, "unknown");
    snprintf(s_quitAppleEvent, sizeof s_quitAppleEvent, "a quit Apple Event from pid %d (%s)", (int)pid, name);
    return InvokeAEEventHandlerUPP(event, reply, s_appKitQuitRefcon, s_appKitQuit);
}

static void wrapQuitAppleEvent(void) {
    if (AEGetEventHandler(kCoreEventClass, kAEQuitApplication, &s_appKitQuit, &s_appKitQuitRefcon, false) != noErr) {
        fprintf(stderr, "[ion] no quit Apple Event handler to wrap, so loopEndReason will not name a quit's sender\n");
        return;
    }
    AEInstallEventHandler(kCoreEventClass, kAEQuitApplication, NewAEEventHandlerUPP(onQuitAppleEvent), 0, false);
}

static void noteQuitSource(void) {
    if (s_quitAppleEvent[0] != 0) {
        snprintf(s_quitSource, sizeof s_quitSource, "%s", s_quitAppleEvent);
        s_quitAppleEvent[0] = 0;
    } else {
        snprintf(s_quitSource, sizeof s_quitSource, "a quit request with no Apple Event (Cmd+Q or the Quit item)");
    }
}

static bool nudgeOnSdlEvent(void *userdata, SDL_Event *event) {
    (void)userdata;
    if (event->type == SDL_EVENT_QUIT && !atomic_load(&s_signalled)) noteQuitSource();
    if (event->type == SDL_EVENT_WINDOW_EXPOSED && event->window.data1 == 1) ionMacModalPump();
    ionMacNudge();
    return true;
}

static void pumpInNestedLoop(void) {
    CFRunLoopMode mode = CFRunLoopCopyCurrentMode(CFRunLoopGetMain());
    int nested = mode != NULL && !CFEqual(mode, kCFRunLoopDefaultMode);
    if (mode != NULL) CFRelease(mode);
    if (nested) ionMacModalPump();
}

static void modalSourcePerform(void *info) {
    (void)info;
    pumpInNestedLoop();
}

static void modalTimerFire(CFRunLoopTimerRef timer, void *info) {
    (void)timer;
    (void)info;
    pumpInNestedLoop();
}

// AppKit also calls the program inside the wait (a scroll view that moves on its own display link), and a frame
// asked for there starts the link before the loop sleeps, as tao redraws from the same observer (observer.rs).
static void beforeWaiting(CFRunLoopObserverRef observer, CFRunLoopActivity activity, void *info) {
    (void)observer;
    (void)activity;
    (void)info;
    if (s_polling) ionMacFrameSync();
}

static void startModalWakers(void) {
    CFRunLoopRef main = CFRunLoopGetMain();
    CFRunLoopObserverRef observer = CFRunLoopObserverCreate(NULL, kCFRunLoopBeforeWaiting, true, 0, beforeWaiting, NULL);
    CFRunLoopAddObserver(main, observer, kCFRunLoopCommonModes);
    CFRelease(observer);
    CFRunLoopSourceContext context = {0};
    context.perform = modalSourcePerform;
    CFRunLoopSourceRef source = CFRunLoopSourceCreate(NULL, 0, &context);
    CFRunLoopAddSource(main, source, kCFRunLoopCommonModes);
    s_modalTimer = CFRunLoopTimerCreate(NULL, DBL_MAX, 1.0e9, 0, 0, modalTimerFire, NULL);
    CFRunLoopAddTimer(main, s_modalTimer, kCFRunLoopCommonModes);
    atomic_store(&s_modalSource, source);
}

static void startWatcher(void) {
    static int started;
    if (started) return;
    started = 1;
    startModalWakers();
    wrapQuitAppleEvent();
    if (!SDL_AddEventWatch(nudgeOnSdlEvent, NULL)) {
        fprintf(stderr, "[ion] SDL_AddEventWatch failed: %s\n", SDL_GetError());
        abort();
    }
    msGetDispatcher();
    int fd = msGetDispatcherSelectorFd();
    pthread_t thread;
    if (fd < 0 || pthread_create(&thread, NULL, mscWatcher, (void *)(intptr_t)fd) != 0) {
        fprintf(stderr, "[ion] msc watcher: start failed (selector fd %d)\n", fd);
        abort();
    }
    pthread_detach(thread);
}

void ionLoopArm(void) {
    startWatcher();
    int delay = ion_msc_next_delay_ms();
    s_mscTimed = delay >= 0;
    if (s_mscTimed) s_mscDeadline = SDL_GetTicks() + (Uint64)delay;
    CFRunLoopTimerSetNextFireDate(s_modalTimer, s_mscTimed ? CFAbsoluteTimeGetCurrent() + delay / 1000.0 : DBL_MAX);
    pthread_mutex_lock(&s_mscLock);
    s_mscDrained = 1;
    pthread_cond_signal(&s_mscCond);
    pthread_mutex_unlock(&s_mscLock);
}

static int mscDue(void) {
    return atomic_load(&s_mscReady) || (s_mscTimed && SDL_GetTicks() >= s_mscDeadline);
}

static void waitForEvent(void) {
    NSDate *until = NSDate.distantFuture;
    if (mscDue() || atomic_load(&s_wakePending) || ionMacFrameTickPending()) {
        until = NSDate.distantPast;
    } else if (s_mscTimed) {
        until = [NSDate dateWithTimeIntervalSinceNow:(double)(s_mscDeadline - SDL_GetTicks()) / 1000.0];
    }
    [NSApp nextEventMatchingMask:NSEventMaskAny untilDate:until inMode:NSDefaultRunLoopMode dequeue:NO];
}

// SDL's window is the drag destination (SDL_cocoawindow.m performDragOperation:): it posts
// BEGIN, a FILE per path or a TEXT per line, then COMPLETE, which a drag that leaves also sends.
static NSMutableArray<NSString *> *s_dropPaths;
static NSMutableArray<NSString *> *s_dropLines;

static void collectDrop(const SDL_DropEvent *d) {
    switch (d->type) {
        case SDL_EVENT_DROP_BEGIN:
            s_dropPaths = [NSMutableArray new];
            s_dropLines = [NSMutableArray new];
            return;
        case SDL_EVENT_DROP_FILE:
            if (d->data) [s_dropPaths addObject:@(d->data)];
            return;
        case SDL_EVENT_DROP_TEXT:
            if (d->data) [s_dropLines addObject:@(d->data)];
            return;
        case SDL_EVENT_DROP_COMPLETE:
            break;
        default:
            return;
    }
    NSArray<NSString *> *paths = s_dropPaths;
    NSString *text = paths.count ? @"" : [s_dropLines componentsJoinedByString:@"\n"];
    s_dropPaths = nil;
    s_dropLines = nil;
    IonWindowId wid = windowIdForSdlWindowId(d->windowID);
    IonMacWindowState *st = ionMacWindowState(wid);
    if (st == NULL || st->nsWindow == nil || (paths.count == 0 && text.length == 0)) return;
    const char *cpaths[paths.count ? paths.count : 1];
    for (NSUInteger i = 0; i < paths.count; i++) cpaths[i] = paths[i].UTF8String;
    double scale = st->nsWindow.backingScaleFactor;
    IonInputRecord r;
    memset(&r, 0, sizeof r);
    r.type = ION_INPUT_DROP;
    r.window = wid;
    r.x = d->x * scale;
    r.y = d->y * scale;
    r.text = text.UTF8String;
    r.paths = cpaths;
    r.pathCount = (int)paths.count;
    ion_input_push_record(&r);
}

static void handleSdlEvent(const SDL_Event *ev) {
    if (ev->type >= SDL_EVENT_DROP_FILE && ev->type <= SDL_EVENT_DROP_POSITION) {
        collectDrop(&ev->drop);
        return;
    }

    if (ev->type == SDL_EVENT_QUIT) {
        if (atomic_load(&s_signalled)) s_quit = 1;
        else s_exitAsked = 1;
    }

    IonWindowId wid;
    switch (ev->type) {
        case SDL_EVENT_WINDOW_FOCUS_GAINED:
            wid = windowIdForSdlWindowId(ev->window.windowID);
            if (wid != ION_WINDOW_INVALID) {
                ion_wevt_push(wid, ION_EVT_FOCUSED);
                ionSyncFrameState(wid);
            }
            break;
        case SDL_EVENT_WINDOW_FOCUS_LOST:
            wid = windowIdForSdlWindowId(ev->window.windowID);
            if (wid != ION_WINDOW_INVALID) {
                ion_wevt_push(wid, ION_EVT_BLURRED);
                ionSyncFrameState(wid);
            }
            break;
        case SDL_EVENT_WINDOW_MINIMIZED:
        case SDL_EVENT_WINDOW_RESTORED:
        case SDL_EVENT_WINDOW_HIDDEN:
        case SDL_EVENT_WINDOW_SHOWN:
        case SDL_EVENT_WINDOW_OCCLUDED:
        case SDL_EVENT_WINDOW_EXPOSED:
            wid = windowIdForSdlWindowId(ev->window.windowID);
            if (wid != ION_WINDOW_INVALID) ionSyncFrameState(wid);
            break;
        case SDL_EVENT_WINDOW_CLOSE_REQUESTED:
            wid = windowIdForSdlWindowId(ev->window.windowID);
            if (wid != ION_WINDOW_INVALID) ion_wevt_push(wid, ION_EVT_CLOSE_REQUESTED);
            break;
        case SDL_EVENT_WINDOW_RESIZED:
            wid = windowIdForSdlWindowId(ev->window.windowID);
            if (wid == ION_WINDOW_INVALID) break;
            ionMacNoteFrame(wid);
            ion_wevt_push(wid, ION_EVT_RESIZED);
            break;
        case SDL_EVENT_WINDOW_MOVED:
            wid = windowIdForSdlWindowId(ev->window.windowID);
            if (wid == ION_WINDOW_INVALID) break;
            ionMacNoteFrame(wid);
            ion_wevt_push(wid, ION_EVT_MOVED);
            break;
        default:
            break;
    }
}

static int takeWake(void) {
    if (s_wakeTaken) return 0;
    s_wakeTaken = atomic_exchange(&s_wakePending, 0);
    return s_wakeTaken;
}

// AppKit's own loops run inside ionPollEvent's wait or SDL_PollEvent's dispatch, as the Win32
// move/size loop runs inside DispatchMessageW (windows/webview/poll.c ionModalPump). Pump only
// while ionPollEvent runs, since a handler that runs AppKit's loop is already inside MS.
static int s_inModalTurn;

void ionMacModalPump(void) {
    if (!s_polling || s_inModalTurn || !NSThread.isMainThread) return;
    s_inModalTurn = 1;
    @autoreleasepool {
        double timeMs;
        if (ionMacFrameTakeTick(&timeMs)) ion_frame_emit(timeMs);
        ionModalTurn();
        ionMacFrameSync();
    }
    s_inModalTurn = 0;
}

static int emitDueFrames(void) {
    double timeMs;
    return ionMacFrameTakeTick(&timeMs) && ion_frame_emit(timeMs) > 0 && ion_input_next();
}

void *objc_autoreleasePoolPush(void);
void objc_autoreleasePoolPop(void *pool);

// One pool spans a whole runLoop turn, this poll and the dispatch after it, as -[NSApplication run]
// drains one per event cycle; an @autoreleasepool around this call alone misses what handlers autorelease.
static void *s_turnPool;

int ionPollEvent(void) {
    if (s_turnPool) objc_autoreleasePoolPop(s_turnPool);
    s_turnPool = objc_autoreleasePoolPush();
    if (s_last_wevt_type == ION_EVT_DESTROYED) {
        ionMacReleaseDestroyed(s_last_wevt_id);
        s_last_wevt_type = 0;
    }
    if (ion_wevt_pop(&s_last_wevt_id, &s_last_wevt_type)) return 3;
    if (ion_queue_pop()) return 2;
    if (ion_input_next()) return 4;
    if (s_quit || ionMacAllWindowsClosed()) {
        int sig = atomic_load(&s_signalled);
        if (s_quit) snprintf(s_endReason, sizeof s_endReason, "%s", sig == SIGTERM ? "SIGTERM" : "SIGINT");
        else snprintf(s_endReason, sizeof s_endReason, "the last window closed");
        return 1;
    }
    if (s_exitAsked) {
        s_exitAsked = 0;
        snprintf(s_endReason, sizeof s_endReason, "%s", s_quitSource);
        return 7;
    }

    // Each pump serves one wake and the frames due, as tao's cleared() runs the user events and
    // then the redraws on every run loop iteration (app_state.rs). The display link only fires
    // while the run loop runs, so a wake flood that skipped the pump starved the frames (66 of
    // 240), and frames due on every turn held a wake back for up to 2.8 s.
    if (takeWake()) return 6;
    s_wakeTaken = 0;
    ionMacFrameSync();
    s_polling = 1;
    waitForEvent();
    SDL_Event ev;
    while (SDL_PollEvent(&ev)) handleSdlEvent(&ev);
    s_polling = 0;
    atomic_store(&s_nudgePending, 0);

    if (ion_input_next()) return 4;
    if (ion_wevt_pop(&s_last_wevt_id, &s_last_wevt_type)) return 3;
    if (ion_queue_pop()) return 2;
    if (emitDueFrames()) return 4;
    if (takeWake()) return 6;
    if (atomic_exchange(&s_mscReady, 0) || mscDue()) return 5;
    return 0;
}

msString    ionLoopEndReason(void)   { return cStringToMs(s_endReason); }
msString    ionMessageName(void)     { return cStringToMs(ion_queue_last_name()); }
msString    ionMessagePayload(void)  { return cStringToMs(ion_queue_last_payload()); }

IonWindowId ionWindowEventId(void)   { return s_last_wevt_id; }
int         ionWindowEventType(void) { return s_last_wevt_type; }

int ionWindowPixelWidth(IonWindowId id) {
    IonMacWindowState *st = ionMacWindowState(id);
    if (!st || st->sdlWindow == NULL) return 0;
    int w = 0, h = 0;
    SDL_GetWindowSizeInPixels(st->sdlWindow, &w, &h);
    return w;
}

int ionWindowPixelHeight(IonWindowId id) {
    IonMacWindowState *st = ionMacWindowState(id);
    if (!st || st->sdlWindow == NULL) return 0;
    int w = 0, h = 0;
    SDL_GetWindowSizeInPixels(st->sdlWindow, &w, &h);
    return h;
}

// Never pumps AppKit: SDL_PeepEvents takes what SDL already queued, where SDL_PollEvent would pump.
int ionPollReady(void) {
    if (s_last_wevt_type == ION_EVT_DESTROYED) {
        ionMacReleaseDestroyed(s_last_wevt_id);
        s_last_wevt_type = 0;
    }
    SDL_Event ev;
    while (SDL_PeepEvents(&ev, 1, SDL_GETEVENT, SDL_EVENT_FIRST, SDL_EVENT_LAST) == 1) handleSdlEvent(&ev);
    if (ion_wevt_pop(&s_last_wevt_id, &s_last_wevt_type)) return 3;
    if (ion_queue_pop()) return 2;
    if (ion_input_next()) return 4;
    return atomic_exchange(&s_wakePending, 0) ? 6 : 0;
}
