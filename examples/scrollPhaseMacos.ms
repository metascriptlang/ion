// macOS check of the wheel record's scroll phases: a trackpad gesture posted to the app's own queue
// (inputProbeMacos.m) arrives with the fingers' phase while they move and the OS's momentum phase
// after they lift, and a mouse wheel notch has neither.
// Run: msc build examples/scrollPhaseMacos.ms && out/debug/scrollPhaseMacos

import {
	createWindow, defaultOptions, windowRoot, runLoop, closeWindow, onPointer,
	PointerEvent, PointerKind, ScrollPhase, Window,
} from "../src/index";
import { exit } from "std/process";

when (macos) {
	@compile("./inputProbeMacos.m", "-fobjc-arc");
	@passL("-framework WebKit");
}
@include("./inputProbeMacos.h");

extern function ipScroll(root: Ptr<void>, x: int32, y: int32, unitPixels: int32, down: int32, right: int32, mods: int32): void;
extern function ipScrollPhase(root: Ptr<void>, x: int32, y: int32, down: int32, phase: int32, momentumPhase: int32): void;

const CG_BEGAN: int32 = 1 as int32;
const CG_CHANGED: int32 = 2 as int32;
const CG_ENDED: int32 = 4 as int32;
const CG_MAY_BEGIN: int32 = 128 as int32;
const CG_MOMENTUM_BEGIN: int32 = 1 as int32;
const CG_MOMENTUM_CONTINUE: int32 = 2 as int32;
const CG_MOMENTUM_END: int32 = 3 as int32;
const NONE: int32 = 0 as int32;

let failures = 0;
let seen = "";

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function name(p: ScrollPhase): string {
	return match (p) {
		ScrollPhase.MayBegin => "mayBegin",
		ScrollPhase.Began => "began",
		ScrollPhase.Changed => "changed",
		ScrollPhase.Stationary => "stationary",
		ScrollPhase.Ended => "ended",
		ScrollPhase.Cancelled => "cancelled",
		_ => "none",
	};
}

function openMain(): Window {
	const created = createWindow("main", defaultOptions("Ion scroll phase", 360 as int32, 240 as int32));
	if (created === null) throw new Error("scrollPhaseMacos: no window");
	return created;
}

const win = openMain();
const root = windowRoot(win);

onPointer((e: PointerEvent): void => {
	if (e.kind === PointerKind.Wheel) seen += `${name(e.phase)}/${name(e.momentumPhase)} `;
});

setTimeout((): void => {
	ipScrollPhase(root, 100 as int32, 100 as int32, 0 as int32, CG_MAY_BEGIN, NONE);
	ipScrollPhase(root, 100 as int32, 100 as int32, 4 as int32, CG_BEGAN, NONE);
	ipScrollPhase(root, 100 as int32, 100 as int32, 6 as int32, CG_CHANGED, NONE);
	ipScrollPhase(root, 100 as int32, 100 as int32, 0 as int32, CG_ENDED, NONE);
	ipScrollPhase(root, 100 as int32, 100 as int32, 5 as int32, NONE, CG_MOMENTUM_BEGIN);
	ipScrollPhase(root, 100 as int32, 100 as int32, 3 as int32, NONE, CG_MOMENTUM_CONTINUE);
	ipScrollPhase(root, 100 as int32, 100 as int32, 0 as int32, NONE, CG_MOMENTUM_END);
	ipScroll(root, 100 as int32, 100 as int32, 0 as int32, 1 as int32, 0 as int32, 0 as int32);
	setTimeout((): void => {
		const want = "mayBegin/none began/none changed/none ended/none none/began none/changed none/ended none/none ";
		check(`phases '${seen}' == '${want}'`, seen === want);
		console.log(`scrollPhaseMacos: done, ${failures} failed`);
		closeWindow(win);
	}, 500);
}, 500);

runLoop();
exit(failures === 0 ? 0 : 1);
