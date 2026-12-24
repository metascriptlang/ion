// The Web Audio graph with no device. That it computes what a browser does is examples/webAudioScenes.py;
// here is the core of it, with Chrome 159's numbers, and what the page's own nodes would do for us.

import { OfflineAudioContext, AudioBuffer, AudioBufferSourceNode, AudioNode, BaseAudioContext } from "../src/webAudio";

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

// A mono 16-bit wav file: `value` for every frame.
function wavFile(frames: int32, rate: int32, value: int32): ArrayBuffer {
	const file = new Uint8Array(44 + frames * 2);
	const put = (at: int32, bytes: int32, value: int32): void => {
		for (let i = 0; i < bytes; i++) file[at + i] = ((value >> (i * 8)) & 255) as uint8;
	};
	const name = (at: int32, text: string): void => { for (let i = 0; i < 4; i++) file[at + i] = text.charCodeAt(i) as uint8; };
	name(0, "RIFF"); put(4, 4, 36 + frames * 2); name(8, "WAVE"); name(12, "fmt "); put(16, 4, 16); put(20, 2, 1); put(22, 2, 1);
	put(24, 4, rate); put(28, 4, rate * 2); put(32, 2, 2); put(34, 2, 16); name(36, "data"); put(40, 4, frames * 2);
	for (let i = 0; i < frames; i++) put(44 + i * 2, 2, value);
	return file.buffer;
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
	const sound = await context.decodeAudioData(wavFile(4410, 44100, 16384));
	assert sound.numberOfChannels === 1 && sound.sampleRate === 48000;
	assert Math.abs(sound.duration - 0.1) < 0.002;
	assert Math.abs(sound.getChannelData(0)[2000] - 0.5) < 0.001;
}

test "bytes that are no sound are refused by name" {
	const context = new OfflineAudioContext(1, 128, RATE);
	let said = "";
	try { await context.decodeAudioData(new Uint8Array([1, 2, 3, 4]).buffer); } catch (e) { said = e.message; }
	assert said.includes("4 bytes");
	said = "";
	try { await context.decodeAudioData(new ArrayBuffer(0)); } catch (e) { said = e.message; }
	assert said.includes("0 bytes");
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
