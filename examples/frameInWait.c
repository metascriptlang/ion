#include "../src/platform/bridge.h"
#include "frameInWait.h"

extern double msTimeMonotonic(void);

static int s_window;
static double s_askedMs;

static void ask(void) {
	s_askedMs = msTimeMonotonic();
	ionWindowRequestFrame(s_window);
}

double fwAskedMs(void) { return s_askedMs; }

#if defined(__APPLE__)
#include <CoreFoundation/CoreFoundation.h>

static void fire(CFRunLoopTimerRef timer, void *info) {
	(void)timer;
	(void)info;
	ask();
}

void fwAskLater(int window, int ms) {
	s_window = window;
	CFRunLoopTimerRef timer = CFRunLoopTimerCreate(NULL, CFAbsoluteTimeGetCurrent() + ms / 1000.0, 0, 0, 0, fire, NULL);
	CFRunLoopAddTimer(CFRunLoopGetMain(), timer, kCFRunLoopCommonModes);
	CFRelease(timer);
}
#elif defined(_WIN32)
#include <windows.h>

static void CALLBACK fire(HWND hwnd, UINT message, UINT_PTR id, DWORD time) {
	(void)hwnd;
	(void)message;
	(void)time;
	KillTimer(NULL, id);
	ask();
}

void fwAskLater(int window, int ms) {
	s_window = window;
	SetTimer(NULL, 0, (UINT)ms, fire);
}
#else
#include <glib.h>

static gboolean fire(gpointer data) {
	(void)data;
	ask();
	return G_SOURCE_REMOVE;
}

// An idle callback runs in the pump before the wait, a timeout in the wait itself, which it ends.
static gboolean queueIdle(gpointer data) {
	(void)data;
	g_idle_add(fire, NULL);
	return G_SOURCE_REMOVE;
}

void fwAskLater(int window, int ms) {
	s_window = window;
	g_timeout_add((guint)ms, queueIdle, NULL);
}
#endif
