import { setBadgeCount, createWindow, defaultOptions, closeWindow, runLoop } from "../src/index";
import { exit } from "std/process";

@include("./badgeMacos.h");
when (macos) {
	@compile("./badgeMacos.m", "-fobjc-arc");
}

extern function bmLabel(): cstring;

let failures = 0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

const early = setBadgeCount(3 as int32);
check(`setBadgeCount(3) before the first window shows '3' on the Dock tile (${early}, '${bmLabel() as string}')`, early && (bmLabel() as string) === "3");
const win = createWindow("main", defaultOptions("Ion badge", 320 as int32, 200 as int32));
const two = setBadgeCount(2 as int32);
check(`setBadgeCount(2) shows '2' (${two}, '${bmLabel() as string}')`, two && (bmLabel() as string) === "2");
setBadgeCount(0 as int32);
check(`setBadgeCount(0) clears it ('${bmLabel() as string}')`, (bmLabel() as string) === "");
console.log(`badgeMacos: done, ${failures} failed`);
if (win !== null) closeWindow(win);
runLoop();
exit(failures === 0 ? 0 : 1);
