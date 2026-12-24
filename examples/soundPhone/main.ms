// A phone app that plays the sounds it ships through src/audio.ms and logs what soundStatus says: nine at once,
// a looping one whose volume changes, and that one again each time the app leaves the front and comes back; a
// return counts once the app has stayed in front for a while, because an emulator may send it away again. The
// lines that begin with "web" say the same of src/webAudio.ms.
// examples/soundPhone/runIos.sh and runAndroid.sh drive it and read the lines.

import { loadSound, playSound, stopSound, seekSound, setSoundLooping, setSoundVolume, soundStatus, SoundStatus } from "../../src/audio";
import { startWebAudio, leaveWebAudio, webAudioState, webAudioHeld, webAudioPlaysOn, webAudioPastSeam } from "./webAudioPhone";

@include("./host.h");
when (ios) {
	@compile("./host.m", "-fobjc-arc");
	@passL("-framework UIKit");
	@passL("-framework AVFoundation");
	@passL("-framework QuartzCore");
} else {
	@compile("./host.c");
	@passL("-llog");
	@passL("-landroid");
}

extern function shRun(tick: CFunction<() => void>, front: CFunction<(inFront: int32) => void>): void;
extern function shLog(line: cstring): void;
extern function shSession(): cstring;
extern function shInterrupt(began: int32): void;
extern function msRunOnce(timeoutMs: int32): boolean;

const QUIET = 0.001;
const taps: int32[] = [];
let tapsEnded = 0;
let playedAt: number = 0;
let heard1 = false;
let replayed = false;
let music: int32 = -1;
let musicFrom: number = 0;
let looped = false;
let leftAt: number = 0;
let leftMs: number = 0;
let backAt: number = 0;
let interruptAt: number = 0;
let interruptions = 0;
let returns = 0;
let confirmed = 0;

function load(path: string): int32 {
	const loaded = loadSound(path);
	if (!loaded.ok) {
		shLog(`refused ${loaded.error}`);
		return -1;
	}
	setSoundVolume(loaded.value, QUIET);
	const status = soundStatus(loaded.value);
	if (taps.length === 0 || path.endsWith(".mp3")) shLog(`loaded ${path} ${status.ok ? Math.round(status.value.durationMs / 100) / 10 : -1} s`);
	return loaded.value;
}

function status(id: int32): SoundStatus | null {
	const read = soundStatus(id);
	if (read.ok) return read.value;
	shLog(`error ${read.error}`);
	return null;
}

function position(): number {
	const now = status(music);
	return now === null ? -1 : now.positionMs;
}

async function startWeb(): Promise<void> {
	try { await startWebAudio((line: string): void => { shLog(line); }); } catch (e) { shLog(`web error ${e.message}`); }
}

function start(): void {
	load("assets/audio/missing.mp3");
	for (let i = 0; i < 9; i++) taps.push(load("assets/audio/tap.ogg"));
	for (const tap of taps) playSound(tap);
	playedAt = performance.now();
	music = load("assets/audio/music.mp3");
	startWeb();
}

function tick(): void {
	msRunOnce(0);
	const now = performance.now();
	if (music < 0) {
		start();
		return;
	}
	if (!heard1) {
		const first = status(taps[0]);
		if (first === null || first.positionMs === 0) return;
		heard1 = true;
		shLog(`first heard after ${Math.round(now - playedAt)} ms, session ${shSession() as string}`);
	}
	if (tapsEnded < taps.length) {
		for (const tap of taps) {
			const heard = status(tap);
			if (heard !== null && heard.finished) tapsEnded += 1;
		}
		if (tapsEnded === taps.length) {
			shLog(`ended ${tapsEnded} at once`);
			playSound(taps[0]);
			playedAt = now;
		}
		return;
	}
	if (!replayed) {
		const again = status(taps[0]);
		if (again === null || again.positionMs === 0 || again.positionMs > 900) return;
		replayed = true;
		shLog(`heard again after ${Math.round(now - playedAt)} ms`);
		setSoundLooping(music, true);
		seekSound(music, 11000);
		playSound(music);
		musicFrom = now;
	}
	if (!looped && now - musicFrom > 2600) {
		looped = true;
		setSoundVolume(music, QUIET * 2);
		const heard = status(music);
		if (heard !== null) shLog(`looping playing=${heard.playing} past the seam=${heard.positionMs < 6000} volume=${heard.volume.toFixed(3)}`);
		shLog(`web ${webAudioState()} past the seam=${webAudioPastSeam()}`);
		leaveWebAudio();
		when (ios) {
			leftMs = position();
			shInterrupt(1);
			interruptAt = now;
		} else {
			shLog("ready");
		}
	}
	if (interruptAt > 0 && now - interruptAt > 1500) {
		interruptAt = 0;
		interruptions += 1;
		shLog(`interrupted held=${Math.abs(position() - leftMs) < 200}`);
		shLog(`web ${webAudioState()} held=${webAudioHeld()}`);
		leftMs = position();
		shInterrupt(0);
		backAt = now;
	}
	if (backAt > 0 && now - backAt > 1500) {
		backAt = 0;
		const heard = status(music);
		const playsOn = heard !== null && heard.playing && Math.abs(heard.positionMs - leftMs) > 200;
		if (returns === 0) {
			shLog(`interruption over plays on=${playsOn}`);
			shLog(`web ${webAudioState()} after it, plays on=${webAudioPlaysOn()}`);
			shLog("ready");
			return;
		}
		confirmed += 1;
		shLog(`web back ${confirmed} plays on=${webAudioPlaysOn()}`);
		shLog(`back ${confirmed} plays on=${playsOn}`);
		if (confirmed === 2) {
			stopSound(music);
			const stopped = status(music);
			if (stopped !== null) shLog(`stopped playing=${stopped.playing} at ${stopped.positionMs}`);
			shLog("end");
		}
	}
}

function front(inFront: int32): void {
	if (!looped) return;
	const now = performance.now();
	if (inFront === 0) {
		backAt = 0;
		leftAt = now;
		leftMs = position();
		leaveWebAudio();
		return;
	}
	if (leftAt === 0) return;
	returns += 1;
	const moved = Math.abs(position() - leftMs);
	shLog(`return ${returns} after ${Math.round((now - leftAt) / 1000)} s held=${moved < 200} (${Math.round(moved)} ms)`);
	shLog(`web return ${returns} held=${webAudioHeld()}`);
	leftMs = position();
	leaveWebAudio();
	backAt = now;
}

shRun(tick, front);
