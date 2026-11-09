import {
	createWindow, defaultOptions, setFramePolicy, setFrameWhenInactive, FrameContinuous, onFrame, runLoop, closeWindow, Window,
} from "../src/index";
import { exit } from "std/process";

const FRAMES = 240;

let failures = 0;
let times: float64[] = [];
let leads: float64[] = [];

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function median(values: float64[]): float64 {
	const sorted = [...values].sort((a: float64, b: float64): number => a - b);
	return sorted[Math.floor(sorted.length / 2)];
}

function main(): int32 {
	const created = createWindow("frames", defaultOptions("Ion frame time", 320 as int32, 200 as int32));
	if (created === null) {
		console.log("frameTime: no window");
		return 1;
	}
	const win: Window = created;
	setFramePolicy(win, FrameContinuous);
	setFrameWhenInactive(win, true);
	onFrame((window: int32, timeMs: float64): void => {
		if (window !== win.id || times.length >= FRAMES) return;
		leads.push(timeMs - performance.now());
		times.push(timeMs);
		if (times.length === FRAMES) closeWindow(win);
	});
	setTimeout((): void => { if (times.length < FRAMES) closeWindow(win); }, 10000);
	runLoop();

	if (times.length < FRAMES) {
		check(`${FRAMES} frames within 10 s (got ${times.length})`, false);
		return 1;
	}
	let steps: float64[] = [];
	for (let i = 1; i < times.length; i++) steps.push(times[i] - times[i - 1]);
	const period = median(steps);
	let inside = 0;
	for (const lead of leads) if (lead >= -1 && lead <= period + 1) inside++;
	const lead = median(leads);
	console.log(`period ${period.toFixed(2)} ms, median lead ${lead.toFixed(2)} ms, min ${Math.min(...leads).toFixed(2)}, max ${Math.max(...leads).toFixed(2)}`);
	check(`the median lead is between 0 and one period (${lead.toFixed(2)} of ${period.toFixed(2)} ms)`, lead >= 0 && lead <= period);
	check(`90% of leads within [-1, period + 1] ms (${inside} of ${leads.length})`, inside * 10 >= leads.length * 9);
	console.log(failures === 0 ? "frameTime: all PASS" : `frameTime: ${failures} FAIL`);
	return failures === 0 ? 0 : 1;
}

exit(main());
