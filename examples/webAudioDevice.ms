// AudioContext on the real output, 60 dB down: its clock keeps time, a shot is told of its end, a streamed
// file loops and ends, the device closes after 30 s of silence while the clock goes on, and the next shot
// opens it again. Takes about a minute. Run: msc build examples/webAudioDevice.ms, then the binary. Only
// Windows can hear what was played; Linux asks pactl, and PULSE_SINK picks another output.

import { AudioContext, AudioBuffer, AudioElement } from "../src/webAudio";
import { wavFile } from "./wavFile";
import { exit } from "std/process";

@compile("./soundIdle.c");
@include("./soundIdle.h");
when (windows) {
	@passL("-lole32");
}

extern function siOutputRunning(): int32;
extern function siHeardStart(): int32;
extern function siHeardMs(): float64;
extern function siHeardStop(): void;

const TONE: number = 0.75;
let failures = 0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

async function until(ms: number, done: () => boolean): Promise<number> {
	const from = performance.now();
	while (performance.now() - from < ms) {
		if (done()) return performance.now() - from;
		await sleepAsync(10);
	}
	return -1;
}

const audio = new AudioContext();
const states: string[] = [];
audio.onstatechange = (): void => { states.push(audio.state); };
const quiet = audio.createGain();
quiet.gain.value = 0.001;
quiet.connect(audio.destination);

function tone(): AudioBuffer {
	const buffer = audio.createBuffer(1, Math.round(TONE * audio.sampleRate) as int32, audio.sampleRate);
	const data = buffer.getChannelData(0);
	for (let i = 0; i < data.length; i++) data[i] = Math.sin(i * 2 * Math.PI * 440 / audio.sampleRate) as float32;
	return buffer;
}
const sound = tone();

async function listen(): Promise<void> {
	when (windows) {
		check("the loopback listens", siHeardStart() === 0);
		await sleepAsync(200);
	}
}

async function shot(what: string, within: number): Promise<void> {
	const source = audio.createBufferSource();
	let ended = false;
	source.buffer = sound;
	source.connect(quiet);
	source.onended = (): void => { ended = true; };
	await listen();
	source.start();
	const took = await until(5000, (): boolean => ended);
	check(`${what} is told of its end after ${took.toFixed(0)} ms`, took >= TONE * 1000 - 30 && took < TONE * 1000 + within);
	when (windows) {
		await sleepAsync(300);
		const heard = siHeardMs();
		siHeardStop();
		check(`${what} is heard whole: ${heard.toFixed(0)} of ${TONE * 1000} ms`, Math.abs(heard - TONE * 1000) < 20);
	}
}

// Three rounds of a tone decoded while it plays, then its end.
async function stream(): Promise<void> {
	const rate: int32 = 44100;
	const frames = (rate * TONE) as int32;
	const music = new AudioElement(wavFile(frames, rate, (i): number => 32000 * Math.sin(i * 2 * Math.PI * 440 / rate)));
	audio.createMediaElementSource(music).connect(quiet);
	let ended = false;
	music.loop = true;
	music.onended = (): void => { ended = true; };
	await listen();
	await music.play();
	await sleepAsync(TONE * 2500);
	check(`a streamed loop goes on, at ${music.currentTime.toFixed(2)} of its third round`, !ended && !music.paused);
	music.loop = false;
	const took = await until(5000, (): boolean => ended);
	check(`and is told of its end after ${took.toFixed(0)} ms more`, took >= 0 && music.paused);
	when (windows) {
		await sleepAsync(300);
		const heard = siHeardMs();
		siHeardStop();
		check(`three rounds are heard with no gap: ${heard.toFixed(0)} of ${TONE * 3000} ms`, Math.abs(heard - TONE * 3000) < 20);
	}
}

async function clock(what: string, ms: number): Promise<void> {
	const from = audio.currentTime;
	const wall = performance.now();
	await sleepAsync(ms);
	const passed = (audio.currentTime - from) * 1000;
	const real = performance.now() - wall;
	check(`the clock keeps time ${what}: ${passed.toFixed(0)} ms in ${real.toFixed(0)}`, Math.abs(passed - real) < 60);
}

check(`a new context is ${audio.state} at ${audio.sampleRate} Hz`, audio.state === "running");
const opened = await until(5000, (): boolean => siOutputRunning() === 1);
check(`the device opens (${opened.toFixed(0)} ms)`, opened >= 0);
await sleepAsync(200);
await shot("a shot", 200);
await stream();
await clock("while it plays", 2000);
const closed = await until(45000, (): boolean => siOutputRunning() === 0);
check(`the device closes in silence after ${(closed / 1000).toFixed(1)} s`, closed > 25000 && closed < 42000);
await clock("with no device", 2000);
await shot("a shot after silence", 2500);
await audio.suspend();
await sleepAsync(50);
const stopped = audio.currentTime;
await sleepAsync(300);
check(`a suspended context stands still (${audio.state})`, audio.state === "suspended" && audio.currentTime === stopped);
await audio.resume();
await shot("a shot after resume", 2500);
await audio.close();
check(`the states told: ${states.join(", ")}`, states.join(" ") === "suspended running closed");
const gone = await until(9000, (): boolean => siOutputRunning() === 0);
check(`a closed context lets the device go after ${(gone / 1000).toFixed(1)} s`, gone >= 0);
console.log(failures === 0 ? "webAudioDevice: all PASS" : `webAudioDevice: ${failures} failed`);
exit(failures === 0 ? 0 : 1);
