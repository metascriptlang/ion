#include "gamepadVirtual.h"
#include <emscripten.h>

EM_JS(int, gvAttach, (const char *name, int vendor, int product), {
    if (!globalThis.ionPads) {
        globalThis.ionPads = [];
        globalThis.ionRumble = -1;
        navigator.getGamepads = () => globalThis.ionPads;
    }
    const pads = globalThis.ionPads;
    const hex = (v) => v.toString(16).padStart(4, "0");
    let slot = pads.indexOf(null);
    if (slot < 0) slot = pads.length;
    pads[slot] = {
        id: UTF8ToString(name) + " (STANDARD GAMEPAD Vendor: " + hex(vendor) + " Product: " + hex(product) + ")",
        index: slot, connected: true, mapping: "standard", timestamp: 0, axes: [0, 0, 0, 0],
        buttons: Array.from({ length: 17 }, () => ({ pressed: false, touched: false, value: 0 })),
        vibrationActuator: { playEffect(type, e) {
            globalThis.ionRumble = Math.floor(e.strongMagnitude * 65535) * 65536 + Math.floor(e.weakMagnitude * 65535);
            return Promise.resolve("complete");
        } },
    };
    return slot + 1;
});

EM_JS(void, gvDetach, (int id), { globalThis.ionPads[id - 1] = null; });

EM_JS(void, gvAxis, (int id, int axis, int value), {
    const pad = globalThis.ionPads[id - 1];
    const v = Math.max(-1, value / 32767);
    if (axis < 4) pad.axes[axis] = v;
    else pad.buttons[axis + 2] = { pressed: v > 0.12, touched: v > 0, value: v };
});

EM_JS(void, gvButton, (int id, int button, int down), {
    const standard = [0, 1, 2, 3, 8, 16, 9, 10, 11, 4, 5, 12, 13, 14, 15][button];
    globalThis.ionPads[id - 1].buttons[standard] = { pressed: !!down, touched: !!down, value: down };
});

EM_JS(double, gvRumble, (void), { return globalThis.ionRumble; });
