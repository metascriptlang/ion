// OS notifications via UNUserNotificationCenter.
//
// The first notify() call requests permission once; subsequent calls reuse
// the granted state. If the user denies or hasn't responded, calls are
// no-ops until permission is granted in System Settings.
//
// Click on a notification → IPC message "notification.click" delivered to
// listen() handlers with payload = the id you passed at notify time.

import { ionNotify } from "./platform/bridge.h";

// `silent` posts it without a sound (the banner still shows); an app wanting its own sound posts it
// silent and plays one through playSound, which the OS's notification sound settings do not mute.
export function notify(title: string, body: string, id: string, silent: boolean = false): void {
	ionNotify(title, body, id, silent ? (1 as int32) : (0 as int32));
}
