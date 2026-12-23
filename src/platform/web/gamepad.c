// The page's gamepads, as Emscripten samples navigator.getGamepads().

#include "../bridge.h"
#include <emscripten.h>
#include <emscripten/html5.h>
#include <string.h>

static EmscriptenGamepadEvent s_pads[ION_GAMEPAD_SLOTS];
static int s_instances[ION_GAMEPAD_SLOTS];
static int s_lastInstance;

int ionGamepadStart(void) {
    return emscripten_sample_gamepad_data() == EMSCRIPTEN_RESULT_SUCCESS ? 0 : -1;
}

msString ionGamepadError(void) {
    return msStringFromCStr("this page has no navigator.getGamepads (it needs https or localhost)");
}

void ionGamepadUpdate(void) {
    emscripten_sample_gamepad_data();
    int count = emscripten_get_num_gamepads();
    for (int slot = 0; slot < ION_GAMEPAD_SLOTS; slot++) {
        EmscriptenGamepadEvent *pad = &s_pads[slot];
        int here = slot < count && emscripten_get_gamepad_status(slot, pad) == EMSCRIPTEN_RESULT_SUCCESS
            && pad->connected && strcmp(pad->mapping, "standard") == 0;
        if (!here) s_instances[slot] = 0;
        else if (s_instances[slot] == 0) s_instances[slot] = ++s_lastInstance;
    }
}

int ionGamepadInstance(int slot) { return s_instances[slot]; }
msString ionGamepadId(int slot) { return msStringFromCStr(s_pads[slot].id); }

double ionGamepadAxis(int slot, int axis) {
    return axis < s_pads[slot].numAxes ? s_pads[slot].axis[axis] : 0.0;
}

double ionGamepadButton(int slot, int button) {
    return button < s_pads[slot].numButtons ? s_pads[slot].analogButton[button] : 0.0;
}

EM_JS(int, rumble, (int slot, double strong, double weak, int ms), {
    const pad = navigator.getGamepads()[slot];
    if (!pad || !pad.vibrationActuator) return 0;
    pad.vibrationActuator.playEffect("dual-rumble", { duration: ms, strongMagnitude: strong, weakMagnitude: weak }).catch(() => {});
    return 1;
});

int ionGamepadRumble(int slot, double strong, double weak, int ms) {
    return s_instances[slot] != 0 ? rumble(slot, strong, weak, ms) : 0;
}
