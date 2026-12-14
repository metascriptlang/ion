#ifndef ION_EXAMPLE_IDLE_TIMERS_MACOS_H
#define ION_EXAMPLE_IDLE_TIMERS_MACOS_H

// For examples/idleTimersMacos.ms: hide the app, as an occluded window App Nap may throttle is.
void itHide(void);
// Hold a user-initiated activity (NSActivityUserInitiated), which keeps the app out of App Nap.
void itHoldActivity(void);

#endif
