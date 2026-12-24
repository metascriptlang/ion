// The Web Audio part of the phone probe: nine shots of one decoded sound at once, and a looping stream whose
// clock stands still while the app is away.

import { AudioContext, AudioElement } from "../../src/webAudio";
import { readResource } from "../../src/window";

const audio = new AudioContext();
const quiet = audio.createGain();
let music: AudioElement | null = null;
let ended = 0;
let clockLeft: number = 0;
let timeLeft: number = 0;

function bytesOf(path: string): ArrayBuffer {
	const file = readResource(path);
	if (!file.ok) throw new Error(file.error);
	const from = file.value;
	const copy = new Uint8Array(from.length);
	for (let i = 0; i < from.length; i++) copy[i] = from[i];
	return copy.buffer;
}

export async function startWebAudio(log: (line: string) => void): Promise<void> {
	quiet.gain.value = 0.001;
	quiet.connect(audio.destination);
	const sound = await audio.decodeAudioData(bytesOf("assets/audio/tap.ogg"));
	for (let i = 0; i < 9; i++) {
		const shot = audio.createBufferSource();
		shot.buffer = sound;
		shot.connect(quiet);
		shot.onended = (): void => {
			ended += 1;
			if (ended === 9) log(`web ended ${ended} at once`);
		};
		shot.start();
	}
	const stream = new AudioElement(bytesOf("assets/audio/music.mp3"));
	audio.createMediaElementSource(stream).connect(quiet);
	stream.loop = true;
	stream.currentTime = 11;
	await stream.play();
	music = stream;
	log(`web stream plays, ${stream.duration.toFixed(1)} s long`);
}

function streamTime(): number { return music?.currentTime ?? -1; }

export function leaveWebAudio(): void {
	clockLeft = audio.currentTime;
	timeLeft = streamTime();
}
export function webAudioState(): string { return audio.state; }
export function webAudioHeld(): boolean { return Math.abs(audio.currentTime - clockLeft) < 0.2 && Math.abs(streamTime() - timeLeft) < 0.2; }
export function webAudioPlaysOn(): boolean { return audio.currentTime - clockLeft > 0.2 && streamTime() !== timeLeft && !(music?.paused ?? true); }
export function webAudioPastSeam(): boolean { return streamTime() > 0 && streamTime() < 6; }
