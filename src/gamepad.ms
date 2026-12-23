// Game controllers with the W3C Gamepad API: poll getGamepads() once a frame, every controller in the
// standard mapping. A Gamepad is one object for as long as its controller is connected, updated in place.
//
//   for (const pad of getGamepads()) {
//     if (pad === null) continue;
//     const move = stick(pad.axes[0], pad.axes[1], 0.2);
//     if (pad.buttons[StandardButton.South].pressed) jump();
//   }
//
// It needs no window: a Void app imports this file alone.

import {
	ionGamepadStart, ionGamepadError, ionGamepadUpdate, ionGamepadInstance, ionGamepadName, ionGamepadVendor,
	ionGamepadProduct, ionGamepadAxis, ionGamepadButton, ionGamepadRumble,
} from "./gamepadNative";

const SLOTS = 16;
const AXES = 4;
const BUTTONS = 17;
// Chromium's kDefaultButtonPressedThreshold, XInput's for a trigger.
const PRESSED = 30.0 / 255.0;

export enum StandardButton {
	South,
	East,
	West,
	North,
	LeftShoulder,
	RightShoulder,
	LeftTrigger,
	RightTrigger,
	Select,
	Start,
	LeftStick,
	RightStick,
	Up,
	Down,
	Left,
	Right,
	Home,
}

export interface GamepadButton {
	pressed: boolean;
	touched: boolean;
	value: number;
}

export interface GamepadEffectParameters {
	duration: number;
	strongMagnitude: number;
	weakMagnitude: number;
}

export class GamepadHapticActuator {
	private slot: int32;
	private instance: int32;
	constructor(slot: int32, instance: int32) {
		this.slot = slot;
		this.instance = instance;
	}
	// False when the controller cannot rumble or is gone. A new effect replaces the one playing.
	playEffect(type: "dual-rumble", params: GamepadEffectParameters): boolean {
		if (ionGamepadInstance(this.slot) !== this.instance) return false;
		return ionGamepadRumble(this.slot, unit(params.strongMagnitude), unit(params.weakMagnitude), params.duration as int32) !== (0 as int32);
	}
	reset(): void { this.playEffect("dual-rumble", { duration: 0, strongMagnitude: 0, weakMagnitude: 0 }); }
}

export interface Gamepad {
	id: string;
	index: int32;
	connected: boolean;
	mapping: "standard";
	axes: number[];
	buttons: GamepadButton[];
	timestamp: number;
	vibrationActuator: GamepadHapticActuator;
}

export type GamepadHandler = (pad: Gamepad) => void;

const _pads: (Gamepad | null)[] = [];
const _instances: int32[] = [];
const _connectedHandlers: GamepadHandler[] = [];
const _disconnectedHandlers: GamepadHandler[] = [];
let _started = false;

// Both run inside getGamepads(), so an app that polls hears them within a frame.
export function onGamepadConnected(fn: GamepadHandler): void { _connectedHandlers.push(fn); }
export function onGamepadDisconnected(fn: GamepadHandler): void { _disconnectedHandlers.push(fn); }

function unit(v: number): number {
	return v < 0 ? 0 : v > 1 ? 1 : v;
}

function hex4(v: int32): string {
	return (v as number).toString(16).padStart(4, "0");
}

function start(): void {
	if (_started) return;
	if (ionGamepadStart() < 0) throw new Error("getGamepads: " + ionGamepadError());
	_started = true;
	for (let i = 0; i < SLOTS; i++) {
		_pads.push(null);
		_instances.push(0 as int32);
	}
}

function connected(slot: int32, instance: int32): Gamepad {
	const axes: number[] = [];
	const buttons: GamepadButton[] = [];
	for (let i = 0; i < AXES; i++) axes.push(0);
	for (let i = 0; i < BUTTONS; i++) buttons.push({ pressed: false, touched: false, value: 0 });
	return {
		id: `${ionGamepadName(slot)} (STANDARD GAMEPAD Vendor: ${hex4(ionGamepadVendor(slot))} Product: ${hex4(ionGamepadProduct(slot))})`,
		index: slot,
		connected: true,
		mapping: "standard",
		axes,
		buttons,
		timestamp: performance.now(),
		vibrationActuator: new GamepadHapticActuator(slot, instance),
	};
}

function read(pad: Gamepad): void {
	let changed = false;
	for (let i: int32 = 0; i < AXES; i++) {
		const v = ionGamepadAxis(pad.index, i);
		if (v !== pad.axes[i]) { pad.axes[i] = v; changed = true; }
	}
	for (let i: int32 = 0; i < BUTTONS; i++) {
		const v = ionGamepadButton(pad.index, i);
		const button = pad.buttons[i];
		if (v === button.value) continue;
		button.value = v;
		button.pressed = v > PRESSED;
		button.touched = v > 0;
		changed = true;
	}
	if (changed) pad.timestamp = performance.now();
}

// The controllers by index, null where none is connected.
export function getGamepads(): (Gamepad | null)[] {
	start();
	ionGamepadUpdate();
	for (let slot: int32 = 0; slot < SLOTS; slot++) {
		const instance = ionGamepadInstance(slot);
		const before = _pads[slot];
		if (before !== null && instance !== _instances[slot]) {
			before.connected = false;
			_pads[slot] = null;
			for (const fn of _disconnectedHandlers) fn(before);
		}
		if (instance !== (0 as int32) && instance !== _instances[slot]) {
			const pad = connected(slot, instance);
			_pads[slot] = pad;
			read(pad);
			_instances[slot] = instance;
			for (const fn of _connectedHandlers) fn(pad);
			continue;
		}
		_instances[slot] = instance;
		const pad = _pads[slot];
		if (pad !== null) read(pad);
	}
	return _pads;
}

export interface Stick {
	x: number;
	y: number;
}

// A stick at rest is never exactly 0. Inside `deadZone` (0 to 1, measured from the centre) this gives
// 0, 0; outside, the length grows from 0 again, up to 1.
export function stick(x: number, y: number, deadZone: number): Stick {
	const length = Math.sqrt(x * x + y * y);
	if (length <= deadZone) return { x: 0, y: 0 };
	const scale = Math.min(1, (length - deadZone) / (1 - deadZone)) / length;
	return { x: x * scale, y: y * scale };
}
