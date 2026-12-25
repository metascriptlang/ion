// Pointer lock, as W3C's: the cursor is hidden and held where it is, and a drag goes on past the edge of
// the screen.
//
//   onPointer((e) => {
//     if (e.kind === PointerKind.Button && e.pressed) lockPointer(win);
//     if (e.kind === PointerKind.Button && !e.pressed) unlockPointer(win);
//     if (e.kind === PointerKind.Motion && isPointerLocked(win)) value += e.dx;
//   });

import { ionWindowLockPointer, ionWindowUnlockPointer, ionWindowIsPointerLocked } from "./platform/bridge.h";
import { Window } from "./windowManager";

const ION_LOCK_OK: int32 = 0 as int32;
const ION_LOCK_UNFOCUSED: int32 = -1 as int32;
const ION_LOCK_WAYLAND: int32 = -2 as int32;

export interface PointerLockOptions {
	// dx and dy as the mouse counts them, without the system's pointer speed and acceleration.
	unadjustedMovement: boolean;
}

// Until unlockPointer, motion events carry dx and dy while x and y stay, and a webview under the cursor
// gets nothing. The lock ends when the window loses the focus, hides or closes, and does not come back
// by itself: read isPointerLocked in onFocus.
export function lockPointer(win: Window, options: PointerLockOptions = { unadjustedMovement: false }): Result<void, string> {
	const code = ionWindowLockPointer(win.id, options.unadjustedMovement ? (1 as int32) : (0 as int32));
	if (code === ION_LOCK_OK) return Result.ok(null);
	if (code === ION_LOCK_UNFOCUSED) return Result.err(`lockPointer: the window '${win.label}' does not have the focus`);
	if (code === ION_LOCK_WAYLAND) return Result.err("lockPointer: GTK4 has no pointer lock on Wayland; call requestX11 before the first window");
	return Result.err("lockPointer: the system refused it");
}

export function unlockPointer(win: Window): void { ionWindowUnlockPointer(win.id); }
export function isPointerLocked(win: Window): boolean { return ionWindowIsPointerLocked(win.id) !== (0 as int32); }
