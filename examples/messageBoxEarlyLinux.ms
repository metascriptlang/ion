import { messageBox, MessageStyle } from "../src/index";
import { exit } from "std/process";

when (linux) {
	@compile("./messageBoxEarlyLinux.c");
}
@include("./messageBoxEarlyLinux.h");

extern function elAnswerAfter(ms: int32): void;
extern function elSeen(): cstring;

elAnswerAfter(1000 as int32);
const pressed = messageBox("Ion early alert", "Shown before any window", [], MessageStyle.Critical);
const seen = elSeen() as string;
const ok = pressed.ok && pressed.value === (0 as int32) && seen === "OK";
console.log(`${ok ? "PASS" : "FAIL"} messageBox before the first window shows the alert and returns OK's index 0 (${pressed.ok ? pressed.value : pressed.error}, seen '${seen}')`);
exit(ok ? 0 : 1);
