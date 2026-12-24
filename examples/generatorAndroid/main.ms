@passL("-llog");

import { ionFixtureRun, ionFixtureAsset } from "./fixture.h";
import { readResource } from "../../src/window";
import { appDataDir, appIdentifier } from "../../src/paths";
import { androidLibrary } from "../../src/android";
import { readFile, writeFile } from "std/fs";
import { join } from "std/fs/path";

when (android) {
	androidLibrary("./android");
}

function resource(path: string): string {
	const read = readResource(path);
	return read.ok ? read.value.asString().trim() : read.error;
}

function wrongReads(task: int32): int32 {
	const expected: [string, string][] = [
		["assets/marker.txt", "ion asset"],
		["bundle/nested/inner.txt", "nested asset"],
		["assets/none.txt", "no asset assets/none.txt"],
	];
	let wrong: int32 = 0;
	for (let i: int32 = 0; i < 300; i++) {
		const [path, content] = expected[(task + i) % expected.length];
		if (resource(path) !== content) wrong++;
	}
	return wrong;
}

function kept(): string {
	const dir = appDataDir();
	if (!dir.ok) return dir.error;
	const file = join(dir.value, "ion-kept.txt");
	const written = writeFile(file, appIdentifier());
	const read = readFile(file);
	return written.ok && read.ok ? `${dir.value} ${read.value}` : `not writable ${dir.value}`;
}

const readers: Promise<int32>[] = [];
for (let task: int32 = 0; task < 6; task++) {
	const own = task;
	readers.push(spawn(() => wrongReads(own)));
}
const wrong = (await Promise.all(readers)).reduce((sum: int32, count: int32): int32 => sum + count, 0);

ionFixtureAsset(`marker=${resource("assets/marker.txt")} nested=${resource("bundle/nested/inner.txt")} missing=${resource("assets/none.txt")} threads=${wrong} wrong data=${kept()}`);
ionFixtureRun(0);
