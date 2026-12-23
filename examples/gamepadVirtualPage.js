// Two made-up controllers for the web builds of gamepadVirtual.ms: load this before the program, or
// `node -r ./examples/gamepadVirtualPage.js`. Axes and buttons are numbered as SDL does.
const standard = [0, 1, 2, 3, 8, 16, 9, 10, 11, 4, 5, 12, 13, 14, 15];
const pads = [];
navigator.getGamepads = () => pads;

globalThis.ionProbe = {
	rumble: -1,
	attach(name, vendor, product) {
		const hex = (v) => v.toString(16).padStart(4, "0");
		const slot = pads.includes(null) ? pads.indexOf(null) : pads.length;
		pads[slot] = {
			id: `${name} (STANDARD GAMEPAD Vendor: ${hex(vendor)} Product: ${hex(product)})`,
			index: slot, connected: true, mapping: "standard", timestamp: 0, axes: [0, 0, 0, 0],
			buttons: Array.from({ length: 17 }, () => ({ pressed: false, touched: false, value: 0 })),
			vibrationActuator: {
				playEffect: (type, e) => {
					ionProbe.rumble = Math.floor(e.strongMagnitude * 65535) * 65536 + Math.floor(e.weakMagnitude * 65535);
					return Promise.resolve("complete");
				},
			},
		};
		return slot + 1;
	},
	detach(id) { pads[id - 1] = null; },
	axis(id, axis, value) {
		const v = Math.max(-1, value / 32767);
		if (axis < 4) pads[id - 1].axes[axis] = v;
		else pads[id - 1].buttons[axis + 2] = { pressed: v > 0.12, touched: v > 0, value: v };
	},
	button(id, button, down) { pads[id - 1].buttons[standard[button]] = { pressed: !!down, touched: !!down, value: down }; },
};
