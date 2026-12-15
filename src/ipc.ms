// Low-level IPC: JS↔MS message channel + the blocking event loop.
//
// Two roles in one file because runLoop polls events and dispatches IPC
// messages to listeners — they share the handlers state. Higher-level
// `command()` (Tauri-style Promise) is built on top in command.ms.
//
// This file also owns the platform build directives (compile bridge.m
// + link flags) — it's the canonical bridge consumer, so the directives
// always make it into the build graph regardless of which sub-module
// the app imports.
//
// Handler shape: receives (name, payload). Listener routes on `name`.
//
// v0 stores handlers in a flat array because Map<string, FunctionType>
// hits MS Bug 5 — see docs/COMPILER-BUGS.md. Linear iteration via for-of
// works correctly.

// Each platform's source files get their own @compile. MS recompiler
// dedupes by path via _compiledOFiles, so listing the same file twice is
// safe. We list them all here to keep the build manifest centralized.

@compile("./platform/common/randombytes.c");
@compile("./platform/common/invokekey.c");
@compile("./platform/common/queue.c");
@compile("./platform/common/windowRegistry.c");
@compile("./platform/common/webviewRegistry.c");
@compile("./platform/common/windowEvents.c");
@compile("./platform/common/inputEvents.c");
@compile("./platform/common/frameClock.c");
@compile("./platform/common/keys.c");
@compile("./platform/common/navpolicy.c");
@compile("./platform/common/bootstrap.c");
@compile("./platform/common/json_extract.c");
@compile("./platform/common/mime.c");
@compile("./platform/common/protoReg.c");
@compile("./platform/common/mscLoop.c");
@compile("./platform/common/utf16.c");
@compile("./platform/common/windowFrame.c");

when (macos) {
	@compile("./platform/macos/state.m", "-fobjc-arc");
	@compile("./platform/macos/core/lifecycle.m", "-fobjc-arc");
	@compile("./platform/macos/core/window.m", "-fobjc-arc");
	@compile("./platform/macos/core/contentHost.m", "-fobjc-arc");
	@compile("./platform/macos/core/frame.m", "-fobjc-arc");
	@compile("./platform/macos/core/shell.m", "-fobjc-arc");
	@compile("./platform/macos/webview/bootstrap.m", "-fobjc-arc");
	@compile("./platform/macos/webview/nav_delegate.m", "-fobjc-arc");
	@compile("./platform/macos/webview/eval.m", "-fobjc-arc");
	@compile("./platform/macos/webview/webview.m", "-fobjc-arc");
	@compile("./platform/macos/webview/poll.m", "-fobjc-arc");
	@compile("./platform/macos/webview/protocol.m", "-fobjc-arc");
	@compile("./platform/macos/ipc/url_scheme.m", "-fobjc-arc");
	@compile("./platform/macos/chrome/menu.m", "-fobjc-arc");
	@compile("./platform/macos/chrome/tray.m", "-fobjc-arc");
	@compile("./platform/macos/chrome/notify.m", "-fobjc-arc");
	@compile("./platform/macos/chrome/dialog.m", "-fobjc-arc");
	@compile("./platform/macos/input/hotkey.m", "-fobjc-arc");
	@compile("./platform/macos/security/content_protect.m", "-fobjc-arc");
	// SDL3_PREFIX names an SDL3 install outside Homebrew (a remote Mac without it).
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
	// Reserve rpath so consumers can ship libSDL3.0.dylib bundled in their
	// .app's Contents/Frameworks/. Reserve header padding so make-app.sh can
	// install_name_tool the dev rpath out at packaging time.
	@passL("-Wl,-rpath,@executable_path/../Frameworks");
	@passL("-Wl,-headerpad_max_install_names");
	@passL("-framework Cocoa");
	@passL("-framework WebKit");
	@passL("-framework QuartzCore");
	@passL("-framework UserNotifications");
	@passL("-framework Carbon");
	@passL("-framework Security");
}

when (linux) {
	@compile("./platform/linux/state.c");
	@compile("./platform/linux/core/lifecycle.c");
	@compile("./platform/linux/core/window.c");
	@compile("./platform/linux/core/shell.c");
	@compile("./platform/linux/core/frame.c");
	@compile("./platform/linux/core/pump.c");
	@compile("./platform/linux/core/x11.c");
	@compile("./platform/linux/webview/poll.c");
	@compile("./platform/linux/webview/setup.c");
	@compile("./platform/linux/webview/messaging.c");
	@compile("./platform/linux/webview/nav.c");
	@compile("./platform/linux/webview/eval.c");
	@compile("./platform/linux/webview/protocol.c");
	@compile("./platform/linux/chrome/tray.c");
	@compile("./platform/linux/chrome/notify.c");
	@compile("./platform/linux/chrome/dialog.c");
	@compile("./platform/linux/input/hotkey.c");
	@compile("./platform/linux/input/input.c");
	@compile("./platform/linux/security/content_protect.c");
	// GTK4 + WebKitGTK 6.0 + libnotify + ayatana-appindicator-glib (GLib-only; the GTK3
	// appindicator cannot share a process with GTK4) + libsecret, flags via pkg-config.
	const gtkCflags = @comptime {
		const r = exec("pkg-config --cflags gtk4 webkitgtk-6.0 libnotify ayatana-appindicator-glib libsecret-1");
		if (!r.ok) throw new Error("Ion on Linux needs the GTK dev packages listed in ion/CLAUDE.md: " + r.error.message);
		return r.value.trim();
	};
	const gtkLibs = @comptime {
		const r = exec("pkg-config --libs gtk4 webkitgtk-6.0 libnotify ayatana-appindicator-glib libsecret-1");
		if (!r.ok) throw new Error("Ion on Linux needs the GTK dev packages listed in ion/CLAUDE.md: " + r.error.message);
		return r.value.trim();
	};
	@passC(gtkCflags);
	@passL(gtkLibs);
	// XGrabKey, XSendEvent and XKeysymToKeycode live in libX11; gtk4's pkg-config does not name it.
	@passL("-lX11");
	// XShapeCombineRectangles, which makes the content window input-transparent, lives in libXext.
	@passL("-lXext");
}

when (windows) {
	// Phase 2: Win32 host window + WebView2 child + IPC plumbing. Phase 3
	// replaces the chrome/* stubs with real Shell_NotifyIcon + Toast WinRT
	// + IFileOpenDialog impls. Phase 4 wires global hotkey via RegisterHotKey.
	@compile("./platform/windows/state.c");
	@compile("./platform/windows/utf8.c");
	@compile("./platform/windows/core/lifecycle.c");
	@compile("./platform/windows/core/manifest.c");
	@compile("./platform/windows/core/window.c");
	@compile("./platform/windows/core/composition.cpp");
	@compile("./platform/windows/core/shell.c");
	@compile("./platform/windows/webview/poll.c");
	@compile("./platform/windows/webview/controller.cpp");
	@compile("./platform/windows/webview/messaging.cpp");
	@compile("./platform/windows/webview/nav.cpp");
	@compile("./platform/windows/webview/eval.cpp");
	@compile("./platform/windows/webview/protocol.cpp");
	@compile("./platform/windows/webview/host.cpp");
	@compile("./platform/windows/chrome/tray.c");
	@compile("./platform/windows/chrome/notify.c");
	@compile("./platform/windows/chrome/dialog.c");
	@compile("./platform/windows/input/hotkey.c");
	@compile("./platform/windows/input/input.c");
	@compile("./platform/windows/security/content_protect.c");
	// WebView2 SDK headers — vendored under vendor/webview2/include/.
	// Path is resolved relative to this module's directory (src/).
	@passC("-I../vendor/webview2/include");
	// Ion calls the W entry points; the resource-id macros (IDC_ARROW, IDI_*) follow UNICODE.
	@passC("-DUNICODE -D_UNICODE");
	// Win32 link libs — Win32 API + COM + bcrypt (consumed by common/randombytes.c).
	@passL("-luser32");
	@passL("-lgdi32");
	@passL("-lole32");
	@passL("-lshell32");
	@passL("-lshlwapi");  // SHCreateMemStream (used by custom-protocol response builder)
	@passL("-lbcrypt");
	@passL("-luuid");
	@passL("-ladvapi32");  // Credential Manager: CredWriteW / CredReadW / CredDeleteW
	@passL("-ldcomp");
	@passL("-ldwmapi");
	@passL("-ld3d11");
	@passL("-ld2d1");
	@passL("-ldxgi");
	@passL("-limm32");
	@passL("-luiautomationcore");
	@passL("-loleaut32");
	// GUI subsystem — suppresses the default console window that pops up when
	// the user double-clicks a .exe. Without this flag, the linker defaults to
	// console subsystem and a terminal appears next to our window.
	//
	// Trade-off: console subsystem keeps stdout/stderr attached; GUI subsystem
	// detaches them. `console.log` from MS code becomes a no-op for the user.
	// Debug builds can redirect (`app.exe > log.txt 2>&1`) — see scripts/run.bat
	// pattern. A later phase can wire AllocConsole() behind an env var.
	@passL("-Wl,--subsystem,windows");
}

import {
	ionPollEvent, ionPollReady, ionLoopArm,
	ionMessageName, ionMessagePayload, ionMessageWebviewId,
	ionWindowEventId, ionWindowEventType, ionWindowLabel,
	ionInputType,
	ionQuit, ionLoopEndReason,
} from "./platform/bridge.h";
import { exec } from "std/process";
import { dispatchWindowEvent } from "./windowManager";
import { routeEmit } from "./webview";
import { dispatchInput } from "./input";
import { dispatchWake } from "./wake";
import { dispatchExitRequested, takeQuitRequest } from "./exit";

// msc's own loop: timers, spawn and actor completions. Ion's loop runs it
// without blocking each turn; ionLoopArm then tells the pump when to wake for it.
extern function msRunOnce(timeoutMs: int32): boolean;

export type Handler = (name: string, payload: string) => void;

const handlers: Handler[] = [];

// Register a JS→MS message handler. JS calls invoke()/call() from the
// @metascriptlang/ion npm package; every registered handler here receives
// (name, payload) and routes itself.
export function listen(handler: Handler): void {
	handlers.push(handler);
}

// The webview that sent the message being dispatched, or -1 for app-global
// producers (tray, hotkey, notification, deep link). Valid inside a listener.
export function messageWebviewId(): int32 {
	return ionMessageWebviewId();
}

// Reserved channel — JS-side emit/emitTo posts here; MS routes via
// windowManager.routeEmit. Keep in sync with web/src/protocol.ts (CHANNEL_EMIT)
// and src/platform/common/protocol.h (ION_CHANNEL_EMIT).
const CHANNEL_EMIT = "__emit";

function dispatchRecord(evt: int32): void {
	if (evt === 2) {
		const name = ionMessageName();
		const payload = ionMessagePayload();
		if (name === CHANNEL_EMIT) {
			routeEmit(payload);
		} else {
			const n = handlers.length;
			for (let i = 0; i < n; i++) handlers[i](name, payload);
		}
	} else if (evt === 3) {
		const id    = ionWindowEventId();
		const type  = ionWindowEventType();
		const label = ionWindowLabel(id);
		dispatchWindowEvent(label, type);
	} else if (evt === 4) {
		dispatchInput(ionInputType());
	} else if (evt === 6) {
		dispatchWake();
	}
}

// One non-blocking turn for the Win32 move/size loop and the macOS live-resize loop, which never
// return to runLoop (ionModalPump in src/platform/windows/webview/poll.c, ionMacModalPump in
// src/platform/macos/webview/poll.m): msc's loop, then every record ready.
@exportName("ionModalTurn")
function modalTurn(): void {
	msRunOnce(0 as int32);
	ionLoopArm();
	let evt = ionPollReady();
	while (evt !== 0) {
		dispatchRecord(evt);
		evt = ionPollReady();
	}
}

let _loopEnd = "";

// Why the last runLoop returned: "quit() was called", "the last window closed", "SIGTERM",
// "SIGINT", "WM_QUIT", or a quit request's source on macOS; "" while it runs or before.
export function loopEndReason(): string { return _loopEnd; }

// Block on the platform event loop, dispatching IPC messages to registered
// listeners and running msc's timers and completions. Returns when the
// user closes the window (or Cmd+Q). Tears down ion afterwards.
export function runLoop(): void {
	_loopEnd = "";
	let running = true;
	while (running) {
		msRunOnce(0 as int32);
		if (takeQuitRequest()) {
			running = !dispatchExitRequested();
			if (!running) _loopEnd = "quit() was called";
			continue;
		}
		ionLoopArm();
		const evt = ionPollEvent();
		if (evt === 1) {
			running = false;
			_loopEnd = ionLoopEndReason();
		} else if (evt === 7) {
			running = !dispatchExitRequested();
			if (!running) _loopEnd = ionLoopEndReason();
		} else {
			dispatchRecord(evt);
		}
	}
	ionQuit();
}
