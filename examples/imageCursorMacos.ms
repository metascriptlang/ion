// macOS check of createCursor / setImageCursor: a 32 x 38 RGBA image becomes the content's cursor
// at 32 x 38 points with its hotspot and pixels intact, setCursor goes back to a shape (each of
// the hands and the refusal is the NSCursor the content registers), and bad
// input is refused by name. Whether the pointer shows it on screen is reported (INFO), not
// checked: a person sees it with IMAGE_CURSOR_PERSON=1, which keeps the window open 15 s.

import {
	createWindow, defaultOptions, closeWindow, runLoop, windowRoot, createCursor, setImageCursor, setCursor,
	CursorArrow, CursorGrab, CursorGrabbing, CursorNotAllowed, ImageCursor, Window,
} from "../src/index";
import { env, exit } from "std/process";

when (macos) {
	@compile("./imageCursorMacos.m", "-fobjc-arc");
}
@include("./imageCursorMacos.h");

extern function icDescribe(root: Ptr<void>, px: int32, py: int32): cstring;
extern function icShape(root: Ptr<void>): cstring;
extern function icCurrentIsImage(root: Ptr<void>): int32;

const W: int32 = 32 as int32;
const H: int32 = 38 as int32;

let failures = 0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

// Opaque red on and left of the diagonal, a translucent blue square at (20..27, 28..35), clear elsewhere.
function image(): uint8[] {
	const out: uint8[] = [];
	for (let y = 0; y < H; y++) {
		for (let x = 0; x < W; x++) {
			if (x <= y && x < 16) { out.push(255 as uint8); out.push(0 as uint8); out.push(0 as uint8); out.push(255 as uint8); }
			else if (x >= 20 && x < 28 && y >= 28 && y < 36) { out.push(0 as uint8); out.push(0 as uint8); out.push(255 as uint8); out.push(128 as uint8); }
			else { out.push(0 as uint8); out.push(0 as uint8); out.push(0 as uint8); out.push(0 as uint8); }
		}
	}
	return out;
}

function openMain(): Window {
	const created = createWindow("main", defaultOptions("Ion image cursor", 360 as int32, 240 as int32));
	if (created === null) throw new Error("imageCursorMacos: no window");
	return created;
}

const win = openMain();
const root = windowRoot(win);
const person = env.get("IMAGE_CURSOR_PERSON") === "1";

function refused(what: string, made: Result<ImageCursor, string>, needle: string): void {
	check(`${what} is refused (${made.ok ? "made" : made.error})`, !made.ok && made.error.includes(needle));
}

function shows(cursor: int32, want: string): void {
	setCursor(win, cursor);
	const got = icShape(root) as string;
	check(`setCursor(${cursor}) registers ${want} (${got})`, got === want);
}

setTimeout((): void => {
	refused("a short buffer", createCursor([0 as uint8, 0 as uint8, 0 as uint8, 0 as uint8], W, H, 0 as int32, 0 as int32), "bytes");
	refused("a hotspot outside the image", createCursor(image(), W, H, W, 0 as int32), "hotspot");
	refused("a zero size", createCursor([], 0 as int32, H, 0 as int32, 0 as int32), "image size");

	const made = createCursor(image(), W, H, 3 as int32, 1 as int32);
	check(`a 32 x 38 image makes a cursor (${made.ok ? made.value.id : made.error})`, made.ok);
	if (!made.ok) { closeWindow(win); return; }
	setImageCursor(win, made.value);
	const red = icDescribe(root, 0 as int32, 5 as int32) as string;
	check(`the content's cursor is the image (${red})`, red === "32x38pt 32x38px hot=3,1 px(0,5)=255,0,0,255");
	const blue = icDescribe(root, 21 as int32, 30 as int32) as string;
	check(`straight alpha survives (${blue})`, blue.endsWith("px(21,30)=0,0,255,128"));
	const clear = icDescribe(root, 31 as int32, 0 as int32) as string;
	check(`clear pixels stay clear (${clear})`, clear.endsWith("px(31,0)=0,0,0,0"));
	console.log(`INFO NSCursor.currentCursor is the image with the pointer over the window: ${icCurrentIsImage(root)}`);

	const done = (): void => {
		setCursor(win, CursorArrow);
		check(`setCursor goes back to a shape (${icDescribe(root, 0 as int32, 0 as int32) as string})`, (icDescribe(root, 0 as int32, 0 as int32) as string) === "none");
		shows(CursorArrow, "arrow");
		shows(CursorGrab, "openHand");
		shows(CursorGrabbing, "closedHand");
		shows(CursorNotAllowed, "operationNotAllowed");
		console.log(`imageCursorMacos: done, ${failures} failed`);
		closeWindow(win);
	};
	if (person) {
		console.log("ACTION move the pointer over the window: a red wedge with a blue square, tip at the top left");
		setTimeout(done, 15000);
	} else done();
}, 500);

runLoop();
exit(failures === 0 ? 0 : 1);
