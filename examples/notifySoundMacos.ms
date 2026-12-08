// macOS check of notify's sound: a silent notification is delivered without a sound and a default
// one with the system sound, read back from Notification Center. Needs an app bundle
// (make-app.sh); a person allows notifications on the first run when macOS asks.

import { createWindow, defaultOptions, closeWindow, notify, runLoop, Window } from "../src/index";
import { exit } from "std/process";

when (macos) {
	@compile("./notifySoundMacos.m", "-fobjc-arc");
	@passL("-framework UserNotifications");
}
@include("./notifySoundMacos.h");

extern function nsQuery(): void;
extern function nsAuth(): int32;
extern function nsSound(id: cstring): int32;

const AUTHORIZED: int32 = 2 as int32;

let failures = 0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function waitFor(done: () => boolean, until: number, then: () => void): void {
	if (done() || Date.now() >= until) {
		then();
		return;
	}
	setTimeout((): void => { waitFor(done, until, then); }, 250);
}

function openMain(): Window {
	const created = createWindow("main", defaultOptions("Ion sound", 320 as int32, 200 as int32));
	if (created === null) throw new Error("notifySoundMacos: no window");
	return created;
}

const win = openMain();

function finish(): void {
	console.log(`notifySoundMacos: done, ${failures} failed`);
	closeWindow(win);
}

function delivered(): boolean {
	nsQuery();
	return nsSound("ion-silent") >= (0 as int32) && nsSound("ion-sound") >= (0 as int32);
}

notify("Ion sound", "authorization", "ion-auth");
console.log("ACTION allow notifications for this app if macOS asks");
waitFor((): boolean => { nsQuery(); return nsAuth() === AUTHORIZED; }, Date.now() + 60000, (): void => {
	check(`notifications authorized (status ${nsAuth()})`, nsAuth() === AUTHORIZED);
	if (nsAuth() !== AUTHORIZED) {
		finish();
		return;
	}
	notify("Ion sound", "silent", "ion-silent", true);
	notify("Ion sound", "default sound", "ion-sound");
	waitFor(delivered, Date.now() + 5000, (): void => {
		check(`the silent notification has no sound (${nsSound("ion-silent")})`, nsSound("ion-silent") === (0 as int32));
		check(`the default notification has a sound (${nsSound("ion-sound")})`, nsSound("ion-sound") === (1 as int32));
		finish();
	});
});
runLoop();
exit(failures === 0 ? 0 : 1);
