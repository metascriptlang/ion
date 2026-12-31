// macOS content input check: the nativeContent layout (a panel, a webview child, a badge over
// the webview's corner) driven by events posted to the app's own queue (inputProbeMacos.m).
// Checks the window records (resize, focus, pointer buttons 1-3, motion, wheel, leave, key,
// text, preedit), the app's hit-test giving the badge the click over the webview, the webview's
// own click in CSS pixels, keyboard focus moving between the content and the webview, the wheel
// signs against the page's WheelEvent, the wheel unit (lines from a notch, device pixels from a
// trackpad), and the Vietnamese Telex input method typing "việt" (enabled for the run and put
// back; skipped when the app is not frontmost), the same keys with text input off, and Option as Alt on the left with the ABC
// layout: left Option+Shift+B types "B" with Alt left unconsumed and left Option+E starts no
// accent, while right Option+E, and left Option+E once the setting is off, compose "é".
// Run: msc build examples/contentInputMacos.ms && out/debug/contentInputMacos

import {
	createWindow, defaultOptions, windowRoot, windowDevice, commit, focusContent,
	createWebview, webviewNode, setWebviewBounds, focusWebview, listen, runLoop, closeWindow,
	setTextInput, setOptionAsAlt, OptionAsAltLeft, OptionAsAltNeither,
	onPointer, onKey, onText, onImePreedit, onFocus, onResize, keyName, keyMods,
	PointerEvent, PointerKind, DeltaMode, KeyEvent, KeyAction, KeyMod, Webview, Window,
} from "../src/index";
import { contentAttach, contentMove, contentPanel } from "./content/content";
import { exit } from "std/process";

when (macos) {
	@compile("./inputProbeMacos.m", "-fobjc-arc");
	@passL("-framework WebKit");
}
@include("./inputProbeMacos.h");

extern function ipActivate(root: Ptr<void>): void;
extern function ipClick(root: Ptr<void>, x: int32, y: int32, button: int32, mods: int32): void;
extern function ipButton(root: Ptr<void>, x: int32, y: int32, button: int32, mods: int32): void;
extern function ipMove(root: Ptr<void>, x: int32, y: int32, mods: int32): void;
extern function ipScroll(root: Ptr<void>, x: int32, y: int32, unitPixels: int32, down: int32, right: int32, mods: int32): void;
extern function ipLeave(root: Ptr<void>, mods: int32): void;
extern function ipSelectInputSource(id: cstring): int32;
extern function ipRestoreInputSource(): void;
extern function ipAppActive(root: Ptr<void>): int32;
extern function ipDeviceKey(root: Ptr<void>, keyCode: int32, mods: int32): void;
extern function ipKey(root: Ptr<void>, keyCode: int32, chars: cstring, bare: cstring, mods: int32): void;
extern function ipMarked(root: Ptr<void>, utf8: cstring, caretUtf16: int32): void;
extern function ipCommit(root: Ptr<void>, utf8: cstring): void;
extern function ipWebviewIsFirstResponder(root: Ptr<void>): int32;

const PAGE = "data:text/html,<body style='margin:0;background:%23f4f4f4'><input id=box>"
	+ "<script>addEventListener('pointerdown',e=>window.__ion__.post('webview.click',e.clientX+','+e.clientY));"
	+ "addEventListener('keydown',e=>window.__ion__.post('webview.key',e.code));"
	+ "addEventListener('wheel',e=>window.__ion__.post('webview.wheel',Math.sign(e.deltaX)+','+Math.sign(e.deltaY)))</script></body>";

const STEP_MS = 300;
// The first key after the input method is selected waits for its process to start.
const INPUT_METHOD_START_MS = 3000;
const SHIFT: int32 = 1 as int32;
const CTRL: int32 = 2 as int32;
const ALT: int32 = 4 as int32;
const ALT_RIGHT: int32 = 256 as int32;

struct Rect {
	x: int32;
	y: int32;
	w: int32;
	h: int32;
}

function inside(r: Rect, x: float64, y: float64): boolean {
	return x >= (r.x as float64) && y >= (r.y as float64)
		&& x < ((r.x + r.w) as float64) && y < ((r.y + r.h) as float64);
}

const panelRect: Rect = { x: 24 as int32, y: 24 as int32, w: 420 as int32, h: 220 as int32 };
const webRect: Rect = { x: 480 as int32, y: 24 as int32, w: 560 as int32, h: 520 as int32 };
const badgeRect: Rect = { x: 900 as int32, y: 12 as int32, w: 160 as int32, h: 64 as int32 };

let failures = 0;
let stepName = "start";
let scale = 0.0;
let resizes = 0;
let lastW: int32 = 0 as int32;
let lastH: int32 = 0 as int32;
let focusTrue = 0;
let clicks = "";
let keys = "";
let chords = "";
let texts = "";
let preedits = "";
let typed = "";
let pageClicks = "";
let pageKeys = "";
let pageWheels = "";
let motions = "";
let wheels = "";
let pointerMods = "";
let leaves = 0;

function check(what: string, ok: boolean): void {
	if (!ok) failures += 1;
	console.log(`${ok ? "PASS" : "FAIL"} [${stepName}] ${what}`);
}

function hitName(x: float64, y: float64): string {
	if (inside(badgeRect, x, y)) return "badge";
	if (inside(webRect, x, y)) return "webview";
	if (inside(panelRect, x, y)) return "panel";
	return "background";
}

function hexUnits(s: string): string {
	let out = "";
	for (let i = 0; i < s.length; i++) out += `${i > 0 ? "." : ""}${s.charCodeAt(i).toString(16)}`;
	return out;
}

function resetStep(name: string): void {
	stepName = name;
	clicks = "";
	keys = "";
	chords = "";
	texts = "";
	preedits = "";
	typed = "";
	pageClicks = "";
	pageKeys = "";
	pageWheels = "";
	motions = "";
	wheels = "";
	pointerMods = "";
	leaves = 0;
}

const TELEX = "com.apple.inputmethod.VietnameseIM.VietnameseSimpleTelex";
// v i e e j t space
const TELEX_KEYS: int32[] = [0x09 as int32, 0x22 as int32, 0x0E as int32, 0x0E as int32, 0x26 as int32, 0x11 as int32, 0x31 as int32];
let telex = false;
let active = false;
const ABC = "com.apple.keylayout.ABC";
let abc = false;

function act(win: Window, root: Ptr<void>, i: int32): void {
	if (i === 0) {
		resetStep("activate");
		ipActivate(root);
	} else if (i === 1) {
		resetStep("click panel");
		ipClick(root, 200 as int32, 120 as int32, 1 as int32, 0 as int32);
	} else if (i === 2) {
		resetStep("click badge over the webview");
		ipClick(root, 980 as int32, 44 as int32, 1 as int32, 0 as int32);
	} else if (i === 3) {
		resetStep("click webview");
		ipClick(root, 700 as int32, 260 as int32, 1 as int32, 0 as int32);
	} else if (i === 4) {
		resetStep("key B into the webview");
		ipKey(root, 0x0B as int32, "b", "b", 0 as int32);
	} else if (i === 5) {
		resetStep("Shift+click panel");
		ipClick(root, 200 as int32, 120 as int32, 1 as int32, SHIFT);
	} else if (i === 6) {
		resetStep("key A");
		ipKey(root, 0x00 as int32, "a", "a", 0 as int32);
	} else if (i === 7) {
		resetStep("Shift+A");
		ipKey(root, 0x00 as int32, "A", "a", SHIFT);
	} else if (i === 8) {
		resetStep("Enter");
		ipKey(root, 0x24 as int32, "\r", "\r", 0 as int32);
	} else if (i === 9) {
		resetStep("Ctrl+C");
		ipKey(root, 0x08 as int32, "\u0003", "c", CTRL);
	} else if (i === 10) {
		resetStep("e acute from the layout");
		ipKey(root, 0x0E as int32, "é", "e", 0 as int32);
	} else if (i === 11) {
		resetStep("IME preedit and commit");
		ipMarked(root, "日本", 1 as int32);
		ipMarked(root, "😀x", 3 as int32);
		ipCommit(root, "日本語");
	} else if (i === 12) {
		resetStep("right button on the panel");
		ipButton(root, 200 as int32, 120 as int32, 2 as int32, 0 as int32);
	} else if (i === 13) {
		resetStep("middle button on the panel");
		ipButton(root, 200 as int32, 120 as int32, 3 as int32, 0 as int32);
	} else if (i === 14) {
		resetStep("motion");
		ipMove(root, 210 as int32, 130 as int32, CTRL);
		ipMove(root, 230 as int32, 150 as int32, CTRL);
	} else if (i === 15) {
		resetStep("wheel one line down over the webview");
		ipScroll(root, 700 as int32, 260 as int32, 0 as int32, 1 as int32, 0 as int32, 0 as int32);
	} else if (i === 16) {
		resetStep("wheel one line right over the webview");
		ipScroll(root, 700 as int32, 260 as int32, 0 as int32, 0 as int32, 1 as int32, 0 as int32);
	} else if (i === 17) {
		resetStep("precise scroll 20 px down");
		ipScroll(root, 200 as int32, 120 as int32, 1 as int32, 20 as int32, 0 as int32, SHIFT);
	} else if (i === 18) {
		resetStep("leave");
		ipLeave(root, ALT);
	} else if (i === 19) {
		resetStep("select Vietnamese Telex");
		telex = ipSelectInputSource(TELEX) !== (0 as int32);
		focusContent(win);
	} else if (i === 20) {
		resetStep("Vietnamese Telex: vieejt then space");
		active = ipAppActive(root) !== (0 as int32);
		if (telex && active) for (const k of TELEX_KEYS) ipDeviceKey(root, k, 0 as int32);
	} else if (i === 21) {
		resetStep("Vietnamese Telex: i in progress");
		if (telex && active) ipDeviceKey(root, 0x22 as int32, 0 as int32);
	} else if (i === 22) {
		resetStep("text input off: d, then vieejt and space");
		setTextInput(win, false);
		if (telex && active) for (const k of [0x02 as int32, ...TELEX_KEYS]) ipDeviceKey(root, k, 0 as int32);
	} else if (i === 23) {
		resetStep("text input on again: vieejt then space");
		setTextInput(win, true);
		if (telex && active) for (const k of TELEX_KEYS) ipDeviceKey(root, k, 0 as int32);
	} else if (i === 24) {
		resetStep("select ABC, Option as Alt on the left");
		abc = ipSelectInputSource(ABC) !== (0 as int32);
		setOptionAsAlt(win, OptionAsAltLeft);
		focusContent(win);
	} else if (i === 25) {
		resetStep("left Option+Shift+B as Alt");
		active = ipAppActive(root) !== (0 as int32);
		ipDeviceKey(root, 0x0B as int32, SHIFT | ALT);
	} else if (i === 26) {
		resetStep("left Option+E as Alt");
		ipDeviceKey(root, 0x0E as int32, ALT);
	} else if (i === 27) {
		resetStep("right Option+E then E");
		ipDeviceKey(root, 0x0E as int32, ALT | ALT_RIGHT);
		ipDeviceKey(root, 0x0E as int32, 0 as int32);
	} else if (i === 28) {
		resetStep("Option as Alt off: left Option+E then E");
		setOptionAsAlt(win, OptionAsAltNeither);
		ipDeviceKey(root, 0x0E as int32, ALT);
		ipDeviceKey(root, 0x0E as int32, 0 as int32);
	}
}

function verify(root: Ptr<void>, i: int32): void {
	if (i === 0) {
		check(`focus true received (${focusTrue})`, focusTrue > 0);
		check(`resize ${lastW}x${lastH} == ${1100.0 * scale}x${640.0 * scale}`,
		      resizes > 0 && (lastW as float64) === 1100.0 * scale && (lastH as float64) === 640.0 * scale);
	} else if (i === 1) {
		check(`host click '${clicks}' == 'panel 200,120 b1'`, clicks === "panel 200,120 b1 ");
	} else if (i === 2) {
		check(`host click '${clicks}' == 'badge 980,44 b1'`, clicks === "badge 980,44 b1 ");
		check(`page got no click ('${pageClicks}')`, pageClicks === "");
	} else if (i === 3) {
		const want = `${((700 - 480) as float64 / scale) as int32},${((260 - 24) as float64 / scale) as int32}`;
		check(`host saw the click on the webview ('${clicks}')`, clicks === "webview 700,260 b1 ");
		check(`page click '${pageClicks}' == '${want}' (CSS px)`, pageClicks === want);
		check("webview is first responder", ipWebviewIsFirstResponder(root) !== (0 as int32));
	} else if (i === 4) {
		check(`page key '${pageKeys}' == 'KeyB'`, pageKeys === "KeyB");
		check(`host got no key ('${keys}')`, keys === "");
	} else if (i === 5) {
		check(`host click '${clicks}' == 'panel 200,120 b1 shift'`, clicks === "panel 200,120 b1 shift ");
		check("content is first responder again", ipWebviewIsFirstResponder(root) === (0 as int32));
	} else if (i === 6) {
		check(`key '${keys}' == 'KeyA:a'`, keys === "KeyA:a ");
		check(`text '${texts}' == ''`, texts === "");
		check(`chord '${chords}' == 'KeyA:61/61 KeyA:/61^'`, chords === "KeyA:61/61 KeyA:/61^ ");
	} else if (i === 7) {
		check(`key '${keys}' == 'KeyA:A shift consumed-shift'`, keys === "KeyA:A shift consumed-shift ");
	} else if (i === 8) {
		check(`key '${keys}' == 'Enter:'`, keys === "Enter: ");
		check(`text '${texts}' == ''`, texts === "");
		check(`chord '${chords}' == 'Enter:d/d Enter:/d^'`, chords === "Enter:d/d Enter:/d^ ");
	} else if (i === 9) {
		check(`key '${keys}' == 'KeyC:'`, keys === "KeyC: ");
		check(`text '${texts}' == ''`, texts === "");
		check(`chord '${chords}' == 'KeyC:63/3 KeyC:/3^'`, chords === "KeyC:63/3 KeyC:/3^ ");
	} else if (i === 10) {
		check(`key '${keys}' == 'KeyE:é'`, keys === "KeyE:é ");
	} else if (i === 11) {
		check(`preedit '${preedits}' == '日本@1 😀x@3 @0'`, preedits === "日本@1 😀x@3 @0 ");
		check(`text '${texts}' == '日本語'`, texts === "日本語 ");
	} else if (i === 12) {
		check(`host click '${clicks}' == 'panel 200,120 b2'`, clicks === "panel 200,120 b2 ");
	} else if (i === 13) {
		check(`host click '${clicks}' == 'panel 200,120 b3'`, clicks === "panel 200,120 b3 ");
	} else if (i === 14) {
		check(`motion '${motions}' has '210,130 then 230,150 +20,+20'`, motions.includes("230,150 +20,+20 ") && motions.includes("210,130 "));
		check(`motion mods '${pointerMods}' are all Ctrl`, pointerMods !== "" && pointerMods.split("ctrl ").join("") === "");
	} else if (i === 15) {
		check(`page wheel '${pageWheels}' == '0,1' (WebKit: +deltaY is down)`, pageWheels === "0,1");
		check(`wheel '${wheels}' == '0,-1 line' (+y is up)`, wheels === "0,-1 line ");
	} else if (i === 16) {
		check(`page wheel '${pageWheels}' == '1,0' (WebKit: +deltaX is right)`, pageWheels === "1,0");
		check(`wheel '${wheels}' == '1,0 line' (+x is right)`, wheels === "1,0 line ");
	} else if (i === 17) {
		check(`wheel '${wheels}' == '0,${-20.0 * scale} px' (20 points in device pixels)`, wheels === `0,${-20.0 * scale} px `);
		check(`wheel mods '${pointerMods}' == 'shift'`, pointerMods === "shift ");
	} else if (i === 18) {
		check(`leave records ${leaves} == 1`, leaves === 1);
		check(`leave mods '${pointerMods}' == 'alt'`, pointerMods === "alt ");
	} else if (i >= 20 && i <= 23) {
		if (i === 23) ipRestoreInputSource();
		if (!telex || !active) {
			console.log(`SKIP [${stepName}] ${!telex ? TELEX + " cannot be selected" : "the app is not frontmost, so no input method serves it"}`);
			return;
		}
		if (i === 21) {
			check(`preedit '${preedits}' == 'i@1'`, preedits === "i@1 ");
			return;
		}
		if (i === 22) {
			check(`typed '${typed}' == 'dvieejt ', and '${texts}' == ''`, typed === "dvieejt " && texts === "");
			check(`preedit '${preedits}' == '@0', the i dropped`, preedits === "@0 ");
			return;
		}
		check(`typed '${typed}' == 'việt '`, typed === "việt ");
		check(`preedit '${preedits}' has 'iệt' and ends empty`, preedits.includes("iệt@") && preedits.endsWith(" @0 "));
	} else if (i >= 25 && (!abc || !active)) {
		if (i === 28) ipRestoreInputSource();
		console.log(`SKIP [${stepName}] ${!abc ? ABC + " cannot be selected" : "the app is not frontmost, so the layout's dead keys do not serve it"}`);
	} else if (i === 25) {
		check(`key '${keys}' == 'KeyB:B shift alt consumed-shift'`, keys === "KeyB:B shift alt consumed-shift ");
		check(`preedit '${preedits}' == ''`, preedits === "");
	} else if (i === 26) {
		check(`key '${keys}' == 'KeyE:e alt'`, keys === "KeyE:e alt ");
		check(`preedit '${preedits}' == ''`, preedits === "");
	} else if (i === 27 || i === 28) {
		if (i === 28) ipRestoreInputSource();
		check(`typed '${typed}' == 'é'`, typed === "é");
		check(`preedit '${preedits}' starts an accent`, preedits !== "" && !preedits.startsWith("@"));
	}
}

function step(win: Window, root: Ptr<void>, i: int32): void {
	if (i > (28 as int32)) {
		console.log(failures === 0 ? "contentInputMacos: all PASS" : `contentInputMacos: ${failures} FAIL`);
		closeWindow(win);
		return;
	}
	act(win, root, i);
	setTimeout((): void => {
		verify(root, i);
		step(win, root, (i + 1) as int32);
	}, i === 20 ? INPUT_METHOD_START_MS : STEP_MS);
}

function modNames(mods: BitSet<KeyMod>): string {
	const names: string[] = [];
	if (mods.has(KeyMod.Shift)) names.push("shift");
	if (mods.has(KeyMod.Ctrl)) names.push("ctrl");
	if (mods.has(KeyMod.Alt)) names.push("alt");
	return names.join("+");
}

function main(): int32 {
	const created = createWindow("main", defaultOptions("Ion content input", 1100 as int32, 640 as int32));
	if (created === null) {
		console.log("contentInputMacos: no window");
		return 1;
	}
	const win: Window = created;
	const opened = createWebview(win, "page", PAGE);
	if (opened === null) {
		console.log("contentInputMacos: no webview");
		return 1;
	}
	const web: Webview = opened;
	const root = windowRoot(win);
	const device = windowDevice(win);
	const panel = contentPanel(device, panelRect.w, panelRect.h, "native panel", 0x2f6fdb as uint32);
	const badge = contentPanel(device, badgeRect.w, badgeRect.h, "native badge", 0xd2452f as uint32);
	contentAttach(root, panel, 1 as int32);
	contentAttach(root, webviewNode(web), 1 as int32);
	contentAttach(root, badge, 1 as int32);
	contentMove(panel, panelRect.x, panelRect.y, panelRect.w, panelRect.h);
	contentMove(badge, badgeRect.x, badgeRect.y, badgeRect.w, badgeRect.h);
	setWebviewBounds(web, webRect.x, webRect.y, webRect.w, webRect.h);
	commit(win);

	onPointer((e: PointerEvent): void => {
		const hit = hitName(e.x, e.y);
		const sign = (v: float64): string => v > 0.0 ? `+${v}` : `${v}`;
		if (e.kind === PointerKind.Motion) motions += `${e.x as int32},${e.y as int32} ${sign(e.dx)},${sign(e.dy)} `;
		if (e.kind === PointerKind.Wheel) wheels += `${e.dx},${e.dy} ${e.deltaMode === DeltaMode.Line ? "line" : "px"} `;
		if (e.kind === PointerKind.Leave) leaves += 1;
		if (e.kind !== PointerKind.Button) pointerMods += `${modNames(e.mods)} `;
		if (e.kind !== PointerKind.Button || !e.pressed) return;
		const shift = e.mods.has(KeyMod.Shift) ? " shift" : "";
		clicks += `${hit} ${e.x as int32},${e.y as int32} b${e.button}${shift} `;
		if (hit === "webview") focusWebview(web);
		else focusContent(win);
	});
	onKey((e: KeyEvent): void => {
		if (e.action === KeyAction.Release) return;
		if (keyName(e.key).startsWith("Shift") || keyName(e.key).startsWith("Control")) return;
		const shift = e.mods.has(KeyMod.Shift) ? " shift" : "";
		const alt = e.mods.has(KeyMod.Alt) ? " alt" : "";
		const consumed = e.consumedMods.has(KeyMod.Shift) ? " consumed-shift" : "";
		const consumedAlt = e.consumedMods.has(KeyMod.Alt) ? " consumed-alt" : "";
		keys += `${keyName(e.key)}:${e.text}${shift}${alt}${consumed}${consumedAlt} `;
		typed += e.text;
	});
	onKey((e: KeyEvent): void => {
		if (keyName(e.key).startsWith("Shift") || keyName(e.key).startsWith("Control")) return;
		const up = e.action === KeyAction.Release ? "^" : "";
		chords += `${keyName(e.key)}:${hexUnits(e.chordText)}/${hexUnits(e.allModsText)}${up} `;
	});
	onText((window: int32, text: string): void => {
		texts += `${text} `;
		typed += text;
	});
	onImePreedit((window: int32, text: string, cursor: int32): void => { preedits += `${text}@${cursor} `; });
	onFocus((window: int32, focused: boolean): void => { if (focused) focusTrue += 1; });
	onResize((window: int32, w: int32, h: int32, s: float64): void => {
		resizes += 1;
		lastW = w;
		lastH = h;
		scale = s;
	});
	listen((name: string, payload: string): void => {
		if (name === "webview.click") pageClicks += payload;
		if (name === "webview.key") pageKeys += payload;
		if (name === "webview.wheel") pageWheels += payload;
	});

	setTimeout((): void => { step(win, root, 0 as int32); }, 800);
	runLoop();
	return failures === 0 ? 0 : 1;
}

exit(main());
