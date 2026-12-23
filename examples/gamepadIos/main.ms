// An iOS app that logs what src/gamepad.ms reads, one line each time a controller changes, while host.m
// drives a GCVirtualController, which calls itself Touch Controller; the simulator lists one of its own too.
// examples/gamepadIos/run.sh runs it in a simulator.

import { getGamepads, onGamepadConnected, onGamepadDisconnected } from "../../src/gamepad";

@compile("./host.m", "-fobjc-arc");
@include("./host.h");
@passL("-framework UIKit");
@passL("-framework GameController");
@passL("-framework QuartzCore");
@passL("-framework CoreGraphics");

extern function ghRun(tick: CFunction<() => void>): void;
extern function ghLog(line: cstring): void;

const PROBE = "Touch Controller";
let last = "none";

function shown(v: number): string {
	return (Math.abs(v) < 0.005 ? 0 : v).toFixed(2);
}

function tick(): void {
	let line = "";
	for (const pad of getGamepads()) {
		if (pad === null || !pad.id.startsWith(PROBE)) continue;
		line += "axes";
		for (const v of pad.axes) line += ` ${shown(v)}`;
		line += " buttons";
		for (let i = 0; i < pad.buttons.length; i++) if (pad.buttons[i].value > 0) line += ` ${i}=${pad.buttons[i].value.toFixed(2)}`;
	}
	if (line === "") line = "none";
	if (line === last) return;
	last = line;
	ghLog(line);
}

onGamepadConnected((pad): void => { if (pad.id.startsWith(PROBE)) ghLog(`connected ${pad.mapping} ${pad.id}`); });
onGamepadDisconnected((pad): void => { if (pad.id.startsWith(PROBE)) ghLog(`disconnected ${pad.connected}`); });
ghRun(tick);
