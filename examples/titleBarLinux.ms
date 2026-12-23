// TitleBarOverlay on Linux, read back through GTK. It needs a window manager for maximize: KWin runs one
// off screen with `kwin_wayland --virtual --xwayland --exit-with-session out/debug/titleBarLinux`.
import {
	createWindow, defaultOptions, closeWindow, runLoop, windowRoot, windowContentXid, TitleBarOverlay, Window,
	titleBarInset, titleBarDoubleClick, maximize, unmaximize, isMaximized, setDecorations,
} from "../src/index";
import { exit } from "std/process";

when (linux) {
	@compile("./titleBarLinux.c");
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

const WIDTH = 640;
const HEIGHT = 400;
let failures = 0;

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

function finish(): void {
	check("a second titleBarDoubleClick restores", !isMaximized(win));
	console.log(`titleBarLinux: ${failures === 0 ? "all PASS" : failures.toString() + " failed"}`);
	closeWindow(win);
	closeWindow(standard);
}

const steps: Array<() => void> = [frame, maximized, restored, ignored, doubleClicked, finish];

function run(index: number): void {
	if (index == steps.length) return;
	setTimeout((): void => {
		steps[index]();
		run(index + 1);
	}, 900);
}

run(0);
runLoop();
exit(failures === 0 ? 0 : 1);
