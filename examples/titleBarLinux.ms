// TitleBarOverlay on Linux, read back through GTK. It needs a window manager for maximize: KWin runs one
// off screen with `kwin_wayland --virtual --xwayland --exit-with-session out/debug/titleBarLinux`. The
// pointer checks need KWIN_WAYLAND_NO_PERMISSION_CHECKS=1 on that KWin and a 1280x800 output at scale 1.
import {
	createWindow, defaultOptions, closeWindow, runLoop, windowRoot, windowContentXid, TitleBarOverlay, Window,
	titleBarInset, startWindowDrag, titleBarDoubleClick, onPointer, PointerEvent, PointerKind, maximize, unmaximize, isMaximized, setDecorations,
} from "../src/index";
import { exit } from "std/process";

when (linux) {
	@compile("./titleBarLinux.c");
	@passL("-lwayland-client");
}
@include("./titleBarLinux.h");

extern function tlBind(root: Ptr<void>): void;
extern function tlRootX(): int32;
extern function tlRootY(): int32;
extern function tlRootW(): int32;
extern function tlRootH(): int32;
extern function tlWindowH(): int32;
extern function tlShadow(): int32;
extern function tlHasClass(name: cstring): int32;
extern function tlIsWayland(): int32;
extern function tlContentPlaced(xid: int64): int32;
extern function tlDoubleClickSetting(action: cstring): void;
extern function tlFakePointer(): int32;
extern function tlPointer(x: int32, y: int32, button: int32): void;

const WIDTH = 640;
const HEIGHT = 400;
const MOVE = 0;
const PRESS = 1;
const RELEASE = 2;
const STRIP_X = 200;
const STRIP_Y = 16;
const OUTSIDE = 4;

let failures = 0;
let dragOnPress = false;
let seen: string[] = [];
let atX = -1;
let atY = -1;
let originX = 0;
let originY = 0;
let pointerX = 640;
let pointerY = 400;
let width = WIDTH;
let height = HEIGHT;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function open(label: string, titleBar: int32): Window {
	const created = createWindow(label, { ...defaultOptions(`Ion title bar ${label}`, WIDTH, HEIGHT), titleBar });
	if (created === null) throw new Error("no window");
	return created;
}

const standard = open("standard", 0);
const win = open("overlay", TitleBarOverlay);
const wayland = tlIsWayland() == 1;
const xid: int64 = wayland ? 0 : windowContentXid(win);

function describe(): string {
	return `${tlRootW()}x${tlRootH()} at ${tlRootX()},${tlRootY()} in a window ${tlWindowH()} high, shadow ${tlShadow()}`;
}

function clientIs(width: number, height: number): boolean {
	return tlRootW() == width && tlRootH() == height && tlRootX() == 0 && tlRootY() == 0 && tlWindowH() == height;
}

function placed(state: string): void {
	if (!wayland) check(`${state}: the X11 content window lies on the content`, tlContentPlaced(xid) == 1);
}

function frame(): void {
	tlBind(windowRoot(standard));
	console.log(`INFO ${wayland ? "Wayland" : "X11"}, standard window: ${describe()}, client-side ${tlHasClass("csd")}`);
	check("a standard window has no inset", titleBarInset(standard).height == 0);
	tlBind(windowRoot(win));
	check(`the content fills the window from its top edge (${describe()})`, clientIs(WIDTH, HEIGHT));
	check("GTK draws the frame, so it keeps the shadow and the resize edges around the content", tlHasClass("csd") == 1 && tlShadow() > 0);
	placed("restored");
	const inset = titleBarInset(win);
	check(`titleBarInset is GTK's header bar (${inset.height}, leading ${inset.leading})`, inset.height >= 24 && inset.height <= 60 && inset.leading == 0);
	setDecorations(win, false);
	check("without decorations there is no inset", titleBarInset(win).height == 0);
	setDecorations(win, true);
	check("decorations bring the inset back", titleBarInset(win).height == inset.height);
	maximize(win);
}

function maximized(): void {
	check(`maximized: isMaximized and no shadow around the content (${describe()})`, isMaximized(win) && tlRootW() > WIDTH && tlRootH() > HEIGHT && tlRootY() == 0 && tlShadow() == 0);
	placed("maximized");
	unmaximize(win);
}

function restored(): void {
	check(`unmaximize restores the size (${describe()})`, !isMaximized(win) && clientIs(WIDTH, HEIGHT));
	placed("restored again");
	tlDoubleClickSetting("none");
	titleBarDoubleClick(win);
}

function ignored(): void {
	check("titleBarDoubleClick follows the setting: none does nothing", !isMaximized(win));
	tlDoubleClickSetting("toggle-maximize");
	titleBarDoubleClick(win);
}

function doubleClicked(): void {
	check("titleBarDoubleClick follows the setting: toggle-maximize maximizes", isMaximized(win));
	titleBarDoubleClick(win);
}

function doubleClickedAgain(): void {
	check("a second titleBarDoubleClick restores", !isMaximized(win));
	closeWindow(standard);
}

function pointer(x: int32, y: int32, button: int32): void {
	pointerX = x;
	pointerY = y;
	tlPointer(x, y, button);
}

function by(dx: int32, dy: int32, button: int32): () => void {
	return (): void => pointer(pointerX + dx, pointerY + dy, button);
}

function onContent(x: int32, y: int32, button: int32): () => void {
	return (): void => pointer(originX + x, originY + y, button);
}

function locate(): void {
	originX = pointerX - atX;
	originY = pointerY - atY;
}

function clicks(): string {
	return seen.join(" ");
}

function found(): void {
	check(`the content gets the pointer (${atX},${atY})`, atX >= 0 && atY >= 0);
	locate();
	dragOnPress = true;
	seen = [];
}

function dragged(): void {
	check(`startWindowDrag moves the window with the pointer (it is over ${atX},${atY} of ${STRIP_X},${STRIP_Y})`,
		Math.abs(atX - STRIP_X) <= 2 && Math.abs(atY - STRIP_Y) <= 2);
	check(`the content sees one press and one release (${clicks()})`, clicks() == "press release");
	locate();
	seen = [];
}

function clicked(): void {
	check(`a click on the strip moves nothing and is released (${atX},${atY}; ${clicks()})`,
		Math.abs(atX - STRIP_X) <= 2 && Math.abs(atY - STRIP_Y) <= 2 && clicks() == "press release");
	dragOnPress = false;
	seen = [];
}

function edgeDrag(name: string, sideX: int32, sideY: int32): Array<() => void> {
	const along = (side: int32, length: int32): int32 => side < 0 ? -OUTSIDE : side > 0 ? length + OUTSIDE - 1 : length / 2;
	const checked = (): void => {
		width += sideX == 0 ? 0 : 20;
		height += sideY == 0 ? 0 : 20;
		if (sideX < 0) originX -= 20;
		if (sideY < 0) originY -= 20;
		check(`the ${name} resizes the window (${tlRootW()}x${tlRootH()} of ${width}x${height})`, tlRootW() == width && tlRootH() == height);
		width = tlRootW();
		height = tlRootH();
	};
	return [
		(): void => pointer(originX + along(sideX, width), originY + along(sideY, height), MOVE),
		by(0, 0, PRESS), by(10 * sideX, 10 * sideY, MOVE), by(10 * sideX, 10 * sideY, MOVE), by(0, 0, RELEASE), checked,
	];
}

function resized(): void {
	check(`the content sees no click from the resize edges (${clicks()})`, clicks() == "");
	maximize(win);
}

function overMaximized(): void {
	pointer(300, STRIP_Y, MOVE);
	dragOnPress = true;
}

function pulled(): void {
	check(`dragging a maximized window restores it (${describe()}, ${clicks()})`,
		!isMaximized(win) && tlRootW() == width && tlRootH() == height && clicks() == "press release");
}

function finish(): void {
	console.log(`titleBarLinux: ${failures === 0 ? "all PASS" : failures.toString() + " failed"}`);
	closeWindow(win);
}

const pointerSteps: Array<() => void> = [
	(): void => pointer(600, 380, MOVE), (): void => pointer(640, 400, MOVE), found,
	onContent(STRIP_X, STRIP_Y, MOVE), by(0, 0, PRESS), by(40, 30, MOVE), by(40, 30, MOVE), by(0, 0, RELEASE), by(1, 0, MOVE), by(-1, 0, MOVE), dragged,
	by(0, 0, PRESS), by(0, 0, RELEASE), by(1, 0, MOVE), by(-1, 0, MOVE), clicked,
	...edgeDrag("left edge", -1, 0), ...edgeDrag("top edge", 0, -1), ...edgeDrag("right edge", 1, 0), ...edgeDrag("bottom edge", 0, 1),
	...edgeDrag("top left corner", -1, -1), ...edgeDrag("bottom right corner", 1, 1), resized,
	overMaximized, by(0, 0, PRESS), by(0, 60, MOVE), by(0, 60, MOVE), by(0, 0, RELEASE), pulled,
];

const hasPointer = tlFakePointer() == 1;
if (!hasPointer) console.log("SKIP the pointer checks: this window server offers no fake_input");
const steps: Array<() => void> = [frame, maximized, restored, ignored, doubleClicked, doubleClickedAgain, ...(hasPointer ? pointerSteps : []), finish];

function run(index: number): void {
	if (index == steps.length) return;
	setTimeout((): void => {
		steps[index]();
		run(index + 1);
	}, index <= 6 ? 900 : 250);
}

onPointer((e: PointerEvent): void => {
	if (e.window != win.id) return;
	if (e.kind == PointerKind.Motion) {
		atX = Math.round(e.x) as int32;
		atY = Math.round(e.y) as int32;
	}
	if (e.kind != PointerKind.Button) return;
	seen.push(e.pressed ? "press" : "release");
	if (e.pressed && dragOnPress) startWindowDrag(win);
});
run(0);
runLoop();
exit(failures === 0 ? 0 : 1);
