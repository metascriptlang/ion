import { readResource } from "../src/index";
import { mkdir, removeAll, writeFile } from "std/fs";
import { dirname, join } from "std/fs/path";
import { execPath } from "std/process";

const TASKS = 8;
const READS = 200;

function wrongAnswers(task: int32, bundled: boolean): int32 {
	let wrong: int32 = 0;
	for (let i: int32 = 0; i < READS; i++) {
		const missing = (task + i) % 4 == 0;
		const read = readResource(missing ? "none.txt" : `file${task}.txt`);
		if (read.ok != (bundled && !missing)) wrong++;
		else if (read.ok && read.value.asString() !== `task ${task}`) wrong++;
	}
	return wrong;
}

test "readResource answers each of several threads with its own file or error" {
	const root = join(dirname(execPath), "resources");
	let bundled = false;
	when (linux || windows) { bundled = true; }
	if (bundled) {
		assert mkdir(root).ok;
		for (let task: int32 = 0; task < TASKS; task++) assert writeFile(join(root, `file${task}.txt`), `task ${task}`).ok;
	}
	const readers: Promise<int32>[] = [];
	for (let task: int32 = 0; task < TASKS; task++) {
		const own = task;
		const inBundle = bundled;
		readers.push(spawn(() => wrongAnswers(own, inBundle)));
	}
	const wrong = await Promise.all(readers);
	if (bundled) assert removeAll(root).ok;
	for (const count of wrong) assert count == 0;
}
