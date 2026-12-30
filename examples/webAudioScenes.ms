// The same scenes through Ion's graph and through a browser's, rendered with no device: each prints a line of
// samples, and examples/webAudioScenes.sh compares the two outputs line by line.

import { OfflineAudioContext, AudioBuffer, AudioNode, AudioParam } from "../src/webAudio";

const RATE: number = 48000;
const FRAMES: int32 = 9600;

type Build = (context: OfflineAudioContext) => void;
type Change = (gain: AudioParam, now: number) => void;

function ramp(context: OfflineAudioContext, frames: int32, channels: int32 = 1, rate: number = RATE): AudioBuffer {
	const buffer = context.createBuffer(channels, frames, rate);
	for (let c = 0; c < channels; c++) {
		const data = buffer.getChannelData(c);
		for (let i = 0; i < frames; i++) data[i] = ((c === 0 ? 1 : -0.5) * (0.1 + 0.8 * i / frames)) as float32;
	}
	return buffer;
}

function level(context: OfflineAudioContext, channels: int32 = 1): AudioBuffer {
	const buffer = context.createBuffer(channels, FRAMES, RATE);
	buffer.getChannelData(0).fill(0.2);
	if (channels === 2) buffer.getChannelData(1).fill(0.1);
	return buffer;
}

function play(context: OfflineAudioContext, sound: AudioBuffer, into: AudioNode, when: number = 0): void {
	const source = context.createBufferSource();
	source.buffer = sound;
	source.connect(into);
	source.start(when);
}

function samples(data: Float32Array): string {
	let line = "";
	for (let i = 0; i < data.length; i += i < 260 ? 13 : 311) line += ` ${(Math.round(data[i] * 1000000) / 1000000 + 0).toFixed(6)}`;
	return line;
}

async function scene(name: string, build: Build): Promise<void> {
	const context = new OfflineAudioContext(2, FRAMES, RATE);
	build(context);
	const heard = await context.startRendering();
	console.log(`${name} L${samples(heard.getChannelData(0))}`);
	console.log(`${name} R${samples(heard.getChannelData(1))}`);
}

async function fade(name: string, shape: (gain: AudioParam) => void): Promise<void> {
	await scene(`param ${name}`, (context): void => {
		const bus = context.createGain();
		bus.connect(context.destination);
		shape(bus.gain);
		play(context, level(context), bus);
	});
}

async function looped(name: string, start: number, end: number, offset: number, rate: number): Promise<void> {
	await scene(`loop ${name}`, (context): void => {
		const source = context.createBufferSource();
		source.buffer = ramp(context, 480);
		source.loop = true;
		source.loopStart = start;
		source.loopEnd = end;
		source.playbackRate.value = rate;
		source.connect(context.destination);
		source.start(0, offset);
	});
}

async function placed(x: number, y: number, z: number, channels: int32 = 1): Promise<void> {
	await scene(`place ${x},${y},${z} of ${channels}`, (context): void => {
		const panner = context.createPanner();
		panner.positionX.value = x;
		panner.positionY.value = y;
		panner.positionZ.value = z;
		panner.connect(context.destination);
		play(context, level(context, channels), panner);
	});
}

await scene("two at once", (context): void => {
	const sound = level(context);
	play(context, sound, context.destination);
	play(context, sound, context.destination, 0.05);
});
await scene("start between frames", (context): void => { play(context, ramp(context, 2000), context.destination, 100.25 / RATE); });
await scene("stereo source", (context): void => { play(context, ramp(context, 3000, 2), context.destination); });
await scene("source at 44100", (context): void => { play(context, ramp(context, 3000, 1, 44100), context.destination); });
await scene("grain", (context): void => {
	const source = context.createBufferSource();
	source.buffer = ramp(context, 4800);
	source.connect(context.destination);
	source.start(0.01, 0.02, 0.03);
});
await scene("stop", (context): void => {
	const source = context.createBufferSource();
	source.buffer = ramp(context, 4800);
	source.connect(context.destination);
	source.start();
	source.stop(0.04);
});
await scene("detune", (context): void => {
	const source = context.createBufferSource();
	source.buffer = ramp(context, 3000);
	source.detune.value = 700;
	source.playbackRate.value = 0.75;
	source.connect(context.destination);
	source.start();
});
await looped("whole", 0, 0, 0, 1);
await looped("inner", 0.002, 0.007, 0, 1);
await looped("fractional", 0.00201, 0.00703, 0, 1);
await looped("past the end", 0.002, 0.005, 0.008, 1);
await looped("backwards", 0.002, 0.007, 0.009, -1);
await looped("slow", 0, 0, 0, 0.37);
await looped("fast", 0, 0, 0, 3.3);

await fade("set", (gain): void => { gain.setValueAtTime(0.5, 0.02).setValueAtTime(0.25, 0.06); });
await fade("linear", (gain): void => { gain.setValueAtTime(1, 0.01).linearRampToValueAtTime(0, 0.11); });
await fade("linear from nothing", (gain): void => { gain.linearRampToValueAtTime(0, 0.1); });
await fade("exponential", (gain): void => { gain.setValueAtTime(1, 0.01).exponentialRampToValueAtTime(0.01, 0.11); });
await fade("exponential through zero", (gain): void => { gain.setValueAtTime(1, 0.01).exponentialRampToValueAtTime(-1, 0.11); });
await fade("target", (gain): void => { gain.setTargetAtTime(0, 0.02, 0.02); });
await fade("target then ramp", (gain): void => { gain.setTargetAtTime(0, 0.02, 0.02).linearRampToValueAtTime(1, 0.1); });
await fade("cancelled ramp", (gain): void => { gain.setValueAtTime(1, 0.01).linearRampToValueAtTime(0, 0.11).cancelScheduledValues(0.05); });
await fade("value", (gain): void => { gain.value = 0.3; });

// Changed while it plays: at 4096 frames, or at 8192 for `later`.
async function changed(name: string, before: Change, during: Change, later: Change | null = null): Promise<void> {
	const context = new OfflineAudioContext(1, FRAMES * 2, RATE);
	const bus = context.createGain();
	bus.connect(context.destination);
	const source = context.createBufferSource();
	source.buffer = level(context);
	source.loop = true;
	source.connect(bus);
	source.start();
	before(bus.gain, 0);
	const at = async (when: number, act: Change): Promise<void> => {
		await context.suspend(when);
		console.log(`changed ${name} reads ${bus.gain.value.toFixed(6)}`);
		act(bus.gain, context.currentTime);
		await context.resume();
	};
	at(4096 / RATE, during);
	if (later !== null) at(8192 / RATE, later);
	console.log(`changed ${name}${samples((await context.startRendering()).getChannelData(0))}`);
}
const falling: Change = (gain): void => { gain.setValueAtTime(1, 0).linearRampToValueAtTime(0, 0.1); };
const rise: Change = (gain): void => { gain.linearRampToValueAtTime(1, 0.2); };
await changed("ramp, nothing before", (): void => {}, (gain): void => { gain.linearRampToValueAtTime(0, 0.2); });
await changed("ramp after a value", (gain): void => { gain.value = 0.8; }, (gain): void => { gain.linearRampToValueAtTime(0, 0.2); });
await changed("ramp after a ramp", (gain): void => { gain.setValueAtTime(1, 0).linearRampToValueAtTime(0.5, 0.02); }, (gain): void => { gain.linearRampToValueAtTime(0, 0.2); });
await changed("pinned ramp", falling, (gain, now): void => {
	const value = gain.value;
	gain.cancelScheduledValues(now).setValueAtTime(value, now).linearRampToValueAtTime(1, 0.2);
});
await changed("cancel", falling, (gain, now): void => { gain.cancelScheduledValues(now); });
await changed("cancel, ramp", falling, (gain, now): void => { gain.cancelScheduledValues(now).linearRampToValueAtTime(0.5, 0.2); });
await changed("cancel, ramp later", falling, (gain, now): void => { gain.cancelScheduledValues(now); }, (gain): void => { gain.linearRampToValueAtTime(0.5, 0.2); });
await changed("cancel, set later", falling, (gain, now): void => { gain.cancelScheduledValues(now).setValueAtTime(0.5, 0.15); });
await changed("cancel a young ramp", (gain): void => { gain.setValueAtTime(1, 3996 / RATE).linearRampToValueAtTime(0, 0.1); }, (gain, now): void => { gain.cancelScheduledValues(now); });
await changed("cancel a target", (gain): void => { gain.setTargetAtTime(0, 0, 0.05); }, (gain, now): void => { gain.cancelScheduledValues(now); });
await changed("target, ramp", (gain): void => { gain.setTargetAtTime(0, 0, 0.05); }, rise);
await changed("target after a target", (gain): void => { gain.setTargetAtTime(0, 0, 0.05); }, (gain, now): void => { gain.setTargetAtTime(1, now, 0.03); });
await changed("value", falling, (gain): void => { gain.value = 0.7; });

await placed(-3, 0, -1);
await placed(0, 0, -20);
await placed(2, 1, 3);
await placed(0, 5, 0);
await placed(-3, 0, -1, 2);
await placed(4, 0, 0, 2);
await scene("flying past", (context): void => {
	const panner = context.createPanner();
	panner.positionZ.value = -2;
	panner.positionX.setValueAtTime(-10, 0).linearRampToValueAtTime(10, 0.2);
	panner.connect(context.destination);
	play(context, level(context), panner);
});
await scene("turned listener", (context): void => {
	const panner = context.createPanner();
	panner.positionX.value = 3;
	panner.distanceModel = "linear";
	panner.maxDistance = 10;
	panner.connect(context.destination);
	context.listener.forwardX.value = 1;
	context.listener.forwardZ.value = 1;
	context.listener.positionX.value = -1;
	play(context, level(context), panner);
});
await scene("cone, exponential", (context): void => {
	const panner = context.createPanner();
	panner.positionX.value = 3;
	panner.positionZ.value = -3;
	panner.orientationX.value = -1;
	panner.orientationZ.value = 0.2;
	panner.coneInnerAngle = 20;
	panner.coneOuterAngle = 120;
	panner.coneOuterGain = 0.1;
	panner.distanceModel = "exponential";
	panner.rolloffFactor = 0.7;
	panner.refDistance = 2;
	panner.connect(context.destination);
	play(context, level(context), panner);
});
for (const pan of [-1, -0.3, 0, 0.6]) {
	for (const channels of [1, 2]) {
		await scene(`pan ${pan} of ${channels}`, (context): void => {
			const panner = context.createStereoPanner();
			panner.pan.value = pan;
			panner.connect(context.destination);
			play(context, level(context, channels as int32), panner);
		});
	}
}

// What an analyser took last, read while its context stands at 4096 frames.
async function analysed(channels: int32, size: int32, length: int32): Promise<void> {
	const context = new OfflineAudioContext(2, FRAMES, RATE);
	const analyser = context.createAnalyser();
	analyser.connect(context.destination);
	play(context, ramp(context, FRAMES, channels), analyser);
	const newest = new Float32Array(length);
	const looked = async (): Promise<void> => {
		await context.suspend(4096 / RATE);
		analyser.fftSize = size;
		analyser.getFloatTimeDomainData(newest);
		await context.resume();
	};
	const looking = looked();
	const heard = await context.startRendering();
	await looking;
	console.log(`analyser ${size} of ${channels} into ${length}${samples(newest)} last ${newest[Math.min(size, length) - 1].toFixed(6)}`);
	console.log(`analyser ${size} of ${channels} passes${samples(heard.getChannelData(1))}`);
}
await analysed(1, 2048, 2048);
await analysed(2, 1024, 1024);
await analysed(1, 32768, 32768);
await analysed(1, 2048, 300);
await analysed(1, 256, 1000);
console.log("end");
