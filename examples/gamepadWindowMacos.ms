// macOS, where an Ion window and src/gamepad.ms share the one SDL library: a virtual controller read from
// onFrame connects, presses and leaves while the window still gets its keys and closes.
// Run: msc build examples/gamepadWindowMacos.ms && out/debug/gamepadWindowMacos

import {
	createWindow, closeWindow, defaultOptions, windowRoot, focusContent, runLoop, onFrame, onKey, keyName, setFramePolicy, FrameContinuous,
	getGamepads, onGamepadConnected, onGamepadDisconnected, KeyAction, StandardButton, Window,
} from "../src/index";
import { exit } from "std/process";

@compile("./gamepadVirtual.c");
@include("./gamepadVirtual.h");
when (macos) {
	@compile("./inputProbeMacos.m", "-fobjc-arc");
	@passL("-framework WebKit");
}
@include("./inputProbeMacos.h");

extern function gvAttach(name: cstring, vendor: int32, product: int32): int32;
extern function gvDetach(id: int32): void;
extern function gvButton(id: int32, button: int32, down: int32): void;
extern function ipActivate(root: Ptr<void>): void;
extern function ipDeviceKey(root: Ptr<void>, keyCode: int32, mods: int32): void;

let failures = 0;
let frames = 0;
let heard = "";
let keys = "";
let pressedFrames = 0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

const win = createWindow("main", defaultOptions("Ion gamepad", 320 as int32, 200 as int32)) as Window;
const root = windowRoot(win);
setFramePolicy(win, FrameContinuous);
onGamepadConnected((pad): void => { heard += `on ${pad.id.slice(0, 11)};`; });
onGamepadDisconnected((pad): void => { heard += `off ${pad.id.slice(0, 11)};`; });
onKey((e): void => { if (e.action === KeyAction.Press) keys += `${keyName(e.key)} `; });
onFrame((): void => {
	frames += 1;
	for (const pad of getGamepads()) if (pad !== null && pad.buttons[StandardButton.South].pressed) pressedFrames += 1;
});

let id: int32 = 0 as int32;
setTimeout((): void => {
	ipActivate(root);
	focusContent(win);
	id = gvAttach("Ion probe A", 0x045e as int32, 0x0b13 as int32);
}, 500);
setTimeout((): void => {
	check(`the window's frames find it (${heard})`, heard === "on Ion probe A;");
	gvButton(id, 0 as int32, 1 as int32);
	ipDeviceKey(root, 0x0B as int32, 0 as int32);
}, 900);
setTimeout((): void => {
	check(`the button is read each frame (${pressedFrames} of ${frames})`, pressedFrames > 5);
	check(`the window still gets keys (${keys})`, keys === "KeyB ");
	gvDetach(id);
}, 1300);
setTimeout((): void => {
	check(`it leaves (${heard})`, heard === "on Ion probe A;off Ion probe A;");
	closeWindow(win);
}, 1700);
runLoop();
console.log(failures === 0 ? "gamepadWindowMacos: all PASS" : `gamepadWindowMacos: ${failures} FAIL`);
exit(failures === 0 ? 0 : 1);
