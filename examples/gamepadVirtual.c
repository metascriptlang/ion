#include "gamepadVirtual.h"
#include <SDL3/SDL.h>

static double s_rumble = -1;

static bool SDLCALL rumble(void *userdata, Uint16 low, Uint16 high) {
    (void)userdata;
    s_rumble = low * 65536.0 + high;
    return true;
}

int gvAttach(const char *name, int vendor, int product) {
    SDL_VirtualJoystickDesc d;
    SDL_INIT_INTERFACE(&d);
    d.type = SDL_JOYSTICK_TYPE_GAMEPAD;
    d.naxes = SDL_GAMEPAD_AXIS_COUNT;
    d.nbuttons = SDL_GAMEPAD_BUTTON_COUNT;
    d.vendor_id = (Uint16)vendor;
    d.product_id = (Uint16)product;
    d.name = name;
    d.Rumble = rumble;
    return (int)SDL_AttachVirtualJoystick(&d);
}

void gvDetach(int id) { SDL_DetachVirtualJoystick((SDL_JoystickID)id); }

void gvAxis(int id, int axis, int value) {
    SDL_SetJoystickVirtualAxis(SDL_GetJoystickFromID((SDL_JoystickID)id), axis, (Sint16)value);
}

void gvButton(int id, int button, int down) {
    SDL_SetJoystickVirtualButton(SDL_GetJoystickFromID((SDL_JoystickID)id), button, down != 0);
}

double gvRumble(void) { return s_rumble; }
