// TitleBarOverlay on Windows, checked with real pointer and keyboard input: run it on an idle desktop.
import {
	createWindow, defaultOptions, commit, closeWindow, runLoop, onPointer, PointerEvent, PointerKind, TitleBarOverlay, Window,
	titleBarInset, startWindowDrag, titleBarDoubleClick, setMaximizeButtonRect, maximize, unmaximize, isMaximized, setDecorations, focus,
} from "../src/index";
import { exit } from "std/process";

when (windows) {
	@compile("./titleBarWindows.c");
}
@include("./titleBarWindows.h");

extern function tbGap(window: int32, side: int32): int32;
extern function tbClientWidth(window: int32): int32;
extern function tbClientHeight(window: int32): int32;
extern function tbX(window: int32): int32;
extern function tbY(window: int32): int32;
extern function tbDpi(window: int32): int32;
extern function tbHit(window: int32, x: int32, y: int32): int32;
extern function tbClientIsWorkArea(window: int32): int32;
extern function tbWorkWidth(window: int32): int32;
extern function tbPointer(window: int32, x: int32, y: int32, button: int32): void;
extern function tbPointerBy(dx: int32, dy: int32, button: int32): void;
extern function tbSnapLeft(): void;
extern function tbEscape(): void;
extern function tbPointerBelowTop(window: int32): int32;
extern function tbForeground(window: int32): int32;
extern function tbScreenshot(path: cstring): int32;
extern function tbKeepPointer(): void;
extern function tbRestorePointer(): void;

const WIDTH = 640;
const HEIGHT = 400;
const HIT_CLIENT = 1;
const HIT_MAX_BUTTON = 9;
const HIT_TOP = 12;
const BUTTON_X = 548;
const BUTTON_WIDTH = 46;
const MOVE = 0;
const PRESS = 1;
const RELEASE = 2;

let failures = 0;
let dragOnPress = false;
let seen: string[] = [];

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function open(label: string, titleBar: int32): Window {
	const created = createWindow(label, { ...defaultOptions(`Ion title bar ${label}`, WIDTH, HEIGHT), titleBar, backgroundColor: 0x2B5F8A });
	if (created === null) throw new Error("no window");
	commit(created);
	return created;
}

const standard = open("standard", 0);
const win = open("overlay", TitleBarOverlay);
const id = win.id;
const scale = tbDpi(id) / 96;
const middle = BUTTON_X + BUTTON_WIDTH / 2;

function near(value: number, wanted: number, slack: number): boolean {
	return Math.abs(value - wanted) <= slack;
}

function clientIs(width: number, height: number): boolean {
	return tbClientWidth(id) == Math.round(width * scale) && tbClientHeight(id) == Math.round(height * scale);
}

function size(): string {
	return `${tbClientWidth(id)}x${tbClientHeight(id)}`;
}

function frame(): void {
	check(`the sides and the bottom keep the standard frame (${[0, 2, 3].map((side) => tbGap(id, side)).join(", ")})`,
		[0, 2, 3].every((side) => tbGap(id, side) == tbGap(standard.id, side)));
	check(`the content reaches the top border (${tbGap(id, 1)} px above it; ${tbGap(standard.id, 1)} on a standard window)`, tbGap(id, 1) <= Math.ceil(scale) + 1);
	check(`the client area is the size asked for (${size()})`, clientIs(WIDTH, HEIGHT));
	const inset = titleBarInset(win);
	check(`titleBarInset is the standard titlebar's height (${inset.height}, leading ${inset.leading})`,
		near(inset.height * scale, tbGap(standard.id, 1), 1) && inset.leading == 0);
	check("a standard window has no inset", titleBarInset(standard).height == 0);
	check(`the top edge resizes, the strip and the content are the app's (${tbHit(id, 200, 2)}, ${tbHit(id, 200, 16)}, ${tbHit(id, 200, 200)})`,
		tbHit(id, 200, 2) == HIT_TOP && tbHit(id, 200, 16) == HIT_CLIENT && tbHit(id, 200, 200) == HIT_CLIENT);
	setMaximizeButtonRect(win, BUTTON_X, 0, BUTTON_WIDTH, 31);
	check(`the app's maximize button answers HTMAXBUTTON (${tbHit(id, middle, 16)}; beside it ${tbHit(id, BUTTON_X - 2, 16)})`,
		tbHit(id, middle, 16) == HIT_MAX_BUTTON && tbHit(id, BUTTON_X - 2, 16) == HIT_CLIENT);
	setDecorations(win, false);
	check(`without decorations there is no inset and no hit area (${titleBarInset(win).height}, ${tbHit(id, middle, 16)}, ${size()})`,
		titleBarInset(win).height == 0 && tbHit(id, middle, 16) == HIT_CLIENT && clientIs(WIDTH, HEIGHT));
	setDecorations(win, true);
	check(`decorations bring the overlay back (${titleBarInset(win).height}, ${size()})`, titleBarInset(win).height == inset.height && clientIs(WIDTH, HEIGHT));
	maximize(win);
}

function maximized(): void {
	check("maximized: isMaximized and the content is the work area", isMaximized(win) && tbClientIsWorkArea(id) == 1);
	check(`maximized: the top edge no longer resizes (${tbHit(id, 200, 0)})`, tbHit(id, 200, 0) == HIT_CLIENT);
	unmaximize(win);
}

function restored(): void {
	check(`unmaximize restores the size (${size()})`, !isMaximized(win) && clientIs(WIDTH, HEIGHT));
	titleBarDoubleClick(win);
}

function doubleClicked(): void {
	check("titleBarDoubleClick maximizes", isMaximized(win));
	titleBarDoubleClick(win);
}

function hoverButton(): void {
	check("a second titleBarDoubleClick restores", !isMaximized(win));
	focus(win);
	tbKeepPointer();
	tbPointer(id, middle, 60, MOVE);
}

function onButton(): void {
	seen = [];
	tbPointer(id, middle, 16, MOVE);
}

function pressButton(): void {
	check(`the pointer over the maximize button reaches the content (${seen.join(" ")})`, seen.length > 0 && seen[seen.length - 1] == "motion");
	check("the snap layouts screenshot is written", tbScreenshot("snapLayouts.bmp") == 1);
	seen = [];
	tbPointer(id, middle, 16, PRESS);
}

function releaseButton(): void {
	tbPointer(id, middle, 16, RELEASE);
}

function leaveButton(): void {
	check(`a click on the maximize button is a press and a release (${seen.join(" ")})`, seen.filter((e) => e == "press").length == 1 && seen.filter((e) => e == "release").length == 1);
	check("the click leaves the maximizing to the app", !isMaximized(win));
	tbEscape();
	tbPointer(id, 100, 300, MOVE);
}

function overContent(): void {
	seen = [];
	tbPointer(id, 120, 300, MOVE);
}

function leaveWindow(): void {
	tbPointer(id, 300, HEIGHT + 60, MOVE);
}

let startX = 0;
let startY = 0;

function dragStrip(): void {
	check(`leaving the window is one leave (${seen.join(" ")})`, seen.join(" ") == "motion leave");
	dragOnPress = true;
	seen = [];
	startX = tbX(id);
	startY = tbY(id);
	tbPointer(id, 200, 16, PRESS);
}

function moveStrip(): void { tbPointerBy(40, 30, MOVE); }
function moveStripOn(): void { tbPointerBy(40, 30, MOVE); }
function dropStrip(): void { tbPointerBy(0, 0, RELEASE); }

function dragged(): void {
	check(`startWindowDrag moves the window with the pointer (${tbX(id) - startX}, ${tbY(id) - startY} of 80, 60)`, near(tbX(id) - startX, 80, 4) && near(tbY(id) - startY, 60, 4));
	check(`the content gets the release after the drag (${seen.join(" ")})`, seen.filter((e) => e == "release").length == 1);
	seen = [];
	startX = tbX(id);
	tbPointer(id, 200, 16, PRESS);
	tbPointer(id, 200, 16, RELEASE);
}

function clicked(): void {
	check(`a click on the strip moves nothing and is released (${seen.join(" ")})`, tbX(id) == startX && seen.filter((e) => e == "release").length == 1);
	maximize(standard);
	focus(standard);
}

let standardOffset = 0;

function dragStandard(): void {
	const captionAbove = titleBarInset(win).height - tbGap(id, 0) / scale;
	tbPointer(standard.id, 300, (16 - captionAbove) as int32, PRESS);
}

function standardPulled(): void {
	standardOffset = tbPointerBelowTop(standard.id);
	check(`control: dragging a maximized standard window restores it (pointer ${standardOffset} px below its top)`, !isMaximized(standard));
	maximize(win);
	focus(win);
}

function dragMaximized(): void { tbPointer(id, 300, 16, PRESS); }
function pullDown(): void { tbPointerBy(0, 60, MOVE); }
function pullDownOn(): void { tbPointerBy(0, 60, MOVE); }

function pulled(): void {
	dragOnPress = false;
	const offset = tbPointerBelowTop(id);
	check(`dragging a maximized window restores it as a standard one (${size()}, pointer ${offset} px below its top)`,
		!isMaximized(win) && clientIs(WIDTH, HEIGHT) && near(offset, standardOffset, 2));
	tbPointer(id, 200, 2, PRESS);
}

function pullTop(): void { tbPointerBy(0, -20, MOVE); }
function pullTopOn(): void { tbPointerBy(0, -20, MOVE); }

function resized(): void {
	const grown = tbClientHeight(id) - Math.round(HEIGHT * scale);
	check(`dragging the top edge resizes the window (${grown} of 40)`, near(grown, 40, 4) && tbClientWidth(id) == Math.round(WIDTH * scale));
	focus(win);
	tbSnapLeft();
}

function snapped(): void {
	const width = tbGap(id, 0) + tbClientWidth(id);
	check(`Win+Left snaps the window to the left half (${tbClientWidth(id)} of ${tbWorkWidth(id)})`, near(width, tbWorkWidth(id) / 2 + tbGap(id, 0), 10 * scale));
	check(`the snapped window is written`, tbScreenshot("snapped.bmp") == 1);
	tbEscape();
	tbRestorePointer();
	console.log(`titleBarWindows: ${failures === 0 ? "all PASS" : failures.toString() + " failed"}`);
	closeWindow(win);
	closeWindow(standard);
}

const steps: Array<() => void> = [
	frame, maximized, restored, doubleClicked, hoverButton, onButton, pressButton, releaseButton, leaveButton, overContent, leaveWindow, dragStrip,
	moveStrip, moveStripOn, dropStrip, dragged, clicked,
	dragStandard, pullDown, pullDownOn, dropStrip, standardPulled, dragMaximized, pullDown, pullDownOn, dropStrip, pulled, pullTop, pullTopOn, dropStrip, resized, snapped,
];

function run(index: number): void {
	if (index == steps.length) return;
	const step = steps[index];
	const wait = step == pressButton || step == snapped ? 1500 : 450;
	setTimeout((): void => {
		step();
		run(index + 1);
	}, wait);
}

onPointer((e: PointerEvent): void => {
	if (e.window != id) return;
	if (e.kind == PointerKind.Motion && (seen.length == 0 || seen[seen.length - 1] != "motion")) seen.push("motion");
	if (e.kind == PointerKind.Leave) seen.push("leave");
	if (e.kind != PointerKind.Button) return;
	seen.push(e.pressed ? "press" : "release");
	if (e.pressed && dragOnPress) startWindowDrag(win);
});
run(0);
runLoop();
exit(failures === 0 ? 0 : 1);
