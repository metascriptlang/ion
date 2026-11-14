import {
	createWindow, defaultOptions, commit, setFramePolicy, setFrameWhenInactive, FrameContinuous,
	onFrame, runLoop, closeWindow, Window,
} from "../src/index";
import { exit } from "std/process";

when (macos) {
	@compile("./modalLoopMacos.m", "-fobjc-arc");
}
@include("./modalLoopMacos.h");

extern function mlCount(kind: int32): void;
extern function mlRun(scenario: int32): void;
extern function mlDone(): int32;
extern function mlFailures(): int32;

const SCENARIOS: int32[] = [0, 1, 2];
let next = 0;
let win: Window | null = null;

function step(): void {
	if (next >= SCENARIOS.length) {
		console.log(`modalLoopMacos: done, ${mlFailures()} failed`);
		if (win !== null) closeWindow(win);
		return;
	}
	mlRun(SCENARIOS[next]);
	next++;
	setTimeout(waitDone, 200);
}

function waitDone(): void {
	if (mlDone() === (0 as int32)) {
		setTimeout(waitDone, 100);
		return;
	}
	setTimeout(step, 300);
}

function main(): int32 {
	const created = createWindow("main", defaultOptions("Ion modal loop probe", 480 as int32, 300 as int32));
	if (created === null) {
		console.log("modalLoopMacos: no window");
		return 1;
	}
	const own: Window = created;
	win = own;
	commit(own);
	setFramePolicy(own, FrameContinuous);
	setFrameWhenInactive(own, true);
	onFrame((window: int32, timeMs: float64): void => { mlCount(0 as int32); });
	setInterval((): void => { mlCount(1 as int32); }, 20);
	setTimeout(step, 500);
	runLoop();
	return mlFailures() === (0 as int32) ? 0 : 1;
}

exit(main());
