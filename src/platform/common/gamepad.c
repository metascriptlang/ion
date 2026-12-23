// Gamepads on SDL: each stays in the lowest free slot from its connection until ionGamepadUpdate finds it gone.

#include "../bridge.h"
#include <SDL3/SDL.h>
#define SDL_MAIN_HANDLED
#include <SDL3/SDL_main.h>

static SDL_Gamepad *s_pads[ION_GAMEPAD_SLOTS];

static const int kButtons[ION_GAMEPAD_BUTTONS] = {
    SDL_GAMEPAD_BUTTON_SOUTH, SDL_GAMEPAD_BUTTON_EAST, SDL_GAMEPAD_BUTTON_WEST, SDL_GAMEPAD_BUTTON_NORTH,
    SDL_GAMEPAD_BUTTON_LEFT_SHOULDER, SDL_GAMEPAD_BUTTON_RIGHT_SHOULDER,
    SDL_GAMEPAD_BUTTON_INVALID, SDL_GAMEPAD_BUTTON_INVALID,
    SDL_GAMEPAD_BUTTON_BACK, SDL_GAMEPAD_BUTTON_START,
    SDL_GAMEPAD_BUTTON_LEFT_STICK, SDL_GAMEPAD_BUTTON_RIGHT_STICK,
    SDL_GAMEPAD_BUTTON_DPAD_UP, SDL_GAMEPAD_BUTTON_DPAD_DOWN, SDL_GAMEPAD_BUTTON_DPAD_LEFT, SDL_GAMEPAD_BUTTON_DPAD_RIGHT,
    SDL_GAMEPAD_BUTTON_GUIDE,
};

int ionGamepadStart(void) {
#ifndef __APPLE__
    SDL_SetHint(SDL_HINT_NO_SIGNAL_HANDLERS, "1");
#endif
#ifdef SDL_PLATFORM_IOS
    SDL_SetMainReady();
#endif
    SDL_SetHint(SDL_HINT_JOYSTICK_THREAD, "1");
    SDL_SetHint(SDL_HINT_JOYSTICK_ALLOW_BACKGROUND_EVENTS, "1");
    if (!SDL_InitSubSystem(SDL_INIT_GAMEPAD)) return -1;
    SDL_SetJoystickEventsEnabled(false);
    SDL_SetGamepadEventsEnabled(false);
    return 0;
}

msString ionGamepadError(void) {
    return msStringFromCStr(SDL_GetError());
}

static void take(SDL_JoystickID id) {
    if (SDL_GetGamepadFromID(id) != NULL) return;
    for (int slot = 0; slot < ION_GAMEPAD_SLOTS; slot++) {
        if (s_pads[slot] != NULL) continue;
        s_pads[slot] = SDL_OpenGamepad(id);
        return;
    }
}

void ionGamepadUpdate(void) {
    SDL_UpdateGamepads();
    for (int slot = 0; slot < ION_GAMEPAD_SLOTS; slot++) {
        if (s_pads[slot] == NULL || SDL_GamepadConnected(s_pads[slot])) continue;
        SDL_CloseGamepad(s_pads[slot]);
        s_pads[slot] = NULL;
    }
    int count = 0;
    SDL_JoystickID *ids = SDL_GetGamepads(&count);
    for (int i = 0; i < count; i++) take(ids[i]);
    SDL_free(ids);
#ifndef __APPLE__
    SDL_FlushEvents(SDL_EVENT_FIRST, SDL_EVENT_LAST);
#endif
}

int ionGamepadInstance(int slot) {
    return s_pads[slot] != NULL ? (int)SDL_GetGamepadID(s_pads[slot]) : 0;
}

msString ionGamepadId(int slot) {
    const char *name = SDL_GetGamepadName(s_pads[slot]);
    char id[256];
    SDL_snprintf(id, sizeof id, "%s (STANDARD GAMEPAD Vendor: %04x Product: %04x)", name != NULL ? name : "",
                 SDL_GetGamepadVendor(s_pads[slot]), SDL_GetGamepadProduct(s_pads[slot]));
    return msStringFromCStr(id);
}

static double axisValue(int slot, int axis) {
    double v = SDL_GetGamepadAxis(s_pads[slot], (SDL_GamepadAxis)axis) / 32767.0;
    return v < -1.0 ? -1.0 : v;
}

double ionGamepadAxis(int slot, int axis) { return axisValue(slot, SDL_GAMEPAD_AXIS_LEFTX + axis); }

double ionGamepadButton(int slot, int button) {
    if (button == ION_GAMEPAD_LEFT_TRIGGER) return axisValue(slot, SDL_GAMEPAD_AXIS_LEFT_TRIGGER);
    if (button == ION_GAMEPAD_LEFT_TRIGGER + 1) return axisValue(slot, SDL_GAMEPAD_AXIS_RIGHT_TRIGGER);
    return SDL_GetGamepadButton(s_pads[slot], (SDL_GamepadButton)kButtons[button]) ? 1.0 : 0.0;
}

int ionGamepadRumble(int slot, double strong, double weak, int ms) {
    if (s_pads[slot] == NULL) return 0;
    return SDL_RumbleGamepad(s_pads[slot], (Uint16)(strong * 0xFFFF), (Uint16)(weak * 0xFFFF), (Uint32)ms) ? 1 : 0;
}
