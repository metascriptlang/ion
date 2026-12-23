// Windows: WindowOptions.fullscreen opens a window over its whole monitor, taskbar included, without a frame
// and without an overlay titlebar's strip; the same options without it open a framed window.
// It covers the screen for a second. Run: msc build examples/fullscreenWindows.ms, then the .exe.

import { createWindow, closeWindow, defaultOptions, focus, runLoop, titleBarInset, isMaximized, pixelWidth, TitleBarOverlay, Window } from "../src/index";
import { exit } from "std/process";

when (windows) {
	@compile("./titleBarWindows.c");
}
@include("./titleBarWindows.h");

extern function tbClientIsMonitor(window: int32): int32;
extern function tbCoversTaskbar(window: int32): int32;
extern function tbClientWidth(window: int32): int32;
extern function tbGap(window: int32, side: int32): int32;

let failures = 0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function open(label: string, fullscreen: boolean): Window {
	const options = defaultOptions(`Ion ${label}`, 640 as int32, 400 as int32);
	options.titleBar = TitleBarOverlay;
	options.fullscreen = fullscreen;
	const win = createWindow(label, options);
	if (win === null) throw new Error("fullscreenWindows: no window " + label);
	return win;
}

const framed = open("framed", false);
const win = open("fullscreen", true);
focus(win);
setTimeout((): void => {
	check("control: without it the content is not the monitor", tbClientIsMonitor(framed.id) === (0 as int32));
	check("the content is the whole monitor", tbClientIsMonitor(win.id) === (1 as int32));
	check("no frame is left round it", tbGap(win.id, 0 as int32) === (0 as int32) && tbGap(win.id, 3 as int32) === (0 as int32));
	check("it covers the taskbar", tbCoversTaskbar(win.id) === (1 as int32));
	check(`the app is told that size (${pixelWidth(win)} of ${tbClientWidth(win.id)})`, pixelWidth(win) === tbClientWidth(win.id));
	check(`no strip to keep clear (${titleBarInset(win).height}), and not maximized`, titleBarInset(win).height === (0 as int32) && !isMaximized(win));
	closeWindow(win);
	closeWindow(framed);
}, 1000);
runLoop();
console.log(failures === 0 ? "fullscreenWindows: all PASS" : `fullscreenWindows: ${failures} FAIL`);
exit(failures === 0 ? 0 : 1);
