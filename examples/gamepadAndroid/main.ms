// An Android app that logs what src/gamepad.ms reads, one line each time a controller changes.
// examples/gamepadAndroid/run.sh drives it on an emulator with a controller the kernel makes.

import { getGamepads, onGamepadConnected, onGamepadDisconnected } from "../../src/gamepad";

@compile("./host.c");
@include("./host.h");
@passL("-llog");
@passL("-landroid");

extern function ghEveryFrame(tick: CFunction<() => void>): void;
extern function ghLog(line: cstring): void;

let last = "";

function tick(): void {
	let line = "";
	for (const pad of getGamepads()) {
		if (pad === null) continue;
		line += "axes";
		for (const v of pad.axes) line += ` ${v.toFixed(2)}`;
		line += " buttons";
		for (let i = 0; i < pad.buttons.length; i++) if (pad.buttons[i].value > 0) line += ` ${i}=${pad.buttons[i].value.toFixed(2)}`;
		if (pad.buttons[9].pressed) line += ` rumble ${pad.vibrationActuator.playEffect("dual-rumble", { duration: 100, strongMagnitude: 1, weakMagnitude: 0.5 })}`;
	}
	if (line === last) return;
	last = line;
	ghLog(line === "" ? "none" : line);
}

onGamepadConnected((pad): void => ghLog(`connected ${pad.id}`));
onGamepadDisconnected((pad): void => ghLog(`disconnected ${pad.connected}`));
ghLog("started");
ghEveryFrame(tick);
