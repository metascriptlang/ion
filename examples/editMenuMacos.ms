// macOS Edit menu check, on Ion's default bar and on an app's own: the content hears the chords of
// the Edit items through onKey whether they are greyed or not, setEditCommands decides which are
// greyed, a click on one that is not reaches onEditCommand, a focused webview copies by key and by
// click, and an app item with Cmd+C as its key keeps it from either. The page cancels its copy
// event, so the machine's clipboard is not written.
// Run: msc build examples/editMenuMacos.ms && out/debug/editMenuMacos

import {
	createWindow, closeWindow, defaultOptions, windowRoot, commit, focusContent, createWebview, webviewNode, setWebviewBounds, focusWebview, evalJs,
	listen, runLoop, onKey, onEditCommand, keyName, setAppMenu, setEditCommands,
	KeyAction, KeyMod, MenuItem, MenuRole, ModCmd, Webview, Window,
} from "../src/index";
import { contentAttach } from "./content/content";
import { exit } from "std/process";

when (macos) {
	@compile("./inputProbeMacos.m", "-fobjc-arc");
	@passL("-framework WebKit");
}
@include("./inputProbeMacos.h");

extern function ipActivate(root: Ptr<void>): void;
extern function ipAppActive(root: Ptr<void>): int32;
extern function ipDeviceKey(root: Ptr<void>, keyCode: int32, mods: int32): void;
extern function ipMenuEnabled(menu: cstring, title: cstring): int32;
extern function ipMenuClick(menu: cstring, title: cstring): void;
extern function ipWebviewIsFirstResponder(root: Ptr<void>): int32;

const STEP_MS = 250;
const WEB_COPY_MS = 1200;
const SHIFT: int32 = 1 as int32;
const CMD: int32 = 8 as int32;
const PAGE = "data:text/html,<body><input id=box value=hello><script>"
	+ "addEventListener('copy',e=>{e.preventDefault();window.__ion__.post('page.copy',String(getSelection()))})</script></body>";

let failures = 0;
let keys = "";
let commands = "";
let messages = "";
let posted = 0.0;
let heardMs = 0.0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function editItems(): string {
	let shown = "";
	for (const title of ["Undo", "Redo", "Cut", "Copy", "Paste", "Select All"]) {
		shown += ipMenuEnabled("Edit", title) === (1 as int32) ? `${title};` : "";
	}
	return shown;
}

function chords(root: Ptr<void>): void {
	posted = performance.now();
	for (const code of [0x00, 0x08, 0x07, 0x09, 0x06]) ipDeviceKey(root, code as int32, CMD);
	ipDeviceKey(root, 0x06 as int32, CMD | SHIFT);
	ipDeviceKey(root, 0x10 as int32, CMD);
}

const ALL_CHORDS = "KeyA KeyC KeyX KeyV KeyZ shift+KeyZ KeyY ";

function step(win: Window, web: Webview, root: Ptr<void>, i: int32): void {
	keys = "";
	commands = "";
	messages = "";
	const after = (ms: number, verify: () => void): void => {
		setTimeout((): void => {
			verify();
			step(win, web, root, (i + 1) as int32);
		}, ms);
	};
	const next = (verify: () => void): void => after(STEP_MS, verify);
	match (i) {
		0 => {
			ipActivate(root);
			focusContent(win);
			next((): void => check("the app is frontmost and its window key", ipAppActive(root) === (1 as int32)));
		},
		1 => {
			check(`every Edit item is greyed before setEditCommands (${editItems()})`, editItems() === "");
			chords(root);
			next((): void => {
				check(`the content hears the chords of greyed items (${keys}in ${heardMs.toFixed(0)} ms)`, keys === ALL_CHORDS);
				check(`and no command (${commands})`, commands === "");
				check(`they are greyed again after their keys (${editItems()})`, editItems() === "");
			});
		},
		2 => {
			setEditCommands(win, [MenuRole.Copy, MenuRole.SelectAll]);
			check(`setEditCommands names the enabled items (${editItems()})`, editItems() === "Copy;Select All;");
			chords(root);
			next((): void => {
				check(`the content hears the same chords (${keys})`, keys === ALL_CHORDS);
				check(`and no command (${commands})`, commands === "");
			});
		},
		3 => {
			ipMenuClick("Edit", "Copy");
			ipMenuClick("Edit", "Paste");
			ipMenuClick("Edit", "Select All");
			next((): void => {
				check(`clicks reach the content, the greyed Paste does not (${commands})`, commands === "Copy;SelectAll;");
				check(`and no key (${keys})`, keys === "");
			});
		},
		4 => {
			setEditCommands(win, []);
			check(`an empty list greys them again (${editItems()})`, editItems() === "");
			focusWebview(web);
			evalJs(web, "box.focus();box.select()");
			next((): void => check("the webview has the keyboard", ipWebviewIsFirstResponder(root) === (1 as int32)));
		},
		5 => {
			ipDeviceKey(root, 0x08 as int32, CMD);
			after(WEB_COPY_MS, (): void => {
				check(`Cmd+C copies in the page (${messages})`, messages.startsWith("page.copy;"));
				check(`and the content hears nothing (${keys}${commands})`, keys === "" && commands === "");
			});
		},
		6 => {
			ipMenuClick("Edit", "Copy");
			after(WEB_COPY_MS, (): void => check(`a click on Copy copies in the page (${messages}${commands})`, messages.startsWith("page.copy;") && commands === ""));
		},
		7 => {
			const own = setAppMenu([{ title: "Edit", items: [
				MenuItem.standard(MenuRole.Paste), MenuItem.action("own.copy", "Copy", "c", ModCmd),
			] }]);
			check("an app's own bar is declared", own.ok);
			focusContent(win);
			ipDeviceKey(root, 0x08 as int32, CMD);
			ipDeviceKey(root, 0x09 as int32, CMD);
			next((): void => {
				check(`the app item keeps Cmd+C (${messages})`, messages === "menu.click;own.copy;");
				check(`its standard Paste gives Cmd+V to the content (${keys})`, keys === "KeyV ");
			});
		},
		8 => {
			focusWebview(web);
			ipDeviceKey(root, 0x08 as int32, CMD);
			after(WEB_COPY_MS, (): void => {
				check(`the app item hears Cmd+C from the webview too (${messages})`, messages.includes("menu.click;own.copy;"));
			});
		},
		_ => closeWindow(win),
	};
}

const created = createWindow("main", defaultOptions("Ion Edit menu", 480 as int32, 240 as int32));
if (created === null) throw new Error("editMenuMacos: no window");
const win = created as Window;
const view = createWebview(win, "page", PAGE);
if (view === null) throw new Error("editMenuMacos: no webview");
const web = view as Webview;
contentAttach(windowRoot(win), webviewNode(web), 1 as int32);
setWebviewBounds(web, 240 as int32, 0 as int32, 240 as int32, 240 as int32);
commit(win);
listen((name: string, payload: string): void => { messages += `${name};${payload};`; });
onKey((e): void => {
	if (e.action === KeyAction.Release || !e.mods.has(KeyMod.Super)) return;
	heardMs = performance.now() - posted;
	keys += `${e.mods.has(KeyMod.Shift) ? "shift+" : ""}${keyName(e.key)} `;
});
onEditCommand((window: int32, command: MenuRole): void => { commands += `${command.toString()};`; });
setTimeout((): void => step(win, web, windowRoot(win), 0 as int32), 800);
runLoop();
console.log(failures === 0 ? "editMenuMacos: all PASS" : `editMenuMacos: ${failures} FAIL`);
exit(failures === 0 ? 0 : 1);
