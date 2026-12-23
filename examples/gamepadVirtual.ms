// Reads a controller through src/gamepad.ms with no window: two virtual ones made by SDL connect, move,
// rumble and leave. Real controllers may be connected meanwhile; the checks look at the virtual ones. In a
// browser the page's own getGamepads() is replaced by two made-up ones.
// Run: msc build -f examples/gamepadVirtual.ms && out/debug/gamepadVirtual
//   or msc build -f examples/gamepadVirtual.ms --os=emcc (or --target=js) --output=out/web/gamepadVirtual.js
//   and serve it with gamepadVirtual.html and gamepadVirtualPage.js

import { getGamepads, onGamepadConnected, onGamepadDisconnected, stick, Gamepad, StandardButton } from "../src/gamepad";
when (!js) {
	import { exit } from "std/process";
}

when (js) {
	extern function gvAttach(name: string, vendor: int32, product: int32): int32 from "ionProbe.attach(#, #, #)";
	extern function gvDetach(id: int32): void from "ionProbe.detach(#)";
	extern function gvAxis(id: int32, axis: int32, value: int32): void from "ionProbe.axis(#, #, #)";
	extern function gvButton(id: int32, button: int32, down: int32): void from "ionProbe.button(#, #, #)";
	extern function gvRumble(): number from "(ionProbe.rumble)";
} else {
	when (emcc) {
		@compile("./gamepadVirtualWeb.c");
	} else {
		@compile("./gamepadVirtual.c");
	}
	when (windows || linux) {
		@passC("-DSDL_JOYSTICK_VIRTUAL=1");
		@compile("../vendor/sdl/joystick/virtual/SDL_virtualjoystick.c");
	}
	@include("./gamepadVirtual.h");

	extern function gvAttach(name: cstring, vendor: int32, product: int32): int32;
	extern function gvDetach(id: int32): void;
	extern function gvAxis(id: int32, axis: int32, value: int32): void;
	extern function gvButton(id: int32, button: int32, down: int32): void;
	extern function gvRumble(): number;
}

let failures = 0;
let connections = "";
let departures = "";

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function named(name: string): Gamepad | null {
	for (const pad of getGamepads()) if (pad !== null && pad.id.startsWith(name)) return pad;
	return null;
}

function pressed(pad: Gamepad): string {
	let names = "";
	for (let i = 0; i < pad.buttons.length; i++) if (pad.buttons[i].pressed) names += `${i} `;
	return names;
}

onGamepadConnected((pad): void => { if (pad.id.startsWith("Ion probe")) connections += `${pad.id};`; });
onGamepadDisconnected((pad): void => { if (pad.id.startsWith("Ion probe")) departures += `${pad.connected ? "still connected" : pad.id.slice(0, 11)};`; });

const real = getGamepads().filter((pad): boolean => pad !== null).length;
console.log(`${real} real controllers`);

const one = gvAttach("Ion probe A", 0x045e as int32, 0x0b13 as int32);
const a = named("Ion probe A");
check("a connected controller is found by the next poll", a !== null);
if (a === null) throw new Error("gamepadVirtual: no controller");
const pad = a as Gamepad;
check(`its id is Chromium's form (${connections})`, connections === "Ion probe A (STANDARD GAMEPAD Vendor: 045e Product: 0b13);");
check(`4 axes and 17 buttons (${pad.axes.length}, ${pad.buttons.length})`, pad.axes.length === 4 && pad.buttons.length === 17);

const buttonsOfSdl: int32[] = [0, 1, 2, 3, 9, 10, 4, 6, 7, 8, 11, 12, 13, 14, 5];
const standard: int32[] = [0, 1, 2, 3, 4, 5, 8, 9, 10, 11, 12, 13, 14, 15, 16];
let wrong = "";
for (let i = 0; i < buttonsOfSdl.length; i++) {
	gvButton(one, buttonsOfSdl[i], 1 as int32);
	getGamepads();
	if (pressed(pad) !== `${standard[i]} `) wrong += `SDL ${buttonsOfSdl[i]} gave ${pressed(pad)};`;
	gvButton(one, buttonsOfSdl[i], 0 as int32);
}
getGamepads();
check(`each button is alone in its standard place (${wrong})`, wrong === "" && pressed(pad) === "");

gvAxis(one, 0 as int32, 32767 as int32);
gvAxis(one, 1 as int32, -32768 as int32);
gvAxis(one, 2 as int32, 16384 as int32);
gvAxis(one, 5 as int32, 32767 as int32);
getGamepads();
check(`sticks run from -1 to 1, up is -1 (${pad.axes[0]}, ${pad.axes[1]}, ${pad.axes[2].toFixed(3)})`,
	pad.axes[0] === 1 && pad.axes[1] === -1 && pad.axes[2] > 0.49 && pad.axes[2] < 0.51);
check(`a trigger is a button with a value (${pad.buttons[StandardButton.RightTrigger].value})`,
	pad.buttons[StandardButton.RightTrigger].value === 1 && pressed(pad) === "7 ");
check("the object stays the same between polls", named("Ion probe A") === pad);

check("rumble is accepted", pad.vibrationActuator.playEffect("dual-rumble", { duration: 200, strongMagnitude: 1, weakMagnitude: 0.5 }));
getGamepads();
check(`and reaches both motors (${gvRumble()})`, gvRumble() === 65535 * 65536 + 32767);

const rest = stick(0.1, 0.1, 0.2);
const full = stick(0, -1, 0.2);
check("stick: a dead zone gives 0, the edge gives 1", rest.x === 0 && rest.y === 0 && full.x === 0 && full.y === -1);

const two = gvAttach("Ion probe B", 0x054c as int32, 0x0ce6 as int32);
const b = named("Ion probe B");
check("a second controller has its own index", b !== null && (b as Gamepad).index !== pad.index);

gvDetach(one);
getGamepads();
check(`the first leaves once (${departures})`, departures === "Ion probe A;" && !pad.connected && getGamepads()[pad.index] === null);
check("a gone controller does not rumble", !pad.vibrationActuator.playEffect("dual-rumble", { duration: 10, strongMagnitude: 1, weakMagnitude: 1 }));
gvDetach(two);
getGamepads();

const started = performance.now();
for (let i = 0; i < 10000; i++) getGamepads();
console.log(`${((performance.now() - started) / 10).toFixed(2)} us a poll with ${real} controllers`);
console.log(failures === 0 ? "gamepadVirtual: all PASS" : `gamepadVirtual: ${failures} FAIL`);
when (!js) { exit(failures === 0 ? 0 : 1); }
