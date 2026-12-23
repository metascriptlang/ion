#ifndef ION_EXAMPLE_GAMEPAD_KERNEL_LINUX_H
#define ION_EXAMPLE_GAMEPAD_KERNEL_LINUX_H

// An Xbox 360 pad the kernel makes from /dev/uinput, for examples/gamepadKernelLinux.ms.
int  gkOpen(void);  // 0, or errno
void gkEvent(int type, int code, int value);
void gkClose(void);
void gkWait(int ms);

#endif
