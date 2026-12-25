// A number dragged past the edge of the screen: press in the window and pull. The title shows the number,
// one step for each logical pixel, and the cursor is back where it was on release.
// Run: msc build examples/pointerLock.ms && out/debug/pointerLock

import {
	createWindow, defaultOptions, runLoop, requestX11, setTitle, lockPointer, unlockPointer, isPointerLocked,
	onPointer, onResize, PointerEvent, PointerKind,
} from "../src/index";

requestX11();
const win = createWindow("main", defaultOptions("Drag me", 360 as int32, 160 as int32));
if (win === null) throw new Error("pointerLock: no window");

let value = 0.0;
let scale = 1.0;
onResize((window: int32, width: int32, height: int32, s: float64): void => { scale = s; });
onPointer((e: PointerEvent): void => {
	if (e.kind === PointerKind.Button && e.button === (1 as int32)) {
		if (e.pressed) {
			const locked = lockPointer(win);
			if (!locked.ok) console.error(locked.error);
		} else unlockPointer(win);
	}
	if (e.kind === PointerKind.Motion && isPointerLocked(win)) {
		value += e.dx / scale;
		setTitle(win, Math.round(value).toString());
	}
});
runLoop();
