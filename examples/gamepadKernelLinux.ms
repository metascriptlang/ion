// Linux: src/gamepad.ms reads an Xbox 360 pad the kernel makes from /dev/uinput, so the events take a USB
// pad's path (evdev, found through inotify). Needs write access to /dev/uinput.
// Run: msc build examples/gamepadKernelLinux.ms && out/debug/gamepadKernelLinux

import { getGamepads, Gamepad, StandardButton } from "../src/gamepad";
import { exit } from "std/process";

@compile("./gamepadKernelLinux.c");
@include("./gamepadKernelLinux.h");

extern function gkOpen(): int32;
extern function gkEvent(type: int32, code: int32, value: int32): void;
extern function gkClose(): void;
extern function gkWait(ms: int32): void;

const KEY: int32 = 1 as int32;
const ABS: int32 = 3 as int32;
let failures = 0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function kernelPad(): Gamepad | null {
	for (const pad of getGamepads()) if (pad !== null && pad.id.includes("Vendor: 045e Product: 028e")) return pad;
	return null;
}

function within(ms: number, done: () => boolean): number {
	const started = performance.now();
	while (performance.now() - started < ms) {
		if (done()) return performance.now() - started;
		gkWait(2 as int32);
	}
	return -1;
}

check("no such pad before", kernelPad() === null);
const opened = gkOpen();
check(`the kernel makes the pad (errno ${opened})`, opened === (0 as int32));
const found = within(5000, (): boolean => kernelPad() !== null);
check(`it is found by polling (${found.toFixed(0)} ms, ${kernelPad()?.id ?? "none"})`, found >= 0);
const pad = kernelPad();
if (pad === null) { gkClose(); exit(1); }
const p = pad as Gamepad;

function after(type: int32, code: int32, value: int32, done: () => boolean): boolean {
	gkEvent(type, code, value);
	return within(500, (): boolean => { getGamepads(); return done(); }) >= 0;
}

check("A is South", after(KEY, 0x130 as int32, 1 as int32, (): boolean => p.buttons[StandardButton.South].pressed));
check("and is released", after(KEY, 0x130 as int32, 0 as int32, (): boolean => !p.buttons[StandardButton.South].pressed));
check("the left stick to the right is 1", after(ABS, 0 as int32, 32767 as int32, (): boolean => p.axes[0] === 1));
check("the right stick up is -1", after(ABS, 4 as int32, -32768 as int32, (): boolean => p.axes[3] === -1));
check("half a left trigger is near 0.5", after(ABS, 2 as int32, 128 as int32, (): boolean => {
	const v = p.buttons[StandardButton.LeftTrigger].value;
	return v > 0.48 && v < 0.52;
}));
check("the hat's left is the left button", after(ABS, 16 as int32, -1 as int32, (): boolean => p.buttons[StandardButton.Left].pressed));
gkClose();
const gone = within(3000, (): boolean => { getGamepads(); return !p.connected; });
check(`unplugged, it is gone (${gone.toFixed(0)} ms)`, gone >= 0);
console.log(failures === 0 ? "gamepadKernelLinux: all PASS" : `gamepadKernelLinux: ${failures} FAIL`);
exit(failures === 0 ? 0 : 1);
