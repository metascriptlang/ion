// Why runLoop returned, as loopEndReason() names it. LOOP_END picks the ending: `appleevent` sends
// this process a quit Apple Event, `sigterm` a SIGTERM, `quit` calls quit(), `close` closes the
// last window from code.

import {
	createWindow,
	defaultOptions,
	closeWindow,
	runLoop,
	loopEndReason,
	quit,
} from "../src/index";
import { env, exit } from "std/process";

when (macos) {
	@compile("./loopEndMacos.m", "-fobjc-arc");
}
@include("./loopEndMacos.h");

extern function leSendQuitAppleEvent(): int32;
extern function lePid(): int32;
extern function leSendSigterm(): void;

function main(): int32 {
	const mode = env.get("LOOP_END");
	const win = createWindow(
		"main",
		defaultOptions("Ion loop end", 320 as int32, 200 as int32),
	);
	if (win === null) {
		console.log("loopEndMacos: no window");
		return 1;
	}
	const expected =
		mode == "appleevent"
			? `a quit Apple Event from pid ${lePid()} (`
			: mode == "sigterm"
				? "SIGTERM"
				: mode == "quit"
					? "quit() was called"
					: mode == "close"
						? "the last window closed"
						: "";
	if (expected == "") {
		console.log(
			`loopEndMacos: LOOP_END must be appleevent, sigterm, quit or close, not '${mode}'`,
		);
		return 2;
	}
	setTimeout((): void => {
		if (mode == "appleevent" && leSendQuitAppleEvent() === (0 as int32)) exit(
			1,
		);
		if (mode == "sigterm") leSendSigterm();
		if (mode == "quit") quit();
		if (mode == "close") closeWindow(win);
	}, 500);
	setTimeout((): void => {
		console.log(`FAIL ${mode}: the loop still runs after 5 s`);
		exit(1);
	}, 5000);
	runLoop();
	const reason = loopEndReason();
	const ok = reason.startsWith(expected);
	console.log(
		`${ok ? "PASS" : "FAIL"} ${mode}: loopEndReason() is '${reason}'`,
	);
	return ok ? 0 : 1;
}

exit(main());
