#include "gamepadVirtual.h"
#include <emscripten.h>

EM_JS(int, gvAttach, (const char *name, int vendor, int product), { return ionProbe.attach(UTF8ToString(name), vendor, product); });
EM_JS(void, gvDetach, (int id), { ionProbe.detach(id); });
EM_JS(void, gvAxis, (int id, int axis, int value), { ionProbe.axis(id, axis, value); });
EM_JS(void, gvButton, (int id, int button, int down), { ionProbe.button(id, button, down); });
EM_JS(double, gvRumble, (void), { return ionProbe.rumble; });
