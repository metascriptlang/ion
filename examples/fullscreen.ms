// Full screen on and off while the app runs, read back natively on the three platforms: it covers the monitor,
// gives back size, position and maximized state, and windowFrame answers with the windowed frame meanwhile.
// It takes the screen for about ten seconds. Linux needs a window manager (titleBarLinux.ms says how to run KWin).
// Run: msc build examples/fullscreen.ms && out/debug/fullscreen

import {
	createWindow, closeWindow, defaultOptions, focus, hide, show, runLoop, onWindowEvent, setSize, setPosition, setDecorations,
	maximize, unmaximize, isMaximized, setFullscreen, isFullscreen, titleBarInset, windowFrame, TitleBarOverlay,
	Window, WindowFrame, WindowEventResized,
} from "../src/index";
import { exit } from "std/process";

when (macos) {
	@compile("./fullscreenProbe.m", "-fobjc-arc");
}
when (windows) {
	@compile("./fullscreenProbeWindows.c");
}
when (linux) {
	@compile("./fullscreenProbeLinux.c");
}
@include("./fullscreenProbe.h");

extern function fpCoversMonitor(window: int32): int32;
extern function fpFrames(window: int32): cstring;
extern function fpFramed(window: int32): int32;
extern function fpMaximized(window: int32): int32;
extern function fpVisible(window: int32): int32;
extern function fpContentHasKeys(window: int32): int32;
extern function fpUserEnters(window: int32): int32;
extern function fpShellMoves(window: int32): int32;

const LIMIT_MS = 6000;
const SETTLE_MS = 300;

let failures = 0;
let resizedAs = "";
let framesSeen: string[] = [];

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function frameOf(win: Window): string {
	const f = windowFrame(win);
	if (f === null) return "none";
	const g: WindowFrame = f;
	return expected(g.x, g.y, `${g.width}x${g.height}${g.maximized ? " maximized" : ""}`);
}

// GTK4 gives a window no position.
function expected(x: int32, y: int32, size: string): string {
	when (linux) {
		return size;
	} else {
		return `${x},${y} ${size}`;
	}
}

function open(label: string, fullscreen: boolean, frame: WindowFrame | null): Window {
	const win = createWindow(label, {
		...defaultOptions(`Ion ${label}`, 640 as int32, 400 as int32),
		titleBar: TitleBarOverlay, x: 200 as int32, y: 150 as int32, fullscreen, frame,
	});
	if (win === null) throw new Error("fullscreen: no window " + label);
	return win;
}

function sleep(ms: number): Promise<void> {
	return new Promise<void>((resolve) => { setTimeout((): void => { resolve(); }, ms); });
}

async function reaches(win: Window, on: boolean): Promise<boolean> {
	const start = Date.now();
	framesSeen = [];
	while (Date.now() - start < LIMIT_MS) {
		const f = frameOf(win);
		if (!framesSeen.includes(f)) framesSeen.push(f);
		const there = on ? fpCoversMonitor(win.id) : fpFramed(win.id);
		if (isFullscreen(win) === on && there !== (0 as int32)) {
			await sleep(SETTLE_MS);
			return true;
		}
		await sleep(20);
	}
	return false;
}

async function told(as: string): Promise<boolean> {
	const start = Date.now();
	while (resizedAs !== as && Date.now() - start < LIMIT_MS) await sleep(20);
	return resizedAs === as;
}

async function onAndOff(win: Window): Promise<void> {
	const before = expected(200 as int32, 150 as int32, "640x400");
	const inset = titleBarInset(win).height;
	check(`starts windowed: ${frameOf(win)}`, frameOf(win) === before && !isFullscreen(win) && fpFramed(win.id) !== (0 as int32));

	resizedAs = "";
	setFullscreen(win, true);
	const covered = await reaches(win, true);
	check(`setFullscreen(true) covers the monitor (${fpFrames(win.id) as string})`, covered);
	const toldOn = await told("fullscreen");
	check(`a resized event says so (${resizedAs})`, toldOn);
	check(`windowFrame answers with the windowed frame all along (${framesSeen.join("; ")})`, framesSeen.length === 1 && frameOf(win) === before);
	check(`not maximized, no strip to keep clear (${titleBarInset(win).height})`, !isMaximized(win) && titleBarInset(win).height === (0 as int32));
	check("the content has the keys", fpContentHasKeys(win.id) !== (0 as int32));
	if (fpShellMoves(win.id) !== (0 as int32)) check("moved by the shell it still covers the monitor", fpCoversMonitor(win.id) !== (0 as int32));

	resizedAs = "";
	setFullscreen(win, false);
	check("setFullscreen(false) leaves it", await reaches(win, false));
	const toldOff = await told("windowed");
	check(`a resized event says so (${resizedAs})`, toldOff);
	check(`the frame is back: ${frameOf(win)} (${framesSeen.join("; ")})`, frameOf(win) === before);
	check(`the overlay titlebar is back (${titleBarInset(win).height} of ${inset})`, fpFramed(win.id) !== (0 as int32) && titleBarInset(win).height === inset);
	check("the content has the keys again", fpContentHasKeys(win.id) !== (0 as int32));
}

// macOS animates into the Space for about 600 ms.
async function changedItsMind(win: Window): Promise<void> {
	const before = frameOf(win);
	const inset = titleBarInset(win).height;
	setFullscreen(win, true);
	await sleep(200);
	setFullscreen(win, false);
	await sleep(1500);
	check("off 200 ms after on, it leaves", await reaches(win, false));
	check(`to its frame and titlebar: ${frameOf(win)}`, frameOf(win) === before && titleBarInset(win).height === inset);
	setFullscreen(win, true);
	await sleep(200);
	setFullscreen(win, false);
	await sleep(200);
	setFullscreen(win, true);
	await sleep(2500);
	check("on, off and on again, it stays on", await reaches(win, true));
	setFullscreen(win, false);
	check("and leaves", await reaches(win, false) && frameOf(win) === before);
}

async function changedMeanwhile(win: Window): Promise<void> {
	const after = expected(240 as int32, 180 as int32, "700x420");
	setFullscreen(win, true);
	await reaches(win, true);
	setSize(win, 700 as int32, 420 as int32);
	setPosition(win, 240 as int32, 180 as int32);
	setDecorations(win, false);
	setDecorations(win, true);
	check("setSize, setPosition and setDecorations leave it full screen", isFullscreen(win) && fpCoversMonitor(win.id) !== (0 as int32));
	check(`windowFrame has the new frame: ${frameOf(win)}`, frameOf(win) === after);
	setFullscreen(win, false);
	await reaches(win, false);
	check(`it goes back to it: ${frameOf(win)}`, frameOf(win) === after && fpFramed(win.id) !== (0 as int32));
}

async function maximizedBefore(win: Window): Promise<void> {
	const normal = expected(240 as int32, 180 as int32, "700x420");
	maximize(win);
	await sleep(SETTLE_MS * 2);
	setFullscreen(win, true);
	check("a maximized window covers the monitor too", await reaches(win, true));
	check(`and answers maximized with its frame: ${frameOf(win)}`, frameOf(win) === `${normal} maximized` && isMaximized(win));
	setFullscreen(win, false);
	check("it leaves", await reaches(win, false));
	await sleep(SETTLE_MS);
	check(`it is maximized again: ${frameOf(win)}`, fpMaximized(win.id) !== (0 as int32) && frameOf(win) === `${normal} maximized`);

	setFullscreen(win, true);
	await reaches(win, true);
	unmaximize(win);
	check("unmaximize while full screen", !isMaximized(win) && isFullscreen(win));
	setFullscreen(win, false);
	await reaches(win, false);
	await sleep(SETTLE_MS);
	check(`it goes back to its frame: ${frameOf(win)}`, fpMaximized(win.id) === (0 as int32) && frameOf(win) === normal);
}

async function byTheUser(win: Window): Promise<void> {
	const before = frameOf(win);
	resizedAs = "";
	if (fpUserEnters(win.id) === (0 as int32)) return;
	check("entered without setFullscreen, isFullscreen sees it", await reaches(win, true) && await told("fullscreen"));
	check(`windowFrame all along (${framesSeen.join("; ")})`, framesSeen.length === 1 && frameOf(win) === before);
	setFullscreen(win, false);
	check("setFullscreen(false) leaves that too", await reaches(win, false));
	check(`the frame is back: ${frameOf(win)}`, frameOf(win) === before);
}

async function fromTheStart(): Promise<void> {
	const win = open("opened", true, null);
	check("WindowOptions.fullscreen opens it over the monitor", await reaches(win, true));
	setFullscreen(win, false);
	await reaches(win, false);
	check(`and it leaves to the size asked for: ${frameOf(win)}`, frameOf(win) === expected(200 as int32, 150 as int32, "640x400") && fpFramed(win.id) !== (0 as int32));
	closeWindow(win);

	const saved: WindowFrame = { x: 220 as int32, y: 160 as int32, width: 600 as int32, height: 340 as int32, maximized: true };
	const restored = open("restored", true, saved);
	check("with a maximized WindowOptions.frame it opens over the monitor", await reaches(restored, true));
	setFullscreen(restored, false);
	await reaches(restored, false);
	await sleep(SETTLE_MS);
	check(`and leaves to that frame: ${frameOf(restored)}`, frameOf(restored) === `${expected(220 as int32, 160 as int32, "600x340")} maximized`);
	closeWindow(restored);
}

async function whileHidden(win: Window): Promise<void> {
	const before = frameOf(win);
	hide(win);
	await sleep(SETTLE_MS);
	setFullscreen(win, true);
	setFullscreen(win, false);
	await sleep(SETTLE_MS);
	check("on and off while hidden leaves it hidden", fpVisible(win.id) === (0 as int32));
	show(win);
	await sleep(SETTLE_MS);
	check(`and windowed: ${frameOf(win)}`, !isFullscreen(win) && frameOf(win) === before && fpVisible(win.id) !== (0 as int32));
}

async function run(win: Window): Promise<void> {
	await sleep(SETTLE_MS * 2);
	focus(win);
	await sleep(SETTLE_MS);
	await onAndOff(win);
	await changedItsMind(win);
	await changedMeanwhile(win);
	await maximizedBefore(win);
	await byTheUser(win);
	await whileHidden(win);
	await fromTheStart();
	closeWindow(win);
}

const main = open("main", false, null);
onWindowEvent((label: string, eventType: int32): void => {
	if (label === "main" && eventType === WindowEventResized) resizedAs = isFullscreen(main) ? "fullscreen" : "windowed";
});
run(main);
runLoop();
console.log(failures === 0 ? "fullscreen: all PASS" : `fullscreen: ${failures} FAIL`);
exit(failures === 0 ? 0 : 1);
