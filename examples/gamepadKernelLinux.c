#include "gamepadKernelLinux.h"
#include <errno.h>
#include <fcntl.h>
#include <linux/uinput.h>
#include <string.h>
#include <sys/ioctl.h>
#include <unistd.h>

static int s_fd = -1;

static void axis(int code, int min, int max) {
    struct uinput_abs_setup a;
    memset(&a, 0, sizeof a);
    a.code = (__u16)code;
    a.absinfo.minimum = min;
    a.absinfo.maximum = max;
    ioctl(s_fd, UI_SET_ABSBIT, code);
    ioctl(s_fd, UI_ABS_SETUP, &a);
}

int gkOpen(void) {
    static const int buttons[] = { BTN_A, BTN_B, BTN_X, BTN_Y, BTN_TL, BTN_TR, BTN_SELECT, BTN_START, BTN_MODE, BTN_THUMBL, BTN_THUMBR };
    s_fd = open("/dev/uinput", O_WRONLY | O_NONBLOCK);
    if (s_fd < 0) return errno;
    ioctl(s_fd, UI_SET_EVBIT, EV_KEY);
    ioctl(s_fd, UI_SET_EVBIT, EV_ABS);
    for (unsigned i = 0; i < sizeof buttons / sizeof buttons[0]; i++) ioctl(s_fd, UI_SET_KEYBIT, buttons[i]);
    axis(ABS_X, -32768, 32767);
    axis(ABS_Y, -32768, 32767);
    axis(ABS_RX, -32768, 32767);
    axis(ABS_RY, -32768, 32767);
    axis(ABS_Z, 0, 255);
    axis(ABS_RZ, 0, 255);
    axis(ABS_HAT0X, -1, 1);
    axis(ABS_HAT0Y, -1, 1);
    struct uinput_setup u;
    memset(&u, 0, sizeof u);
    u.id.bustype = BUS_USB;
    u.id.vendor = 0x045e;
    u.id.product = 0x028e;
    u.id.version = 0x0114;
    strcpy(u.name, "Ion kernel pad");
    if (ioctl(s_fd, UI_DEV_SETUP, &u) < 0 || ioctl(s_fd, UI_DEV_CREATE) < 0) return errno;
    return 0;
}

void gkEvent(int type, int code, int value) {
    struct input_event e[2];
    memset(e, 0, sizeof e);
    e[0].type = (__u16)type;
    e[0].code = (__u16)code;
    e[0].value = value;
    e[1].type = EV_SYN;
    if (write(s_fd, e, sizeof e) < 0) return;
}

void gkClose(void) {
    ioctl(s_fd, UI_DEV_DESTROY);
    close(s_fd);
}

void gkWait(int ms) { usleep((useconds_t)ms * 1000); }
