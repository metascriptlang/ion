// Frames asked for one at a time, 16 ms apart, as a pan asks for them: one display link serves them all, and
// a window that asks for nothing stops the ticks. FRAME_GAPS=1 only prints the gaps, to compare two builds.
// Run: msc build examples/frameOnDemandMacos.ms && out/debug/frameOnDemandMacos

import { createWindow, closeWindow, defaultOptions, runLoop, requestFrame, onFrame } from "../src/index";
import { env, exit } from "std/process";

when (macos) {
	@compile("./frameOnDemandMacos.m", "-fobjc-arc");
}
@include("./frameOnDemandMacos.h");

extern function odCount(): void;
extern function odLinks(): int32;
extern function odTicks(): int32;
extern function odHz(): int32;

const ASK_MS = 16;
const PAN_MS = 3000;
const IDLE_MS = 1000;

let failures = 0;
let last = 0.0;
let gaps: number[] = [];

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function between(low: number, high: number): number {
	return gaps.filter((g) => g >= low && g < high).length;
}

const win = createWindow("main", defaultOptions("Ion frames on demand", 320 as int32, 200 as int32));
if (win === null) throw new Error("frameOnDemandMacos: no window");
onFrame((window: int32, timeMs: float64): void => {
	if (last > 0.0) gaps.push(timeMs - last);
	last = timeMs;
});
setTimeout((): void => {
	odCount();
	last = 0.0;
	gaps = [];
	const pan = setInterval((): void => { requestFrame(win); }, ASK_MS);
	setTimeout((): void => {
		clearInterval(pan);
		const links = odLinks();
		console.log(`${odHz()} Hz, ${gaps.length} gaps: 8.3:${between(0, 12)} 16.7:${between(12, 20)} 25:${between(20, 28)} longer:${between(28, 1000)}, links made ${links}`);
		if (env.get("FRAME_GAPS") !== "1") {
			check(`one link at most for ${gaps.length} frames (${links})`, links <= 1 && gaps.length > 100);
		}
		setTimeout((): void => {
			odCount();
			setTimeout((): void => {
				if (env.get("FRAME_GAPS") !== "1") check(`an idle window stops ticking (${odTicks()} ticks in ${IDLE_MS} ms)`, odTicks() === (0 as int32));
				last = 0.0;
				gaps = [];
				requestFrame(win);
				setTimeout((): void => {
					check("and a frame asked for after that comes", last > 0.0);
					closeWindow(win);
				}, 300);
			}, IDLE_MS);
		}, 500);
	}, PAN_MS);
}, 1000);
runLoop();
exit(failures === 0 ? 0 : 1);
