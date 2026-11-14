#import <Cocoa/Cocoa.h>
#include "modalLoopMacos.h"

#include <stdatomic.h>
#include <stdio.h>
#include <unistd.h>

#define SCENARIO_MS 2000
#define SETTLE_MS 300
#define MAX_TICK_GAP_MS 100.0
#define MIN_FRAME_RATE_OF_CONTROL 0.25

enum { KindFrame, KindTimer, KindCount };

static atomic_long s_count[KindCount];
static _Atomic double s_lastTickMs, s_maxGapMs;
static atomic_int s_done, s_failures, s_open;
static double s_controlFrameRate;

static double nowMs(void) { return NSProcessInfo.processInfo.systemUptime * 1000.0; }

void mlCount(int kind) {
    atomic_fetch_add(&s_count[kind], 1);
    if (kind != KindTimer) return;
    double now = nowMs(), last = atomic_exchange(&s_lastTickMs, now);
    if (last > 0 && now - last > atomic_load(&s_maxGapMs)) atomic_store(&s_maxGapMs, now - last);
}

static NSMenu *s_menu;

static void openMenu(void) {
    s_menu = [[NSMenu alloc] initWithTitle:@"probe"];
    [s_menu addItemWithTitle:@"One" action:nil keyEquivalent:@""];
    [s_menu addItemWithTitle:@"Two" action:nil keyEquivalent:@""];
    atomic_store(&s_open, 1);
    [s_menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(200, 200) inView:nil];
    atomic_store(&s_open, 0);
}

static void openAlert(void) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"Ion modal loop probe";
    atomic_store(&s_open, 1);
    [alert runModal];
    atomic_store(&s_open, 0);
}

static void onMain(CFRunLoopMode mode, void (^block)(void)) {
    CFRunLoopRef main = CFRunLoopGetMain();
    CFRunLoopPerformBlock(main, mode, block);
    CFRunLoopWakeUp(main);
}

static void closeOpen(int scenario) {
    onMain(kCFRunLoopCommonModes, ^{
        if (scenario == 1) [s_menu cancelTrackingWithoutAnimation];
        else [NSApp abortModal];
    });
}

static void measure(int scenario) {
    static const char *names[] = {"control", "popup menu", "NSAlert runModal"};
    if (scenario != 0) {
        onMain(kCFRunLoopDefaultMode, ^{ scenario == 1 ? openMenu() : openAlert(); });
        for (int i = 0; i < 200 && !atomic_load(&s_open); i++) usleep(10000);
        if (!atomic_load(&s_open)) {
            printf("modalLoopMacos FAIL: %s did not open within 2 s\n", names[scenario]);
            atomic_fetch_add(&s_failures, 1);
            return;
        }
        usleep(SETTLE_MS * 1000);
    }
    long frames0 = atomic_load(&s_count[KindFrame]), ticks0 = atomic_load(&s_count[KindTimer]);
    atomic_store(&s_maxGapMs, 0.0);
    double t0 = nowMs();
    usleep(SCENARIO_MS * 1000);
    double ms = nowMs() - t0, gap = atomic_load(&s_maxGapMs);
    long frames = atomic_load(&s_count[KindFrame]) - frames0, ticks = atomic_load(&s_count[KindTimer]) - ticks0;
    if (scenario != 0) {
        closeOpen(scenario);
        for (int i = 0; i < 200 && atomic_load(&s_open); i++) usleep(10000);
        if (atomic_load(&s_open)) {
            printf("modalLoopMacos FAIL: %s did not close within 2 s\n", names[scenario]);
            atomic_fetch_add(&s_failures, 1);
            return;
        }
    }
    printf("%s: %.0f ms, frames=%ld interval20ms=%ld largest tick gap %.1f ms\n", names[scenario], ms, frames, ticks, gap);
    if (scenario == 0) {
        s_controlFrameRate = frames / ms;
        return;
    }
    int ok = gap < MAX_TICK_GAP_MS && ticks > 0 && frames / ms >= MIN_FRAME_RATE_OF_CONTROL * s_controlFrameRate && frames > 0;
    if (!ok) atomic_fetch_add(&s_failures, 1);
    printf("modalLoopMacos %s: the interval keeps under %.0f ms and frames keep a quarter of the control's rate inside %s\n",
           ok ? "PASS" : "FAIL", MAX_TICK_GAP_MS, names[scenario]);
}

void mlRun(int scenario) {
    atomic_store(&s_done, 0);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        measure(scenario);
        fflush(stdout);
        atomic_store(&s_done, 1);
    });
}

int mlDone(void) { return atomic_load(&s_done); }
int mlFailures(void) { return atomic_load(&s_failures); }
