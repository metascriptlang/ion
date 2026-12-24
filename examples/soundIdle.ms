// The output device runs only while a sound plays and closes a few seconds after the last one; the next
// playSound opens it again and is heard whole. The system is asked about this process's own output, and the
// tone plays 60 dB down. Takes half a minute. Run: msc build examples/soundIdle.ms, then the binary.
// Linux asks pactl; set PULSE_SINK to pick another output. Only Windows can hear what was played.

import { loadSound, playSound, pauseSound, unloadSound, setSoundLooping, setSoundVolume, soundStatus } from "../src/audio";
import { exit } from "std/process";
import { ensureDir } from "std/fs";

@compile("./soundIdle.c");
@include("./soundIdle.h");
when (windows) {
	@passL("-lole32");
}

extern function siWriteTone(path: cstring, ms: int32): int32;
extern function siOutputRunning(): int32;
extern function siHeardStart(): int32;
extern function siHeardMs(): float64;

const TONE_MS = 750;
const CLOSED_WITHIN_MS = 8000;
let failures = 0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

async function closedAfter(): Promise<number> {
	const from = performance.now();
	while (performance.now() - from < CLOSED_WITHIN_MS) {
		if (siOutputRunning() === 0) return performance.now() - from;
		await sleepAsync(100);
	}
	return -1;
}

function play(id: int32, what: string): void {
	const from = performance.now();
	const played = playSound(id);
	const took = performance.now() - from;
	check(`playSound ${what} returns within a frame (${took.toFixed(2)} ms${played.ok ? "" : ", " + played.error})`, played.ok && took < 16);
}

async function untilHeard(id: int32): Promise<number> {
	const from = performance.now();
	while (performance.now() - from < 3000) {
		const status = soundStatus(id);
		if (status.ok && status.value.positionMs > 0) return performance.now() - from;
		await sleepAsync(1);
	}
	return -1;
}

async function untilFinished(id: int32): Promise<number> {
	const from = performance.now();
	while (performance.now() - from < 3000) {
		const status = soundStatus(id);
		if (status.ok && status.value.finished) return performance.now() - from;
		await sleepAsync(5);
	}
	return -1;
}

async function main(): Promise<void> {
	ensureDir("out");
	check("the tone is written", siWriteTone("out/soundIdle.wav", TONE_MS as int32) === 0);
	const loadFrom = performance.now();
	const loaded = loadSound("out/soundIdle.wav");
	console.log(`INFO the first loadSound took ${(performance.now() - loadFrom).toFixed(1)} ms`);
	if (!loaded.ok) {
		check(`loadSound (${loaded.error})`, false);
		return;
	}
	const id = loaded.value;
	setSoundVolume(id, 0.001);
	await sleepAsync(500);
	check(`loadSound alone opens no output (${siOutputRunning()})`, siOutputRunning() === 0);

	play(id, "from a closed device");
	const opened = await untilHeard(id);
	console.log(`INFO the device took the sound's first samples after ${Math.round(opened)} ms`);
	const lasted = await untilFinished(id);
	check(`the sound lasts its length (${Math.round(lasted)} of ${TONE_MS} ms)`, opened >= 0 && lasted >= TONE_MS - 60);
	check("the output runs when the sound has just ended", siOutputRunning() === 1);
	play(id, "with the device open");
	await untilFinished(id);
	const afterEnd = await closedAfter();
	check(`the output closes after the last sound ends (${Math.round(afterEnd)} ms)`, afterEnd > 3000);

	setSoundLooping(id, true);
	play(id, "from a closed device, looping");
	await sleepAsync(7000);
	check("a sound that keeps playing keeps the output", siOutputRunning() === 1);
	pauseSound(id);
	const afterPause = await closedAfter();
	check(`the output closes after a pause (${Math.round(afterPause)} ms)`, afterPause > 3000);

	setSoundLooping(id, false);
	if (siHeardStart() === 0) {
		const tone = loadSound("out/soundIdle.wav");
		if (tone.ok) {
			setSoundVolume(tone.value, 0.001);
			play(tone.value, "from a closed device, listened to");
			await untilFinished(tone.value);
			await sleepAsync(500);
			check(`the system plays every millisecond of it (${siHeardMs().toFixed(1)} of ${TONE_MS})`, Math.abs(siHeardMs() - TONE_MS) < 1);
		} else check(`loadSound (${tone.error})`, false);
	} else {
		play(id, "to resume it");
		const from = performance.now();
		while (siOutputRunning() !== 1 && performance.now() - from < 3000) await sleepAsync(20);
		unloadSound(id);
		const afterUnload = await closedAfter();
		check(`the output closes after an unload (${Math.round(afterUnload)} ms)`, afterUnload > 3000);
	}
}

await main();
console.log(`soundIdle: done, ${failures} failed`);
exit((failures === 0 ? 0 : 1) as int32);
