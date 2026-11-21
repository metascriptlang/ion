import {
	createWindow, defaultOptions, commit, closeWindow, windowRoot, runLoop, setDecorations,
	titleBarInset, startWindowDrag, TitleBarOverlay, onPointer, PointerEvent, PointerKind, Window,
} from "../src/index";
import { exit } from "std/process";

when (macos) {
	@compile("./titleBarMacos.m", "-fobjc-arc");
}
@include("./titleBarMacos.h");

extern function tbBind(root: Ptr<void>): void;
extern function tbFullSize(): int32;
extern function tbTransparent(): int32;
extern function tbTitleHidden(): int32;
extern function tbButtonsShown(): int32;
extern function tbRootCoversStrip(): int32;
extern function tbDrag(x: int32, yFromTop: int32, dx: int32): void;
extern function tbDragIn(standard: int32, x: int32, yFromTop: int32, dx: int32): void;
extern function tbBindStandard(root: Ptr<void>): void;
extern function tbPrimaryHeld(): int32;
extern function tbDone(): int32;
extern function tbMoved(): int32;

const DRAG: int32 = 60 as int32;
let failures = 0;
let armed = false;
let overlay: Window | null = null;
let standard: Window | null = null;
let stripMiddle: int32 = 0 as int32;
let heldAtCall: int32 = -1 as int32;
let armedMoved: int32 = 0 as int32;
let stripMoved: int32 = 0 as int32;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function open(label: string, overlaid: boolean): Window {
	const base = defaultOptions(`Ion title bar ${label}`, 480 as int32, 300 as int32);
	const created = createWindow(label, overlaid ? { ...base, titleBar: TitleBarOverlay } : base);
	if (created === null) throw new Error("no window");
	commit(created);
	return created;
}

function afterDrag(next: () => void): void {
	if (tbDone() === (0 as int32)) {
		setTimeout((): void => { afterDrag(next); }, 100);
		return;
	}
	next();
}

function finish(): void {
	console.log(`titleBarMacos: done, ${failures} failed`);
	if (overlay !== null) closeWindow(overlay);
	if (standard !== null) closeWindow(standard);
}

function stripDrag(): void {
	tbDrag(240 as int32, stripMiddle, DRAG);
	afterDrag((): void => {
		stripMoved = tbMoved();
		tbDragIn(1 as int32, 240 as int32, 14 as int32, DRAG);
		afterDrag((): void => {
			const control = tbMoved();
			if (control === (0 as int32)) {
				console.log(`SKIP the window drags: a posted drag on a standard window's own titlebar moved it 0 pt, so posted events drive no window drag on this host (startWindowDrag moved ${armedMoved}, the overlay strip ${stripMoved})`);
			} else {
				check(`startWindowDrag from the press handler moves the window with the pointer (${armedMoved} of ${DRAG} pt; control ${control})`,
					armedMoved >= DRAG - (4 as int32) && armedMoved <= DRAG + (4 as int32));
				console.log(`INFO a drag on the overlay strip, over the content, without startWindowDrag moved the window ${stripMoved} pt`);
			}
			finish();
		});
	});
}

function armedDrag(): void {
	armed = true;
	tbDrag(240 as int32, 200 as int32, DRAG);
	afterDrag((): void => {
		armed = false;
		armedMoved = tbMoved();
		check(`the press handler sees Ion holding the primary press for startWindowDrag (${heldAtCall})`, heldAtCall === (1 as int32));
		setTimeout(stripDrag, 300);
	});
}

function plainDrag(): void {
	tbDrag(240 as int32, 200 as int32, DRAG);
	afterDrag((): void => {
		check(`a drag on the content without startWindowDrag leaves the window (${tbMoved()} pt)`, tbMoved() === (0 as int32));
		setTimeout(armedDrag, 300);
	});
}

function main(): int32 {
	const std = open("standard", false);
	standard = std;
	tbBindStandard(windowRoot(std));
	const plain = titleBarInset(std);
	check(`a standard titlebar has no inset (${plain.height}, ${plain.leading})`, plain.height === (0 as int32) && plain.leading === (0 as int32));

	const win = open("overlay", true);
	overlay = win;
	tbBind(windowRoot(win));
	check("TitleBarOverlay: full-size content view, transparent titlebar, hidden title",
		tbFullSize() === (1 as int32) && tbTransparent() === (1 as int32) && tbTitleHidden() === (1 as int32));
	check("TitleBarOverlay keeps the three traffic lights", tbButtonsShown() === (1 as int32));
	check("the window root covers the titlebar strip", tbRootCoversStrip() === (1 as int32));
	const inset = titleBarInset(win);
	check(`titleBarInset gives the strip and the traffic lights (height ${inset.height}, leading ${inset.leading})`,
		inset.height >= (20 as int32) && inset.height <= (60 as int32) && inset.leading >= (40 as int32) && inset.leading <= (120 as int32));
	stripMiddle = (inset.height / (2 as int32)) as int32;

	setDecorations(win, false);
	const bare = titleBarInset(win);
	setDecorations(win, true);
	const back = titleBarInset(win);
	check(`setDecorations off gives no inset (${bare.height}), on brings the overlay back (${back.height}, full-size ${tbFullSize()})`,
		bare.height === (0 as int32) && back.height === inset.height && tbFullSize() === (1 as int32));

	onPointer((e: PointerEvent): void => {
		if (armed && e.window === win.id && e.kind === PointerKind.Button && e.pressed && e.button === (1 as int32)) {
			heldAtCall = tbPrimaryHeld();
			startWindowDrag(win);
		}
	});
	setTimeout(plainDrag, 500);
	runLoop();
	return failures === 0 ? 0 : 1;
}

exit(main());
