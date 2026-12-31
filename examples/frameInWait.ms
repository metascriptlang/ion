// A frame asked for from the platform's own loop, while ionPollEvent waits, comes with the next refresh and not
// with the next event or timer.
// Run: msc build examples/frameInWait.ms && out/debug/frameInWait

import { createWindow, closeWindow, defaultOptions, runLoop, onFrame, setFrameWhenInactive, Window } from "../src/index";
import { exit } from "std/process";

@compile("./frameInWait.c");
@include("./frameInWait.h");

extern function fwAskLater(window: int32, ms: int32): void;
extern function fwAskedMs(): float64;

const ROUNDS = 5;
const ROUND_MS = 1500;
const ASK_AFTER_MS = 700;
const LATE_MS = 150;

let failures = 0;
let round = 0;
let frameAt = 0.0;

const created = createWindow("main", defaultOptions("Ion frame in the wait", 320 as int32, 200 as int32));
if (created === null) throw new Error("frameInWait: no window");
const win: Window = created;
setFrameWhenInactive(win, true);
onFrame((window: int32, timeMs: float64): void => { frameAt = performance.now(); });

function start(): void {
	fwAskLater(win.id, ASK_AFTER_MS);
	setTimeout((): void => {
		round += 1;
		const late = frameAt - fwAskedMs();
		const ok = late >= 0.0 && late < LATE_MS;
		console.log(`${ok ? "PASS" : "FAIL"} round ${round}: ${late < 0.0 ? "no frame" : `the frame came ${Math.round(late)} ms after the ask`}`);
		if (!ok) failures += 1;
		if (round < ROUNDS) start();
		else closeWindow(win);
	}, ROUND_MS);
}
setTimeout(start, 500);
runLoop();
exit(failures === 0 ? 0 : 1);
