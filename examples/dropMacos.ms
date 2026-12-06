import { createWindow, defaultOptions, commit, closeWindow, windowRoot, runLoop, onDrop, DropEvent, Window } from "../src/index";
import { writeFile, removeAll, ensureDir } from "std/fs";
import { exit } from "std/process";

when (macos) {
	@compile("./dropMacos.m", "-fobjc-arc");
}
@include("./dropMacos.h");

extern function dpBind(root: Ptr<void>): void;
extern function dpAcceptsFiles(): int32;
extern function dpDropFiles(paths: cstring, x: float64, yFromTop: float64): int32;
extern function dpDropText(text: cstring, x: float64, yFromTop: float64): int32;
extern function dpScale(): float64;

const DIR = "/tmp/ion drop probe";
const FIRST = `${DIR}/plain.txt`;
const SECOND = `${DIR}/with space é.txt`;
const SECOND_DECOMPOSED = `${DIR}/with space e\u0301.txt`;
const LINK = "https://example.com/a?b=1";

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
	ensureDir(DIR);
	writeFile(FIRST, "a");
	writeFile(SECOND, "b");
	const win = createWindow("main", defaultOptions("Ion drop", 480 as int32, 300 as int32));
	if (win === null) return 1;
	commit(win);
	dpBind(windowRoot(win));
	onDrop((e: DropEvent): void => { seen.push(e); });
	const scale = dpScale();

	check("SDL posts file and text drops, so its window takes dragged files and text", dpAcceptsFiles() === (1 as int32));
	const filesTaken = dpDropFiles(`${FIRST}\n${SECOND}` as cstring, 100.0, 50.0);
	const textTaken = dpDropText(LINK as cstring, 200.0, 120.0);
	setTimeout((): void => {
		check(`performDragOperation: takes both drops (files ${filesTaken}, text ${textTaken})`, filesTaken === (1 as int32) && textTaken === (1 as int32));
		check(`onDrop runs once per drop (${seen.length})`, seen.length === 2);
		if (seen.length === 2) {
			const f = seen[0];
			check(`a file drop gives every path in order, as the file system spells it (${f.paths.join(" | ")}; ${f.paths.length === 2 ? f.paths[1].length : 0} code units, ${SECOND.length} composed)`,
				f.paths.length === 2 && f.paths[0] === FIRST && (f.paths[1] === SECOND || f.paths[1] === SECOND_DECOMPOSED));
			if (f.paths.length === 2) console.log(`INFO the second path arrives ${f.paths[1] === SECOND_DECOMPOSED ? "decomposed (NFD)" : "as written"}`);
			check(`a file drop carries no text ('${f.text}')`, f.text === "");
			check(`a file drop gives the point in device pixels (${f.x}, ${f.y} at scale ${scale})`, near(f.x, 100.0 * scale) && near(f.y, 50.0 * scale));
			check(`its window is the drop window (${f.window})`, f.window === win.id);
			const t = seen[1];
			check(`a link drop gives its URL as text and no path ('${t.text}', ${t.paths.length})`, t.text === LINK && t.paths.length === 0);
			check(`a link drop gives its point (${t.x}, ${t.y})`, near(t.x, 200.0 * scale) && near(t.y, 120.0 * scale));
		}
		removeAll(DIR);
		console.log(`dropMacos: done, ${failures} failed`);
		closeWindow(win);
	}, 300);
	runLoop();
	return failures === 0 ? 0 : 1;
}

exit(main());
