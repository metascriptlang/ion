// A mono 16-bit wav file, for the probes and tests that need one.
export function wavFile(frames: int32, rate: int32, sample: (i: int32) => number): ArrayBuffer {
	const file = new Uint8Array(44 + frames * 2);
	const put = (at: int32, bytes: int32, value: int32): void => {
		for (let i = 0; i < bytes; i++) file[at + i] = ((value >> (i * 8)) & 255) as uint8;
	};
	const name = (at: int32, text: string): void => { for (let i = 0; i < 4; i++) file[at + i] = text.charCodeAt(i) as uint8; };
	name(0, "RIFF"); put(4, 4, 36 + frames * 2); name(8, "WAVE"); name(12, "fmt "); put(16, 4, 16); put(20, 2, 1); put(22, 2, 1);
	put(24, 4, rate); put(28, 4, rate * 2); put(32, 2, 2); put(34, 2, 16); name(36, "data"); put(40, 4, frames * 2);
	for (let i = 0; i < frames; i++) put(44 + i * 2, 2, sample(i) as int32);
	return file.buffer;
}
