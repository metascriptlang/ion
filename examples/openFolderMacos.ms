// macOS check of openFolder: the panel chooses folders only, may create one and reads the
// caller's prompt, and Cancel returns null. The panel runs out of process (NSRemoteView), so the
// app cannot press its confirm button: with OPEN_FOLDER_PERSON=1 a person picks a folder after the
// ACTION line and the pick must return its absolute path.

import { openFolder } from "../src/index";
import { env, exit } from "std/process";

when (macos) {
	@compile("./openFolderMacos.m", "-fobjc-arc");
}
@include("./openFolderMacos.h");

extern function ofInspectAfter(ms: int32, cancel: int32): void;
extern function ofSeen(): cstring;

const PANEL = "NSOpenPanel prompt=Use files=0 dirs=1 create=1";

let failures = 0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function shown(path: string | null): string {
	return path === null ? "null" : `'${path}'`;
}

ofInspectAfter(1000 as int32, 1 as int32);
const t0 = Date.now();
const cancelled = openFolder("Use");
const ms = Date.now() - t0;
check(`the panel is '${ofSeen() as string}'`, (ofSeen() as string) === PANEL);
check(`Cancel returns null (${shown(cancelled)} after ${ms} ms)`, cancelled === null && ms >= 900 && ms < 5000);

if (env.get("OPEN_FOLDER_PERSON") === "1") {
	console.log("ACTION pick any folder and press Use");
	const picked = openFolder("Use");
	check(`a pick returns an absolute path (${shown(picked)})`, picked !== null && picked.startsWith("/"));
} else console.log("SKIP a pick needs a person: OPEN_FOLDER_PERSON=1");

console.log(`openFolderMacos: done, ${failures} failed`);
exit(failures === 0 ? 0 : 1);
