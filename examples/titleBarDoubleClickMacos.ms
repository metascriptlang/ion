import {
	createWindow, defaultOptions, commit, closeWindow, windowRoot, runLoop, titleBarDoubleClick,
	TitleBarOverlay, Window,
} from "../src/index";
import { exit } from "std/process";

when (macos) {
	@compile("./titleBarDoubleClickMacos.m", "-fobjc-arc");
}
@include("./titleBarDoubleClickMacos.h");

extern function dcBind(root: Ptr<void>): void;
extern function dcSetAction(action: cstring): void;
extern function dcZoomed(): int32;
extern function dcMinimized(): int32;
extern function dcRestore(): void;
extern function dcFillsScreen(): int32;
extern function dcHasFill(): int32;

const SETTLE_MS = 900;
let failures = 0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function state(): string {
	return `zoomed ${dcZoomed()}, minimized ${dcMinimized()}, fills ${dcFillsScreen()}`;
}

function doubleClick(win: Window, action: string, then: () => void): void {
	dcSetAction(action as cstring);
	titleBarDoubleClick(win);
	setTimeout(then, SETTLE_MS);
}

function main(): int32 {
	const base = defaultOptions("Ion title bar double-click", 480 as int32, 300 as int32);
	const win = createWindow("main", { ...base, titleBar: TitleBarOverlay });
	if (win === null) return 1;
	commit(win);
	dcBind(windowRoot(win));
	check(`the window starts at its own size (${state()})`, dcZoomed() === (0 as int32) && dcMinimized() === (0 as int32));

	doubleClick(win, "", (): void => {
		check(`unset setting: titleBarDoubleClick zooms (${state()})`, dcZoomed() === (1 as int32));
		doubleClick(win, "", (): void => {
			check(`unset setting: a second titleBarDoubleClick zooms back (${state()})`, dcZoomed() === (0 as int32));
			doubleClick(win, "Maximize", (): void => {
				check(`Maximize zooms (${state()})`, dcZoomed() === (1 as int32));
				doubleClick(win, "Maximize", (): void => {
					check(`Maximize zooms back (${state()})`, dcZoomed() === (0 as int32));
					doubleClick(win, "None", (): void => {
						check(`None leaves the window (${state()})`, dcZoomed() === (0 as int32) && dcMinimized() === (0 as int32));
						doubleClick(win, "Minimize", (): void => {
							check(`Minimize minimizes (${state()})`, dcMinimized() === (1 as int32));
							dcRestore();
							setTimeout((): void => {
								doubleClick(win, "Fill", (): void => {
									if (dcHasFill() === (0 as int32)) {
										console.log(`SKIP Fill: this AppKit has no _zoomFill:, so it does nothing (${state()})`);
									} else {
										check(`Fill fills the screen's visible frame (${state()})`, dcFillsScreen() === (1 as int32) && dcMinimized() === (0 as int32));
									}
									dcSetAction("" as cstring);
									console.log(`titleBarDoubleClickMacos: done, ${failures} failed`);
									closeWindow(win);
								});
							}, SETTLE_MS);
						});
					});
				});
			});
		});
	});
	runLoop();
	return failures === 0 ? 0 : 1;
}

exit(main());
