// A running AudioContext, silent: a shot is told of its end, and a file decoded while it plays starts, loops,
// seeks, stops and ends as a page's own <audio> does. The same program runs here and in a page:
// msc run examples/webAudioLive.ms, or python3 examples/webAudioScenes.py live [emcc]. Takes about 9 s.

import { AudioContext, AudioElement, AudioBuffer } from "../src/webAudio";
import { wavFile } from "./wavFile";

const RATE: int32 = 44100;
const LENGTH: number = 1;

let failures = 0;
function check(name: string, ok: boolean): void {
	console.log(`${ok ? "PASS" : "FAIL"} ${name}`);
	if (!ok) failures += 1;
}
function near(a: number, b: number, within: number): boolean { return Math.abs(a - b) < within; }

async function refusal(run: () => Promise<void>): Promise<string> {
	try { await run(); } catch (e) { return e.message; }
	return "";
}

function tone(): ArrayBuffer { return wavFile(RATE, RATE, (i): number => 8000 * Math.sin(2 * Math.PI * 441 * i / RATE)); }

const audio = new AudioContext();
const silent = audio.createGain();
silent.gain.value = 0;
silent.connect(audio.destination);
for (let i = 0; i < 1000 && audio.currentTime === 0; i++) await sleepAsync(10);
check(`the context runs (${audio.state})`, audio.state === "running" && audio.currentTime > 0);

async function shot(): Promise<void> {
	const sound: AudioBuffer = await audio.decodeAudioData(tone());
	const source = audio.createBufferSource();
	let told: number = -1;
	const from = performance.now();
	source.buffer = sound;
	source.connect(silent);
	source.onended = (): void => { told = performance.now() - from; };
	source.start();
	await sleepAsync(1600);
	check(`a shot is told of its end after ${told.toFixed(0)} ms`, told > 950 && told < 1500);
}

function track(): AudioElement {
	const music = new AudioElement(tone());
	audio.createMediaElementSource(music).connect(silent);
	return music;
}

async function toItsEnd(): Promise<void> {
	const music = track();
	let ends = 0;
	music.onended = (): void => { ends += 1; };
	check("a new element is paused, its length not known", music.paused && Number.isNaN(music.duration) && music.currentTime === 0);
	const from = performance.now();
	await music.play();
	check(`its length is ${music.duration}`, near(music.duration, LENGTH, 0.0001) && !music.paused);
	await sleepAsync(500);
	const passed = (performance.now() - from) / 1000;
	check(`${passed.toFixed(2)} s on it is at ${music.currentTime.toFixed(2)}`, music.currentTime > 0.1 && music.currentTime < passed + 0.05);
	await sleepAsync(1100);
	check(`it ends once, at ${music.currentTime}`, ends === 1 && music.paused && near(music.currentTime, LENGTH, 0.0001));
	await music.play();
	await sleepAsync(200);
	check(`played again it starts over, at ${music.currentTime.toFixed(2)}`, music.currentTime < 0.9 && !music.paused);
	await sleepAsync(1100);
	check(`and is told of its end again (${ends})`, ends === 2);
}

async function looping(): Promise<void> {
	const music = track();
	let ends = 0;
	music.loop = true;
	music.onended = (): void => { ends += 1; };
	await music.play();
	await sleepAsync(2500);
	check(`a loop goes on, at ${music.currentTime.toFixed(2)} of its third round`, ends === 0 && !music.paused && music.currentTime <= LENGTH);
	music.loop = false;
	await sleepAsync(1300);
	check(`and ends once it no longer loops, at ${music.currentTime}`, ends === 1 && music.paused);
}

async function moved(): Promise<void> {
	const music = track();
	await music.play();
	await sleepAsync(200);
	music.pause();
	const at = music.currentTime;
	await sleepAsync(200);
	check(`paused it stands still at ${at.toFixed(2)}`, music.paused && near(music.currentTime, at, 0.02));
	music.currentTime = 0.6;
	const sought = music.currentTime;
	await sleepAsync(200);
	check(`sought while paused it stands at ${music.currentTime}`, near(sought, 0.6, 0.001) && near(music.currentTime, 0.6, 0.001));
	await music.play();
	await sleepAsync(150);
	check(`and goes on from there, at ${music.currentTime.toFixed(2)}`, music.currentTime > 0.6 && music.currentTime < 0.95);
	let ends = 0;
	music.onended = (): void => { ends += 1; };
	music.currentTime = 99;
	check(`a time past the end is the end, ${music.currentTime}`, near(music.currentTime, LENGTH, 0.0001));
	await sleepAsync(400);
	check(`where it ends (${ends})`, ends === 1 && music.paused);
}

async function refused(): Promise<void> {
	const alone = new AudioElement(tone());
	check("an element with no source is refused", (await refusal((): Promise<void> => alone.play())).includes("createMediaElementSource"));
	const music = track();
	let twice = "";
	try { audio.createMediaElementSource(music); } catch (e) { twice = e.message; }
	check("and so is a second source", twice.includes("already"));
	const played = refusal((): Promise<void> => music.play());
	music.pause();
	const paused = await played;
	check(`a pause right after refuses the play: ${paused}`, paused.includes("pause()") && music.paused && music.error === null);
	const broken = new AudioElement(new Uint8Array(4000).buffer);
	audio.createMediaElementSource(broken).connect(silent);
	const why = await refusal((): Promise<void> => broken.play());
	const error = broken.error;
	check(`bytes that are no sound: ${why}`, why !== "" && error !== null && error.message !== "");
	music.close();
	check("a closed one says so", music.paused && (await refusal((): Promise<void> => music.play())).includes("closed"));
}

await Promise.all([shot(), toItsEnd(), looping(), moved(), refused()]);
console.log(failures === 0 ? "webAudioLive: all PASS" : `webAudioLive: ${failures} failed`);
await audio.close();
console.log("end");
