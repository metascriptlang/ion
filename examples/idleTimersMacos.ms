// A hidden, idle app keeps its timers: a 250 ms setInterval runs for IDLE_MS (default 180 s) after
// the app hides itself, and the longest gap between two ticks is reported. IDLE_ACTIVITY=1 holds
// a user-initiated activity first, which keeps the app out of App Nap.

import {
	createWindow,
	defaultOptions,
	closeWindow,
	runLoop,
} from "../src/index";
import { env, exit } from "std/process";

when (macos) {
	@compile("./idleTimersMacos.m", "-fobjc-arc");
}
@include("./idleTimersMacos.h");

extern function itHide(): void;
extern function itHoldActivity(): void;

const TICK_MS = 250;
const ALLOWED_GAP_MS = 2000;

function main(): int32 {
	const idleMs: number =
		env.get("IDLE_MS") == ""
			? 180000
			: (parseInt(env.get("IDLE_MS")) as number);
	const win = createWindow(
		"main",
		defaultOptions("Ion idle timers", 320 as int32, 200 as int32),
	);
	if (win === null) {
		console.log("idleTimersMacos: no window");
		return 1;
	}
	if (env.get("IDLE_ACTIVITY") == "1") itHoldActivity();
	let ticks = 0;
	let last: number = Date.now();
	let longest: number = 0;
	let started: number = 0;
	setTimeout((): void => {
		itHide();
		started = Date.now();
		last = started;
	}, 500);
	setInterval((): void => {
		if (started == 0) return;
		const now = Date.now();
		const gap = now - last;
		if (gap > longest) {
			longest = gap;
			console.log(
				`idleTimersMacos: new longest gap ${gap} ms at ${Math.round((now - started) / 1000)} s`,
			);
		}
		last = now;
		ticks += 1;
		if (now - started >= idleMs) closeWindow(win);
	}, TICK_MS);
	runLoop();
	const ok = longest <= ALLOWED_GAP_MS;
	console.log(
		`${ok ? "PASS" : "FAIL"} ${ticks} ticks in ${idleMs} ms hidden, longest gap ${longest} ms (allowed ${ALLOWED_GAP_MS})`,
	);
	return ok ? 0 : 1;
}

exit(main());
