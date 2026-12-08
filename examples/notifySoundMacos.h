#ifndef ION_EXAMPLE_NOTIFY_SOUND_MACOS_H
#define ION_EXAMPLE_NOTIFY_SOUND_MACOS_H

// Refreshes the authorization status and the delivered notifications, read back below.
void nsQuery(void);
// UNAuthorizationStatus from the last query, -1 while it is pending.
int nsAuth(void);
// From the last query: 1 when `id` was delivered with a sound, 0 without one, -1 when not delivered
// or still pending.
int nsSound(const char *id);

#endif
