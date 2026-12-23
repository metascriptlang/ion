#ifndef ION_EXAMPLE_GAMEPAD_VIRTUAL_H
#define ION_EXAMPLE_GAMEPAD_VIRTUAL_H

// A controller made by SDL's virtual joystick, for examples/gamepadVirtual.ms. The setters take effect at
// the next poll. gvRumble gives the last effect as strong * 65536 + weak, -1 before any.
int  gvAttach(const char *name, int vendor, int product);
void gvDetach(int id);
void gvAxis(int id, int axis, int value);
void gvButton(int id, int button, int down);
double gvRumble(void);

#endif
