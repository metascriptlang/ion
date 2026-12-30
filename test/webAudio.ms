// The Web Audio graph with no device. That it computes what a browser does is examples/webAudioScenes.py;
// here is the core of it, with Chrome 159's numbers, and what the page's own nodes would do for us.

import { OfflineAudioContext, AudioBuffer, AudioBufferSourceNode, AudioNode, BaseAudioContext } from "../src/webAudio";
import {
	ionWebOffline, ionWebDestination, ionWebConnect, dropContext, dropNode, channelData, dropSamples, OfflineRun,
	openMedia, dropMedia, playMedia, ionWebMediaNode, ionWebMediaLoop, ionWebMediaSeek, ionWebMediaTime, ionWebMediaState,
} from "../src/webAudioNative";
import { wavFile } from "../examples/wavFile";
import { holdClock, releaseClock, nextTimerDueMs, settleClock, settleClockUntil } from "std/clock";

const RATE: number = 48000;

function level(context: BaseAudioContext, frames: int32, value: float32): AudioBuffer {
	const buffer = context.createBuffer(1, frames, RATE);
	buffer.getChannelData(0).fill(value);
	return buffer;
}

function shoot(context: BaseAudioContext, sound: AudioBuffer, into: AudioNode, when: number = 0): AudioBufferSourceNode {
	const source = context.createBufferSource();
	source.buffer = sound;
	source.connect(into);
	source.start(when);
	return source;
}

function close(a: number, b: number): boolean { return Math.abs(a - b) < 0.00001; }

function refusal(run: () => void): string {
	try { run(); } catch (e) { return e.message; }
	return "";
}

test "two shots of one sound add up and one bus fades both" {
	const context = new OfflineAudioContext(1, 9600, RATE);
	const bus = context.createGain();
	bus.connect(context.destination);
	bus.gain.setValueAtTime(1, 0).linearRampToValueAtTime(0, 0.1);
	const sound = level(context, 4800, 0.2);
	shoot(context, sound, bus);
	shoot(context, sound, bus);
	const heard = (await context.startRendering()).getChannelData(0);
	assert close(heard[0], 0.4);
	assert close(heard[2400], 0.2);
	assert heard[4800] === 0;
}

test "a sound on the left is louder there" {
	const context = new OfflineAudioContext(2, 256, RATE);
	const panner = context.createPanner();
	panner.positionX.value = -3;
	panner.positionZ.value = -1;
	panner.connect(context.destination);
	shoot(context, level(context, 256, 0.2), panner);
	const heard = await context.startRendering();
	assert close(heard.getChannelData(0)[200], 0.062429);
	assert close(heard.getChannelData(1)[200], 0.010131);
}

test "a loop has no gap at its seam" {
	const context = new OfflineAudioContext(1, 9600, RATE);
	const source = context.createBufferSource();
	source.buffer = level(context, 1000, 0.5);
	source.loop = true;
	source.connect(context.destination);
	source.start();
	const heard = (await context.startRendering()).getChannelData(0);
	let gaps = 0;
	for (let i = 0; i < heard.length; i++) if (heard[i] !== 0.5) gaps++;
	assert gaps === 0;
}

test "a fade under way is turned back from where it is" {
	const context = new OfflineAudioContext(1, 9600, RATE);
	const bus = context.createGain();
	bus.connect(context.destination);
	bus.gain.setValueAtTime(1, 0).linearRampToValueAtTime(0, 0.1);
	shoot(context, level(context, 9600, 1), bus);
	const turn = async (): Promise<void> => {
		await context.suspend(4096 / RATE);
		const now = context.currentTime;
		const value = bus.gain.value;
		bus.gain.cancelScheduledValues(now).setValueAtTime(value, now).linearRampToValueAtTime(1, 0.2);
		await context.resume();
	};
	turn();
	const heard = (await context.startRendering()).getChannelData(0);
	assert close(heard[4095], 0.146875);
	assert close(heard[4800], 0.256);
}

test "an analyser passes the sound on and gives the newest of it, up to currentTime" {
	const context = new OfflineAudioContext(2, 8192, RATE);
	const sound = context.createBuffer(2, 8192, RATE);
	for (let i = 0; i < 8192; i++) {
		sound.getChannelData(0)[i] = i as float32;
		sound.getChannelData(1)[i] = (3 * i) as float32;
	}
	const analyser = context.createAnalyser();
	assert analyser.fftSize === 2048;
	assert refusal((): void => { analyser.fftSize = 1000; }) === "fftSize: 1000 is not a power of 2 from 32 to 32768";
	shoot(context, sound, analyser);
	analyser.connect(context.destination);
	const all = new Float32Array(2048);
	const short = new Float32Array(4);
	const early = new Float32Array(8192);
	const looked = async (): Promise<void> => {
		await context.suspend(4096 / RATE);
		analyser.getFloatTimeDomainData(all);
		analyser.getFloatTimeDomainData(short);
		analyser.fftSize = 8192;
		analyser.getFloatTimeDomainData(early);
		await context.resume();
	};
	const looking = looked();
	const heard = await context.startRendering();
	await looking;
	assert all[0] === 4096 && all[2047] === 8190;
	assert short[0] === 4096 && short[3] === 4102;
	assert early[0] === 0 && early[4095] === 0 && early[4097] === 2 && early[8191] === 8190;
	assert heard.getChannelData(0)[8191] === 8191 && heard.getChannelData(1)[8191] === 24573;
}

test "an end is told while the clock is held, through no timer of the app's" {
	const context = new OfflineAudioContext(1, 1024, RATE);
	let told = 0;
	const source = shoot(context, level(context, 100, 1), context.destination);
	holdClock(0);
	source.onended = (): void => { told++; };
	const due = nextTimerDueMs();
	const rendering = context.startRendering();
	settleClockUntil(5000, (): boolean => told > 0);
	releaseClock();
	assert due === -1;
	assert told === 1;
	await rendering;
}

test "a rendering that is over waits for no end, and has told those within it" {
	const context = new OfflineAudioContext(1, 1024, RATE);
	const told: string[] = [];
	const loops = shoot(context, level(context, 100, 1), context.destination);
	loops.loop = true;
	loops.onended = (): void => { told.push("loop"); };
	shoot(context, level(context, 1024, 1), context.destination).onended = (): void => { told.push("last"); };
	await context.startRendering();
	const after = settleClock(5000);
	assert after.settled && after.reasons.length === 0;
	assert told.length === 1 && told[0] === "last";
}

test "a source nobody holds plays to its end, and onended is told" {
	const context = new OfflineAudioContext(1, 9600, RATE);
	const sound = level(context, 4800, 0.25);
	let told = 0;
	shoot(context, sound, context.destination).onended = (): void => { told++; };
	shoot(context, sound, context.destination, 0.1);
	const heard = (await context.startRendering()).getChannelData(0);
	assert heard[4799] === 0.25 && heard[4800] === 0.25 && heard[9599] === 0.25;
	for (let i = 0; i < 50 && told === 0; i++) await new Promise<void>((resolve): void => { setTimeout((): void => { resolve(); }, 10); });
	assert told === 1;
}

test "a playing sound keeps the samples it started with" {
	const context = new OfflineAudioContext(1, 256, RATE);
	const sound = level(context, 256, 0.25);
	shoot(context, sound, context.destination);
	sound.getChannelData(0).fill(1);
	const heard = (await context.startRendering()).getChannelData(0);
	assert heard[100] === 0.25;
}

test "a file is decoded at the context's rate" {
	const context = new OfflineAudioContext(1, 128, RATE);
	const sound = await context.decodeAudioData(wavFile(4410, 44100, (): number => 16384));
	assert sound.numberOfChannels === 1 && sound.sampleRate === 48000;
	assert Math.abs(sound.duration - 0.1) < 0.002;
	assert Math.abs(sound.getChannelData(0)[2000] - 0.5) < 0.001;
}

interface Streamed {
	heard: Float32Array;
	state: int32;
	time: number;
}

// A tenth of a second of 440 Hz, a whole number of waves, decoded while an offline graph plays it; the public
// API has streams on the device only.
async function streamed(rate: int32, frames: int32, loop: boolean, from: number): Promise<Streamed> {
	const context = ionWebOffline(1, frames, RATE);
	const media = openMedia(wavFile((rate / 10) as int32, rate, (i): number => 16384 * Math.sin(2 * Math.PI * 440 * i / rate)));
	const node = ionWebMediaNode(context, media);
	ionWebConnect(node, ionWebDestination(context));
	ionWebMediaLoop(media, loop ? 1 : 0);
	ionWebMediaSeek(media, from);
	await playMedia(media);
	const samples = await new OfflineRun(context, 1, frames).render();
	if (samples === null) throw new Error("no memory");
	const played: Streamed = { heard: channelData(samples, 0), state: ionWebMediaState(media), time: ionWebMediaTime(media) };
	dropSamples(samples);
	dropNode(node);
	dropMedia(media);
	dropContext(context);
	return played;
}

// How far a sample is from the sine the two before it are on: 0.03 and more where a wave is cut or held.
function worstBreak(heard: Float32Array, from: int32): number {
	const turn = 2 * Math.cos(2 * Math.PI * 440 / RATE);
	let worst: number = 0;
	for (let i = from; i < heard.length; i++) worst = Math.max(worst, Math.abs(heard[i] - turn * heard[i - 1] + heard[i - 2]));
	return worst;
}

test "a streamed loop has no seam, at the file's own rate or converted" {
	for (const rate of [48000, 44100]) {
		const { heard, state } = await streamed(rate as int32, 48000, true, 0);
		assert state === 1;
		assert worstBreak(heard, 480) < 0.001;
	}
	const { heard } = await streamed(48000, 9600, false, 0);
	assert worstBreak(heard, 480) > 0.02;
}

test "a streamed file ends where it ends, and starts where it is sought to" {
	const { heard: whole, state, time } = await streamed(48000, 9600, false, 0);
	assert state === 2 && close(time, 0.1);
	for (let i = 0; i < 4800; i++) assert Math.abs(whole[i] - 0.5 * Math.sin(2 * Math.PI * 440 * i / RATE)) < 0.0001;
	for (let i = 4800; i < 9600; i++) assert whole[i] === 0;
	const { heard: late } = await streamed(48000, 9600, false, 0.05);
	for (let i = 0; i < 2400; i++) assert late[i] === whole[i + 2400];
	assert late[2400] === 0;
}

test "bytes that are no sound are refused by name" {
	const context = new OfflineAudioContext(1, 128, RATE);
	let said = "";
	try { await context.decodeAudioData(new Uint8Array([1, 2, 3, 4]).buffer); } catch (e) { said = e.message; }
	assert said.includes("4 bytes");
	said = "";
	try { await context.decodeAudioData(new ArrayBuffer(0)); } catch (e) { said = e.message; }
	assert said.includes("0 bytes");
	said = "";
	try { await context.decodeAudioData(wavFile(100, 1, (): number => 16384)); } catch (e) { said = e.message; }
	assert said.includes("no decoder");
}

test "what cannot be done is refused where it is written" {
	const context = new OfflineAudioContext(1, 128, RATE);
	const gain = context.createGain();
	const source = context.createBufferSource();
	assert refusal((): void => { source.stop(); }).includes("not been started");
	source.start();
	assert refusal((): void => { source.start(); }).includes("plays once");
	assert refusal((): void => { gain.connect(new OfflineAudioContext(1, 128, RATE).destination); }).includes("two contexts");
	assert refusal((): void => { gain.disconnect(source); }).includes("not connected");
	assert refusal((): void => { gain.gain.value = NaN; }).includes("finite");
	assert refusal((): void => { gain.gain.setValueAtTime(1, -1); }).includes("negative");
	assert refusal((): void => { gain.gain.exponentialRampToValueAtTime(0, 1); }).includes("setTargetAtTime");
	assert refusal((): void => { context.createBuffer(6, 128, RATE); }).includes("6 channels");
}
