import { createWindow, defaultOptions, commit, closeWindow, runLoop, onDrop, DropEvent } from "../src/index";
import { exit } from "std/process";

when (windows) {
	@compile("./dropWindows.c");
}
@include("./dropWindows.h");

extern function dwBind(window: int32): int32;
extern function dwDropFiles(paths: cstring, x: int32, y: int32): int32;
extern function dwDropText(text: cstring, x: int32, y: int32): int32;

const FIRST = "C:\\ion drop probe\\plain.txt";
const SECOND = "C:\\ion drop probe\\with space é.txt";
const LINK = "https://example.com/a?b=1";

let failures = 0;
const seen: DropEvent[] = [];

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function main(): int32 {
	const win = createWindow("main", defaultOptions("Ion drop", 480 as int32, 300 as int32));
	if (win === null) return 1;
	commit(win);
	onDrop((e: DropEvent): void => { seen.push(e); });

	check("Ion registered a drop target on the window", dwBind(win.id) === (1 as int32));
	const filesEffect = dwDropFiles(`${FIRST}\n${SECOND}` as cstring, 100 as int32, 50 as int32);
	const textEffect = dwDropText(LINK as cstring, 200 as int32, 120 as int32);
	setTimeout((): void => {
		check(`both drops are taken as a copy (effects ${filesEffect}, ${textEffect})`, filesEffect === (1 as int32) && textEffect === (1 as int32));
		check(`onDrop runs once per drop (${seen.length})`, seen.length === 2);
		if (seen.length === 2) {
			const f = seen[0];
			check(`a file drop gives every path in order (${f.paths.join(" | ")})`, f.paths.length === 2 && f.paths[0] === FIRST && f.paths[1] === SECOND && f.text === "");
			check(`a file drop gives the point in client pixels (${f.x}, ${f.y})`, f.x === 100.0 && f.y === 50.0);
			check(`its window is the drop window (${f.window})`, f.window === win.id);
			const t = seen[1];
			check(`a link drop gives its URL as text and no path ('${t.text}', ${t.paths.length}, at ${t.x}, ${t.y})`, t.text === LINK && t.paths.length === 0 && t.x === 200.0 && t.y === 120.0);
		}
		console.log(`dropWindows: done, ${failures} failed`);
		closeWindow(win);
	}, 300);
	runLoop();
	return failures === 0 ? 0 : 1;
}

exit(main());
