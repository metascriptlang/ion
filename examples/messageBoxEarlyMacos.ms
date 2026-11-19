import {
	createWindow, defaultOptions, closeWindow, listen, runLoop, messageBox, MessageStyle, Window,
} from "../src/index";
import { exit } from "std/process";

when (macos) {
	@compile("./messageBoxEarlyMacos.m", "-fobjc-arc");
}
@include("./messageBoxEarlyMacos.h");

extern function emAnswerAfter(ms: int32): void;
extern function emSeen(): cstring;
extern function emPostActive(): void;

let failures = 0;
let actives = 0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function open(label: string): Window {
	const created = createWindow(label, defaultOptions(`Ion early ${label}`, 320 as int32, 200 as int32));
	if (created === null) throw new Error("no window");
	return created;
}

function answeredAlert(when: string): void {
	emAnswerAfter(1000 as int32);
	const pressed = messageBox("Ion early alert", `Shown ${when}`, [], MessageStyle.Critical);
	const seen = emSeen() as string;
	check(`messageBox ${when} shows the alert and returns OK's index 0 (${pressed.ok ? pressed.value : pressed.error}, seen '${seen}')`,
		pressed.ok && pressed.value === (0 as int32) && seen === "OK");
}

async function main(): Promise<int32> {
	answeredAlert("before the first window");
	await new Promise<void>((resolve: () => void): void => { setTimeout(resolve, 50); });
	answeredAlert("after an await, before the first window");

	const a = open("a");
	const b = open("b");
	listen((name: string, payload: string): void => {
		if (name === "app.active") actives += 1;
	});
	emPostActive();
	setTimeout((): void => {
		check(`one activation delivers one app.active with two windows open (${actives})`, actives === 1);
		console.log(`messageBoxEarlyMacos: done, ${failures} failed`);
		closeWindow(a);
		closeWindow(b);
	}, 300);
	runLoop();
	return failures === 0 ? 0 : 1;
}

exit(await main());
