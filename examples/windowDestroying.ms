import {
	createWindow, defaultOptions, getWindow, closeWindow, windowCount, windowRoot, windowContentXid,
	requestX11, runLoop, onWindowEvent, WindowEventDestroying, WindowEventDestroyed,
} from "../src/index";
import { exit } from "std/process";

let failures = 0;
let order: string[] = [];
let alive = true;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function main(): int32 {
	const x11 = requestX11();
	const a = createWindow("a", defaultOptions("Ion destroying a", 320 as int32, 200 as int32));
	const b = createWindow("b", defaultOptions("Ion destroying b", 320 as int32, 200 as int32));
	if (a === null || b === null) {
		console.log("windowDestroying: no window");
		return 1;
	}
	onWindowEvent((label: string, type: int32): void => {
		if (type === WindowEventDestroying) {
			order.push(`destroying ${label}`);
			const win = getWindow(label);
			alive = alive && win !== null && windowRoot(win) !== (null as unknown as Ptr<void>) &&
				(!x11 || windowContentXid(win) !== (0 as int64));
			if (win !== null) closeWindow(win);
		}
		if (type === WindowEventDestroyed) order.push(`destroyed ${label}`);
	});

	setTimeout((): void => {
		closeWindow(a);
		check(`closeWindow(a) closes it (${windowCount()} left)`, getWindow("a") === null && windowCount() === (1 as int32));
		closeWindow(a);
	}, 300);
	setTimeout((): void => { closeWindow(b); }, 600);

	runLoop();
	const seen = order.join(", ");
	check(`the window and its content exist during destroying (x11 ${x11})`, alive);
	check(`one destroying per window, each before its destroyed: ${seen}`,
		seen === "destroying a, destroyed a, destroying b, destroyed b");
	console.log(failures === 0 ? "windowDestroying: all PASS" : `windowDestroying: ${failures} FAIL`);
	return failures === 0 ? 0 : 1;
}

exit(main());
