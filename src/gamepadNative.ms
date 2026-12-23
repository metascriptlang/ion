// What gamepad.ms reads: in a browser the page's own gamepads, from here under --target=js and from
// web/gamepad.c under emcc; on Android those a small Java library reads at the activity's window; else
// SDL's gamepad part, compiled from vendor/sdl on Windows, Linux and iOS. The file lists are Godot's
// drivers/sdl/SCsub; an app without gamepads compiles none of them.
when (js) {
	extern class PagePads {}

	extern function pageHasPads(): boolean from "(typeof navigator !== 'undefined' && !!navigator.getGamepads)";
	extern function pagePads(): PagePads from "navigator.getGamepads()";
	extern function pageStandard(pads: PagePads, slot: int32): boolean from "((pad) => !!pad && pad.connected && pad.mapping === 'standard')(#[#])";
	extern function pageId(pads: PagePads, slot: int32): string from "#[#].id";
	extern function pageAxis(pads: PagePads, slot: int32, axis: int32): number from "(#[#].axes[#] ?? 0)";
	extern function pageButton(pads: PagePads, slot: int32, button: int32): number from "(#[#].buttons[#]?.value ?? 0)";
	extern function pageRumble(pads: PagePads, slot: int32, strong: number, weak: number, ms: int32): boolean
		from "((pad, strongMagnitude, weakMagnitude, duration) => !!pad?.vibrationActuator && (pad.vibrationActuator.playEffect('dual-rumble', { duration, strongMagnitude, weakMagnitude }).catch(() => {}), true))(#[#], #, #, #)";

	let polled: PagePads | null = null;
	const instances: int32[] = [];
	let lastInstance: int32 = 0;

	export function ionGamepadStart(): int32 { return pageHasPads() ? 0 : -1; }
	export function ionGamepadError(): string { return "this page has no navigator.getGamepads (it needs https or localhost)"; }
	export function ionGamepadUpdate(): void {
		const pads = pagePads();
		polled = pads;
		for (let slot: int32 = 0; slot < 16; slot++) {
			if (slot === instances.length) instances.push(0);
			if (!pageStandard(pads, slot)) instances[slot] = 0;
			else if (instances[slot] === 0) instances[slot] = ++lastInstance;
		}
	}
	export function ionGamepadInstance(slot: int32): int32 { return instances[slot]; }
	export function ionGamepadId(slot: int32): string { return polled === null ? "" : pageId(polled, slot); }
	export function ionGamepadAxis(slot: int32, axis: int32): number { return polled === null ? 0 : pageAxis(polled, slot, axis); }
	export function ionGamepadButton(slot: int32, button: int32): number { return polled === null ? 0 : pageButton(polled, slot, button); }
	export function ionGamepadRumble(slot: int32, strong: number, weak: number, ms: int32): int32 {
		return instances[slot] !== 0 && pageRumble(pagePads(), slot, strong, weak, ms) ? 1 : 0;
	}
} else {
	when (emcc) {
		@compile("./platform/web/gamepad.c");
	} else when (android) {
		import { androidLibrary } from "./android";

		@compile("./platform/android/core/gamepad.c");
		androidLibrary("./platform/android/gamepad");
	} else {
		@compile("./platform/common/gamepad.c");
	}

	when (macos) {
		import { exec } from "std/process";

		const sdl3Cflags = @comptime {
			const r = exec("sh -c 'printf %s \"-I${SDL3_PREFIX:-/opt/homebrew/opt/sdl3}/include\"'");
			if (!r.ok) throw new Error("cannot read SDL3_PREFIX: " + r.error.message);
			return r.value.trim();
		};
		const sdl3Libs = @comptime {
			const r = exec("sh -c 'printf %s \"-L${SDL3_PREFIX:-/opt/homebrew/opt/sdl3}/lib\"'");
			if (!r.ok) throw new Error("cannot read SDL3_PREFIX: " + r.error.message);
			return r.value.trim();
		};
		@passC(sdl3Cflags);
		@passL(sdl3Libs);
		@passL("-lSDL3");
	}

	when (windows || linux || ios) {
		@passC("-DSDL_PLATFORM_PRIVATE");
		@passC("-I./platform/common/sdl");
		@passC("-I../vendor/sdl");
		@passC("-I../vendor/sdl/include");
		@passC("-I../vendor/sdl/include/build_config");
		@compile("../vendor/sdl/SDL.c");
		@compile("../vendor/sdl/SDL_assert.c");
		@compile("../vendor/sdl/SDL_error.c");
		@compile("../vendor/sdl/SDL_guid.c");
		@compile("../vendor/sdl/SDL_hashtable.c");
		@compile("../vendor/sdl/SDL_hints.c");
		@compile("../vendor/sdl/SDL_list.c");
		@compile("../vendor/sdl/SDL_log.c");
		@compile("../vendor/sdl/SDL_properties.c");
		@compile("../vendor/sdl/SDL_utils.c");
		@compile("../vendor/sdl/atomic/SDL_atomic.c");
		@compile("../vendor/sdl/atomic/SDL_spinlock.c");
		@compile("../vendor/sdl/events/SDL_events.c");
		@compile("../vendor/sdl/events/SDL_eventwatch.c");
		@compile("../vendor/sdl/haptic/SDL_haptic.c");
		@compile("../vendor/sdl/io/SDL_iostream.c");
		@compile("../vendor/sdl/joystick/SDL_gamepad.c");
		@compile("../vendor/sdl/joystick/SDL_joystick.c");
		@compile("../vendor/sdl/joystick/SDL_steam_virtual_gamepad.c");
		@compile("../vendor/sdl/joystick/controller_type.c");
		@compile("../vendor/sdl/libm/e_atan2.c");
		@compile("../vendor/sdl/libm/e_exp.c");
		@compile("../vendor/sdl/libm/e_fmod.c");
		@compile("../vendor/sdl/libm/e_log.c");
		@compile("../vendor/sdl/libm/e_log10.c");
		@compile("../vendor/sdl/libm/e_pow.c");
		@compile("../vendor/sdl/libm/e_rem_pio2.c");
		@compile("../vendor/sdl/libm/e_sqrt.c");
		@compile("../vendor/sdl/libm/k_cos.c");
		@compile("../vendor/sdl/libm/k_rem_pio2.c");
		@compile("../vendor/sdl/libm/k_sin.c");
		@compile("../vendor/sdl/libm/k_tan.c");
		@compile("../vendor/sdl/libm/s_atan.c");
		@compile("../vendor/sdl/libm/s_copysign.c");
		@compile("../vendor/sdl/libm/s_cos.c");
		@compile("../vendor/sdl/libm/s_fabs.c");
		@compile("../vendor/sdl/libm/s_floor.c");
		@compile("../vendor/sdl/libm/s_isinf.c");
		@compile("../vendor/sdl/libm/s_isinff.c");
		@compile("../vendor/sdl/libm/s_isnan.c");
		@compile("../vendor/sdl/libm/s_isnanf.c");
		@compile("../vendor/sdl/libm/s_modf.c");
		@compile("../vendor/sdl/libm/s_scalbn.c");
		@compile("../vendor/sdl/libm/s_sin.c");
		@compile("../vendor/sdl/libm/s_tan.c");
		@compile("../vendor/sdl/misc/SDL_libusb.c");
		@compile("../vendor/sdl/sensor/SDL_sensor.c");
		@compile("../vendor/sdl/sensor/dummy/SDL_dummysensor.c");
		@compile("../vendor/sdl/stdlib/SDL_crc16.c");
		@compile("../vendor/sdl/stdlib/SDL_crc32.c");
		@compile("../vendor/sdl/stdlib/SDL_getenv.c");
		@compile("../vendor/sdl/stdlib/SDL_iconv.c");
		@compile("../vendor/sdl/stdlib/SDL_malloc.c");
		@compile("../vendor/sdl/stdlib/SDL_memcpy.c");
		@compile("../vendor/sdl/stdlib/SDL_memmove.c");
		@compile("../vendor/sdl/stdlib/SDL_memset.c");
		@compile("../vendor/sdl/stdlib/SDL_mslibc.c");
		@compile("../vendor/sdl/stdlib/SDL_murmur3.c");
		@compile("../vendor/sdl/stdlib/SDL_qsort.c");
		@compile("../vendor/sdl/stdlib/SDL_random.c");
		@compile("../vendor/sdl/stdlib/SDL_stdlib.c");
		@compile("../vendor/sdl/stdlib/SDL_string.c");
		@compile("../vendor/sdl/stdlib/SDL_strtokr.c");
		@compile("../vendor/sdl/thread/SDL_thread.c");
		@compile("../vendor/sdl/timer/SDL_timer.c");
		@compile("../vendor/sdl/haptic/hidapi/SDL_hidapihaptic_lg4ff.c");
		@compile("../vendor/sdl/haptic/hidapi/SDL_hidapihaptic.c");
		@compile("../vendor/sdl/hidapi/SDL_hidapi.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_8bitdo.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_combined.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_flydigi.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_gamecube.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_gip.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_lg4ff.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_luna.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_ps3.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_ps4.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_ps5.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_rumble.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_shield.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_sinput.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_stadia.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_steam.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_steamdeck.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_steam_hori.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_steam_triton.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_switch.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_switch2.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_wii.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_xbox360.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_xbox360w.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_xboxone.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapi_zuiki.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_hidapijoystick.c");
		@compile("../vendor/sdl/joystick/hidapi/SDL_report_descriptor.c");
	}

	when (linux) {
		@passC("-I../vendor/sdl/core/linux");
		@compile("../vendor/sdl/core/linux/SDL_dbus.c");
		@compile("../vendor/sdl/core/linux/SDL_evdev.c");
		@compile("../vendor/sdl/core/linux/SDL_evdev_capabilities.c");
		@compile("../vendor/sdl/core/linux/SDL_evdev_kbd.c");
		@compile("../vendor/sdl/core/linux/SDL_threadprio.c");
		@compile("../vendor/sdl/core/linux/SDL_udev.c");
		@compile("../vendor/sdl/core/unix/SDL_appid.c");
		@compile("../vendor/sdl/core/unix/SDL_poll.c");
		@compile("../vendor/sdl/haptic/linux/SDL_syshaptic.c");
		@compile("../vendor/sdl/joystick/linux/SDL_sysjoystick.c");
		@compile("../vendor/sdl/loadso/dlopen/SDL_sysloadso.c");
		@compile("../vendor/sdl/thread/pthread/SDL_syscond.c");
		@compile("../vendor/sdl/thread/pthread/SDL_sysmutex.c");
		@compile("../vendor/sdl/thread/pthread/SDL_sysrwlock.c");
		@compile("../vendor/sdl/thread/pthread/SDL_syssem.c");
		@compile("../vendor/sdl/thread/pthread/SDL_systhread.c");
		@compile("../vendor/sdl/thread/pthread/SDL_systls.c");
		@compile("../vendor/sdl/timer/unix/SDL_systimer.c");
		@passL("-ldl");
		@passL("-lpthread");
		@passL("-lm");
	}

	when (ios) {
		@compile("../vendor/sdl/core/unix/SDL_appid.c");
		@compile("../vendor/sdl/core/unix/SDL_poll.c");
		@compile("../vendor/sdl/haptic/dummy/SDL_syshaptic.c");
		@compile("../vendor/sdl/joystick/apple/SDL_mfijoystick.m", "-fobjc-arc");
		@compile("../vendor/sdl/thread/pthread/SDL_syscond.c");
		@compile("../vendor/sdl/thread/pthread/SDL_sysmutex.c");
		@compile("../vendor/sdl/thread/pthread/SDL_sysrwlock.c");
		@compile("../vendor/sdl/thread/pthread/SDL_syssem.c");
		@compile("../vendor/sdl/thread/pthread/SDL_systhread.c");
		@compile("../vendor/sdl/thread/pthread/SDL_systls.c");
		@compile("../vendor/sdl/timer/unix/SDL_systimer.c");
		@passL("-framework Foundation");
		@passL("-framework UIKit");
		@passL("-framework GameController");
		@passL("-framework CoreHaptics");
		@passL("-framework CoreMotion");
	}

	when (windows) {
		@compile("../vendor/sdl/core/windows/SDL_hid.c");
		@compile("../vendor/sdl/core/windows/SDL_immdevice.c");
		@compile("../vendor/sdl/core/windows/SDL_windows.c");
		@compile("../vendor/sdl/core/windows/SDL_xinput.c");
		@compile("../vendor/sdl/core/windows/pch.c");
		@compile("../vendor/sdl/filesystem/SDL_filesystem.c");
		@compile("../vendor/sdl/filesystem/windows/SDL_sysfilesystem.c");
		@compile("../vendor/sdl/filesystem/windows/SDL_sysfsops.c");
		@compile("../vendor/sdl/haptic/windows/SDL_dinputhaptic.c");
		@compile("../vendor/sdl/haptic/windows/SDL_windowshaptic.c");
		@compile("../vendor/sdl/joystick/windows/SDL_dinputjoystick.c");
		@compile("../vendor/sdl/joystick/windows/SDL_rawinputjoystick.c");
		@compile("../vendor/sdl/joystick/windows/SDL_windows_gaming_input.c");
		@compile("../vendor/sdl/joystick/windows/SDL_windowsjoystick.c");
		@compile("../vendor/sdl/joystick/windows/SDL_xinputjoystick.c");
		@compile("../vendor/sdl/thread/generic/SDL_syscond.c");
		@compile("../vendor/sdl/thread/generic/SDL_sysrwlock.c");
		@compile("../vendor/sdl/sensor/windows/SDL_windowssensor.c");
		@compile("../vendor/sdl/thread/windows/SDL_syscond_cv.c");
		@compile("../vendor/sdl/thread/windows/SDL_sysmutex.c");
		@compile("../vendor/sdl/thread/windows/SDL_sysrwlock_srw.c");
		@compile("../vendor/sdl/thread/windows/SDL_syssem.c");
		@compile("../vendor/sdl/thread/windows/SDL_systhread.c");
		@compile("../vendor/sdl/thread/windows/SDL_systls.c");
		@compile("../vendor/sdl/time/SDL_time.c");
		@compile("../vendor/sdl/timer/windows/SDL_systimer.c");
		@passL("-ldinput8");
		@passL("-ldxguid");
		@passL("-lsetupapi");
		@passL("-lcfgmgr32");
		@passL("-lwinmm");
		@passL("-lole32");
		@passL("-loleaut32");
		@passL("-luuid");
		@passL("-lversion");
		@passL("-limm32");
		@passL("-luser32");
		@passL("-lgdi32");
		@passL("-ladvapi32");
		@passL("-lshell32");
	}

	export {
		ionGamepadStart, ionGamepadError, ionGamepadUpdate, ionGamepadInstance, ionGamepadId,
		ionGamepadAxis, ionGamepadButton, ionGamepadRumble,
	} from "./platform/bridge.h";
}
