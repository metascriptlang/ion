// The PCM output stream fed from a timer tick that writes only what audioOutputFree reports, the
// shape a web build (--os=emcc) needs: its device runs on the page's thread, so nothing may wait.
// Runs the same on desktop and in a browser; prints PASS/FAIL lines and a summary.
//
//   msc build examples/audioStreamTick.ms                   # desktop
//   msc build examples/audioStreamTick.ms --os=emcc --output=out/web/audioStreamTick.js

import { openAudioOutput, writeAudioOutput, audioOutputFree, audioOutputUnderruns, closeAudioOutput, PcmStream } from "../src/audio";

const RATE: int32 = 48000 as int32;
const CHANNELS: int32 = 2 as int32;
const BUFFER: int32 = 1024 as int32;
const RUN_MS = 2000;

let failures = 0;
let ticker: number = 0;

function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}

function finish(): void {
	console.log(`audioStreamTick: done, ${failures} failed`);
}

function silence(frames: int32): float32[] {
	const out: float32[] = [];
	for (let i = 0; i < frames * CHANNELS; i++) out.push(0.0 as float32);
	return out;
}

function verify(stream: PcmStream, written: number, elapsedMs: number, writeErrors: string): void {
	const played = (written - 4 * BUFFER) / RATE * 1000;
	check(`writes of at most audioOutputFree never failed (${writeErrors === "" ? "none" : writeErrors})`, writeErrors === "");
	check(`the device consumed ~${Math.round(played)} ms of ${Math.round(elapsedMs)} ms`, played >= elapsedMs * 0.8 && played <= elapsedMs * 1.1);
	const underruns = audioOutputUnderruns(stream);
	console.log(`INFO underruns ${underruns.ok ? underruns.value : underruns.error}`);
	when (emcc) {
		const free = audioOutputFree(stream);
		const room: int32 = free.ok ? free.value : (0 as int32);
		const over = writeAudioOutput(stream, silence((room + 4 * BUFFER) as int32));
		check(`a write past audioOutputFree is refused, not waited on (${over.ok ? "ok" : over.error})`, !over.ok && over.error.includes("audioOutputFree"));
	}
	const t0 = performance.now();
	const closed = closeAudioOutput(stream);
	check(`closeAudioOutput returns (${closed.ok ? "ok" : closed.error} after ${Math.round(performance.now() - t0)} ms)`, closed.ok);
	finish();
}

function main(): void {
	const opened = openAudioOutput(RATE, CHANNELS, BUFFER);
	if (!opened.ok) {
		check(`openAudioOutput (${opened.error})`, false);
		finish();
		return;
	}
	const stream = opened.value;
	const free0 = audioOutputFree(stream);
	console.log(`INFO opened, ${free0.ok ? free0.value : free0.error} frames free`);
	let written = 0;
	let writeErrors = "";
	const started = performance.now();
	ticker = setInterval((): void => {
		const free = audioOutputFree(stream);
		if (!free.ok) writeErrors = free.error;
		else if (free.value > 0) {
			const wrote = writeAudioOutput(stream, silence(free.value));
			if (wrote.ok) written += free.value;
			else writeErrors = wrote.error;
		}
		const elapsed = performance.now() - started;
		if (elapsed >= RUN_MS) {
			clearInterval(ticker);
			verify(stream, written, elapsed, writeErrors);
		}
	}, 10);
}

main();
