import { createWindow, defaultOptions, commit, closeWindow, windowRoot, runLoop, onDrop, DropEvent } from "../src/index";
import { exit } from "std/process";

when (linux) {
	@compile("./dropLinux.c");
}
@include("./dropLinux.h");

extern function dlBind(root: Ptr<void>): void;
extern function dlHasTarget(): int32;
extern function dlDropFiles(paths: cstring, x: float64, y: float64): int32;
extern function dlDropUri(uri: cstring, x: float64, y: float64): int32;
extern function dlDropText(text: cstring, x: float64, y: float64): int32;
extern function dlScale(): float64;

const FIRST = "/tmp/ion drop probe/plain.txt";
const SECOND = "/tmp/ion drop probe/with space é.txt";
const LINK = "https://example.com/a?b=1";
const TEXT = "two\nlines";

let failures = 0;
const seen: DropEvent[] = [];

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function near(a: float64, b: float64): boolean {
	return a - b < 1.0 && b - a < 1.0;
}

function main(): int32 {
	const win = createWindow("main", defaultOptions("Ion drop", 480 as int32, 300 as int32));
	if (win === null) return 1;
	commit(win);
	dlBind(windowRoot(win));
	onDrop((e: DropEvent): void => { seen.push(e); });
	const scale = dlScale();

	check("the window root has a drop target", dlHasTarget() === (1 as int32));
	const taken = [
		dlDropFiles(`${FIRST}\n${SECOND}` as cstring, 100.0, 50.0),
		dlDropUri(LINK as cstring, 200.0, 120.0),
		dlDropText(TEXT as cstring, 10.0, 20.0),
	];
	setTimeout((): void => {
		check(`the handler takes the three drops (${taken.join(", ")})`, taken.every((t: int32): boolean => t === (1 as int32)));
		check(`onDrop runs once per drop (${seen.length})`, seen.length === 3);
		if (seen.length === 3) {
			const f = seen[0];
			check(`a file drop gives every path in order (${f.paths.join(" | ")})`, f.paths.length === 2 && f.paths[0] === FIRST && f.paths[1] === SECOND && f.text === "");
			check(`a file drop gives the point in device pixels (${f.x}, ${f.y} at scale ${scale})`, near(f.x, 100.0 * scale) && near(f.y, 50.0 * scale));
			check(`its window is the drop window (${f.window})`, f.window === win.id);
			const u = seen[1];
			check(`a link drop gives its URL as text and no path ('${u.text}', ${u.paths.length})`, u.text === LINK && u.paths.length === 0);
			const t = seen[2];
			check(`a text drop gives the text whole ('${t.text}')`, t.text === TEXT && t.paths.length === 0);
		}
		console.log(`dropLinux: done, ${failures} failed`);
		closeWindow(win);
	}, 300);
	runLoop();
	return failures === 0 ? 0 : 1;
}

exit(main());
