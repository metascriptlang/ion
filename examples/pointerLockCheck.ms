// Pointer lock driven and read back natively (pointerLockProbe.h says how each platform moves the cursor):
// movement goes on past the edge of the screen and means the same as unlocked, x and y hold, a webview under
// the cursor gets nothing, the cursor comes back, and losing the focus ends the lock for good.
// LOCK_WAYLAND=1 only asks for the lock without X11 and wants the refusal.
// Linux: KWIN_WAYLAND_NO_PERMISSION_CHECKS=1 kwin_wayland --virtual --xwayland --exit-with-session out/debug/pointerLockCheck

import {
	createWindow, closeWindow, defaultOptions, focus, hide, show, runLoop, requestX11, windowRoot, commit, listen,
	createWebview, webviewNode, setWebviewBounds, forwardPointer, PointerMove, PointerWheel, lockPointer, unlockPointer, isPointerLocked,
	onPointer, onFocus, PointerEvent, PointerKind, Webview, Window,
} from "../src/index";
import { contentAttach, contentMove } from "./content/content";
import { env, exit } from "std/process";

when (macos) {
	@compile("./pointerLockProbe.m", "-fobjc-arc");
	@compile("./inputProbeMacos.m", "-fobjc-arc");
}
when (windows) {
	@compile("./pointerLockProbeWindows.c");
}
when (linux) {
	@compile("./pointerLockProbeLinux.c");
	@compile("./titleBarLinux.c");
	@passL("-lwayland-client");
}
@include("./pointerLockProbe.h");

extern function ppReady(window: int32): int32;
extern function ppCursorX(): int32;
extern function ppCursorY(): int32;
extern function ppCursorHidden(): int32;
extern function ppPlace(window: int32, x: int32, y: int32): void;
extern function ppMoveBy(window: int32, dx: int32, dy: int32): void;
extern function ppPrimary(window: int32, down: int32): void;
extern function ppWheelUp(window: int32): void;
extern function ppCounted(step: int32): int32;

const X: int32 = 200 as int32;
const Y: int32 = 150 as int32;
const STEP: int32 = 30 as int32;
const PAGE = "data:text/html,<body><script>for(const t of ['mousedown','mousemove','wheel'])"
	+ "addEventListener(t,()=>window.__ion__.post('page',t));window.__ion__.post('page','ready')</script>";

let failures = 0;
let sumX = 0.0;
let sumY = 0.0;
let held = true;
let presses = "";
let turns = "";
let pageSaw = "";
let page: Webview | null = null;
let lockedAtBlur = "none";
let lockedAtFocus = "none";

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function open(label: string): Window {
	const win = createWindow(label, { ...defaultOptions(`Ion lock ${label}`, 640 as int32, 400 as int32), x: 200 as int32, y: 150 as int32 });
	if (win === null) throw new Error("pointerLockCheck: no window " + label);
	return win;
}

function sleep(ms: number): Promise<void> {
	return new Promise<void>((resolve) => { setTimeout((): void => { resolve(); }, ms); });
}

// Less than one step of the 120 or 60, so a step lost or counted twice shows.
function near(sum: number, asked: number): boolean { return Math.abs(sum - asked) <= Math.abs(asked) * 0.006; }

async function pull(win: Window, times: number, dx: int32, dy: int32): Promise<string> {
	sumX = 0.0;
	sumY = 0.0;
	held = true;
	for (let i = 0; i < times; i++) {
		ppMoveBy(win.id, dx, dy);
		await sleep(8);
	}
	await sleep(100);
	return `${sumX}, ${sumY}`;
}

async function run(win: Window): Promise<void> {
	const web = createWebview(win, "page", PAGE);
	if (web === null) throw new Error("pointerLockCheck: no webview");
	page = web;
	contentAttach(windowRoot(win), webviewNode(web), 1 as int32);
	contentMove(webviewNode(web), 0 as int32, 0 as int32, 640 as int32, 400 as int32);
	setWebviewBounds(web, 0 as int32, 0 as int32, 640 as int32, 400 as int32);
	commit(win);
	const other = open("other");
	await sleep(500);
	focus(win);
	check("the platform moves the cursor for this probe", ppReady(win.id) !== (0 as int32));
	await sleep(1500);

	for (let i = 0; i < 200 && !pageSaw.includes("ready"); i++) await sleep(50);
	const refused = lockPointer(other);
	check(`a window without the focus is refused (${refused.ok ? "locked" : refused.error})`, !refused.ok && refused.error.includes("focus"));

	ppPlace(win.id, X, Y);
	await sleep(500);
	const free = await pull(win, 5, STEP, 0 as int32);
	const freeX = sumX;
	check("the webview under the cursor gets the moves", pageSaw.includes("mousemove"));
	const perStep = sumX / 5.0;
	ppPlace(win.id, X, Y);
	await sleep(100);
	await pull(win, 3, STEP, STEP);
	const perDiagonal = sumX / 3.0;
	ppPlace(win.id, X, Y);
	await sleep(200);
	const fromX = ppCursorX();
	const fromY = ppCursorY();

	const locked = lockPointer(win);
	check(`it locks (${locked.ok ? "ok" : locked.error})`, locked.ok && isPointerLocked(win) && !isPointerLocked(other));
	await sleep(100);
	check(`the cursor is hidden (${ppCursorHidden()})`, ppCursorHidden() !== (0 as int32));
	pageSaw = "";
	const same = await pull(win, 5, STEP, 0 as int32);
	// Windows carries the fraction of a pixel its acceleration left from one move to the next.
	check(`the movement is what it is unlocked (${same} against ${free})`, Math.abs(sumX - freeX) <= 2.0 && sumY === 0.0);
	const far = await pull(win, 120, STEP, 0 as int32);
	check(`past the edge of the screen it goes on (${far})`, near(sumX, 120.0 * perStep) && Math.abs(sumY) < 3.0);
	const back = await pull(win, 60, -STEP as int32, STEP);
	check(`and back, and down (${back})`, near(sumX, -60.0 * perDiagonal) && Math.abs(sumX + sumY) <= 2.0);
	check("x and y hold", held);
	presses = "";
	ppPrimary(win.id, 1 as int32);
	await sleep(50);
	ppPrimary(win.id, 0 as int32);
	await sleep(200);
	check(`a press and its release arrive there (${presses})`, presses === `down ${X},${Y};up ${X},${Y};`);
	turns = "";
	for (let i = 0; i < 3; i++) {
		ppWheelUp(win.id);
		await sleep(50);
	}
	await sleep(200);
	check(`so does every notch of the wheel (${turns})`, turns === `up ${X},${Y};`.repeat(3));
	check(`the webview under the cursor got nothing ('${pageSaw}')`, pageSaw === "");

	check("asked for the device's own counts it stays locked", lockPointer(win, { unadjustedMovement: true }).ok && isPointerLocked(win));
	await sleep(100);
	const counted = await pull(win, 60, -STEP as int32, STEP);
	const wanted = 60 * ppCounted(STEP);
	check(`and gives them (${counted} of ${wanted})`, sumX === -wanted as float64 && sumY === wanted as float64 && held);
	check("asked without, it is the system's movement again", lockPointer(win).ok);
	await sleep(100);
	await pull(win, 5, STEP, 0 as int32);
	check(`(${sumX} against ${freeX})`, Math.abs(sumX - freeX) <= 2.0);

	unlockPointer(win);
	await sleep(200);
	check(`the cursor is back (${ppCursorX()},${ppCursorY()} from ${fromX},${fromY}) and shown (${ppCursorHidden()})`,
		Math.abs(ppCursorX() - fromX) <= 1 && Math.abs(ppCursorY() - fromY) <= 1 && ppCursorHidden() !== (1 as int32) && !isPointerLocked(win));

	ppPlace(win.id, X, Y);
	pageSaw = "";
	await pull(win, 5, STEP, 0 as int32);
	ppWheelUp(win.id);
	await sleep(300);
	check("and the webview gets the moves and the wheel again", pageSaw.includes("mousemove") && pageSaw.includes("wheel"));
	ppPlace(win.id, X, Y);
	await sleep(200);

	check("it locks again", lockPointer(win).ok);
	lockedAtBlur = "none";
	lockedAtFocus = "none";
	focus(other);
	await sleep(500);
	check(`losing the focus ends it, and onFocus reads that (locked: ${lockedAtBlur})`, !isPointerLocked(win) && lockedAtBlur === "false" && ppCursorHidden() !== (1 as int32));
	focus(win);
	await sleep(500);
	check(`the focus does not bring it back (locked: ${lockedAtFocus})`, !isPointerLocked(win) && lockedAtFocus === "false");
	check("asked again it locks", lockPointer(win).ok);
	hide(win);
	await sleep(500);
	check(`hiding the window ends it (cursor ${ppCursorX()},${ppCursorY()})`,
		!isPointerLocked(win) && Math.abs(ppCursorX() - fromX) <= 1 && Math.abs(ppCursorY() - fromY) <= 1 && ppCursorHidden() !== (1 as int32));
	show(win);
	focus(win);
	await sleep(800);
	check("shown again it locks", lockPointer(win).ok);
	closeWindow(win);
	await sleep(200);
	check(`closing the window gives the cursor back (${ppCursorX()},${ppCursorY()})`,
		Math.abs(ppCursorX() - fromX) <= 1 && Math.abs(ppCursorY() - fromY) <= 1 && ppCursorHidden() !== (1 as int32));
	closeWindow(other);
}

async function onWayland(win: Window): Promise<void> {
	await sleep(1500);
	const refused = lockPointer(win);
	check(`Wayland is refused by name (${refused.ok ? "locked" : refused.error})`, !refused.ok && refused.error.includes("Wayland") && !isPointerLocked(win));
	closeWindow(win);
}

const wayland = env.get("LOCK_WAYLAND") === "1";
if (!wayland) requestX11();
const win = open("main");
listen((name: string, payload: string): void => { if (name === "page") pageSaw += payload + ";"; });
onPointer((e: PointerEvent): void => {
	if (e.window !== win.id) return;
	if (e.kind === PointerKind.Button) presses += `${e.pressed ? "down" : "up"} ${e.x},${e.y};`;
	if (e.kind === PointerKind.Wheel) {
		turns += `${e.dy > 0.0 ? "up" : "down"} ${e.x},${e.y};`;
		if (page !== null) forwardPointer(page, PointerWheel, e.x, e.y, 0 as int32, e.dy);
	}
	if (e.kind !== PointerKind.Motion) return;
	sumX += e.dx;
	sumY += e.dy;
	// Windows leaves it to the app to pass the pointer on; the others do nothing here.
	if (page !== null) forwardPointer(page, PointerMove, e.x, e.y, 0 as int32, 0.0);
	if (e.x !== (X as float64) || e.y !== (Y as float64)) held = false;
});
onFocus((window: int32, focused: boolean): void => {
	if (window !== win.id) return;
	if (focused) lockedAtFocus = `${isPointerLocked(win)}`;
	else lockedAtBlur = `${isPointerLocked(win)}`;
});
if (wayland) onWayland(win);
else run(win);
runLoop();
console.log(failures === 0 ? "pointerLockCheck: all PASS" : `pointerLockCheck: ${failures} FAIL`);
exit(failures === 0 ? 0 : 1);
