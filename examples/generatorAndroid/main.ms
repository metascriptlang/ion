@passL("-llog");

import { ionFixtureRun, ionFixtureAsset } from "./fixture.h";
import { readResource } from "../../src/window";
import { androidLibrary } from "../../src/android";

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

const readers: Promise<int32>[] = [];
for (let task: int32 = 0; task < 6; task++) {
	const own = task;
	readers.push(spawn(() => wrongReads(own)));
}
const wrong = (await Promise.all(readers)).reduce((sum: int32, count: int32): int32 => sum + count, 0);

ionFixtureAsset(`marker=${resource("assets/marker.txt")} nested=${resource("bundle/nested/inner.txt")} missing=${resource("assets/none.txt")} threads=${wrong} wrong`);
ionFixtureRun(0);
