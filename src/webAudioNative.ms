// What webAudio.ms plays through: in a browser the page's own Web Audio, from here under --target=js and
// from web/webAudio.c under emcc; else Ion's graph (common/webAudio.c) on the device audio.ms opens.
when (js || emcc) {
	let _asking: number = 0;
	export function hearEnds(ask: () => void): void {
		clearInterval(_asking);
		_asking = setInterval(ask, 16);
	}
	export function hearNoMore(): void { clearInterval(_asking); }
} else {
	import { ionWebEndsSocket, ionWebEndsTell, ionWebEndsHeard } from "./platform/bridge.h";
	import { receive } from "std/net/receive";
	import { ClockWait } from "std/io/clockWait";

	let _hearing: boolean = false;
	let _wanted: boolean = false;

	// `ask` runs soon, and after each end until hearNoMore. A held clock does not wait on a `Stream`.
	export function hearEnds(ask: () => void): void {
		const ends = ionWebEndsSocket();
		if (ends < 0) throw new Error("onended: no socket to hear the end through");
		_wanted = true;
		ionWebEndsTell();
		if (!_hearing) hear(ends, ask);
	}
	async function hear(ends: int32, ask: () => void): Promise<void> {
		_hearing = true;
		while (_wanted) {
			await receive(ends, 1, ClockWait.Stream);
			ionWebEndsHeard();
			ask();
		}
		_hearing = false;
	}
	// The byte ends the read, which would keep the program from ending.
	export function hearNoMore(): void {
		_wanted = false;
		ionWebEndsTell();
	}
}

when (js) {
	export extern class WebContext {}
	export extern class WebNode {}
	export extern class WebSamples {}

	extern function pageContext(): WebContext | null from "(typeof AudioContext === 'undefined' ? null : new AudioContext())";
	export function openContext(): WebContext {
		const context = pageContext();
		if (context === null) throw new Error("AudioContext: this page has no Web Audio");
		return context;
	}
	export function dropContext(context: WebContext): void {}
	export function dropNode(node: WebNode): void {}
	export function dropSamples(samples: WebSamples): void {}
	export extern function ionWebOffline(channels: int32, length: int32, rate: number): WebContext from "new OfflineAudioContext(#, #, #)";
	export extern function ionWebTime(context: WebContext): number from "#.currentTime";
	export extern function ionWebRate(context: WebContext): number from "#.sampleRate";
	export extern function ionWebState(context: WebContext): int32 from "['suspended', 'running', 'closed', 'interrupted'].indexOf(#.state)";
	export extern function ionWebDestination(context: WebContext): WebNode from "#.destination";
	export extern function ionWebListener(context: WebContext): WebNode from "#.listener";

	export extern function ionWebSamples(channels: int32, frames: int32, rate: number): WebSamples | null
		from "((numberOfChannels, length, sampleRate) => new AudioBuffer({ numberOfChannels, length, sampleRate }))(#, #, #)";
	export extern function ionWebSamplesChannels(samples: WebSamples): int32 from "#.numberOfChannels";
	export extern function ionWebSamplesFrames(samples: WebSamples): int32 from "#.length";
	export extern function ionWebSamplesRate(samples: WebSamples): number from "#.sampleRate";
	export extern function channelData(samples: WebSamples, channel: int32): Float32Array from "#.getChannelData(#)";
	export function withChannels(samples: WebSamples, given: (Float32Array | null)[]): WebSamples { return samples; }

	export extern function ionWebNode(context: WebContext, kind: int32): WebNode
		from "((c, k) => k === 2 ? Object.assign(c.createBufferSource(), { onended() { this.ionEnded = true; } }) : k === 3 ? c.createGain() : k === 4 ? c.createPanner() : k === 7 ? c.createAnalyser() : c.createStereoPanner())(#, #)";
	export extern function ionWebConnect(from: WebNode, to: WebNode): int32 from "((a, b) => a.context === b.context ? (a.connect(b), 1) : 0)(#, #)";
	extern function pageDisconnect(from: WebNode): void from "#.disconnect()";
	extern function pageDisconnectFrom(from: WebNode, to: WebNode): int32 from "((a, b) => { try { a.disconnect(b); return 1; } catch { return 0; } })(#, #)";
	export function ionWebDisconnect(from: WebNode, to: WebNode | null): int32 {
		if (to !== null) return pageDisconnectFrom(from, to);
		pageDisconnect(from);
		return 1;
	}
	export extern function ionWebField(node: WebNode, field: int32, value: number): void
		from "((n, f, v) => { if (f === 0) n.loop = v !== 0; else if (f === 3) n.distanceModel = ['linear', 'inverse', 'exponential'][v]; else n[['', 'loopStart', 'loopEnd', '', 'refDistance', 'maxDistance', 'rolloffFactor', 'coneInnerAngle', 'coneOuterAngle', 'coneOuterGain'][f]] = v; })(#, #, #)";

	extern class PageParam {}
	extern function pageParam(node: WebNode, param: int32): PageParam
		from "((n, p) => n.playbackRate ? (p ? n.detune : n.playbackRate) : n.gain ?? n.pan ?? n[(n.forwardX ? ['positionX', 'positionY', 'positionZ', 'forwardX', 'forwardY', 'forwardZ', 'upX', 'upY', 'upZ'] : ['positionX', 'positionY', 'positionZ', 'orientationX', 'orientationY', 'orientationZ'])[p]])(#, #)";
	extern function pageSchedule(param: PageParam, kind: int32, value: number, time: number, constant: number): void
		from "((p, k, v, t, c) => { k === 0 ? p.setValueAtTime(v, t) : k === 1 ? p.linearRampToValueAtTime(v, t) : k === 2 ? p.exponentialRampToValueAtTime(v, t) : k === 3 ? p.setTargetAtTime(v, t, c) : p.cancelScheduledValues(t); })(#, #, #, #, #)";
	extern function pageSetValue(param: PageParam, value: number): void from "((p, v) => { p.value = v; })(#, #)";
	extern function pageValue(param: PageParam): number from "#.value";
	export function ionWebParam(node: WebNode, param: int32, kind: int32, value: number, time: number, constant: number): void {
		pageSchedule(pageParam(node, param), kind, value, time, constant);
	}
	export function ionWebParamSet(node: WebNode, param: int32, value: number): void { pageSetValue(pageParam(node, param), value); }
	export function ionWebParamValue(node: WebNode, param: int32): number { return pageValue(pageParam(node, param)); }

	export extern function ionWebSourceSamples(node: WebNode, samples: WebSamples | null): void from "((n, s) => { n.buffer = s; })(#, #)";
	export extern function ionWebSourceStart(node: WebNode, when: number, offset: number, duration: number): void
		from "((n, w, o, d) => { d < 0 ? n.start(w, o) : n.start(w, o, d); })(#, #, #, #)";
	export extern function ionWebSourceStop(node: WebNode, when: number): void from "#.stop(#)";
	export extern function ionWebSourceEnded(node: WebNode): int32 from "(#.ionEnded ? 1 : 0)";
	export extern function readNewest(node: WebNode, size: int32, into: Float32Array): void
		from "((n, s, to) => { n.fftSize = s; n.getFloatTimeDomainData(to); })(#, #, #)";

	export extern class WebMedia {}
	export extern function openMedia(source: ArrayBuffer | string): WebMedia
		from "((s) => { const e = new Audio(); e.crossOrigin = 'anonymous'; if (typeof s !== 'string') s = e.ionUrl = URL.createObjectURL(new Blob([s])); e.src = s; return e; })(#)";
	export function dropMedia(media: WebMedia): void {}
	export extern function mediaError(media: WebMedia): string from "(#.error?.message ?? '')";
	export extern function playMedia(media: WebMedia): Promise<void> from "#.play()";
	export extern function ionWebMediaNode(context: WebContext, media: WebMedia): WebNode from "#.createMediaElementSource(#)";
	extern function pageMediaClose(media: WebMedia): void
		from "((e) => { e.pause(); e.removeAttribute('src'); e.load(); if (e.ionUrl) URL.revokeObjectURL(e.ionUrl); })(#)";
	export function ionWebMediaClose(media: WebMedia, node: WebNode | null): void { pageMediaClose(media); }
	export extern function ionWebMediaPause(media: WebMedia): void from "#.pause()";
	export extern function ionWebMediaState(media: WebMedia): int32 from "((e) => e.ended ? 2 : e.paused ? 0 : 1)(#)";
	export extern function ionWebMediaLoop(media: WebMedia, loop: int32): void from "((e, l) => { e.loop = l !== 0; })(#, #)";
	export extern function ionWebMediaSeek(media: WebMedia, seconds: number): void from "((e, s) => { e.currentTime = s; })(#, #)";
	export extern function ionWebMediaTime(media: WebMedia): number from "#.currentTime";
	export extern function ionWebMediaDuration(media: WebMedia): number from "#.duration";

	export extern function changeState(context: WebContext, state: int32): Promise<void>
		from "((c, s) => s === 0 ? c.suspend() : s === 1 ? c.resume() : c.close())(#, #)";
	export extern function decodeSamples(context: WebContext, bytes: ArrayBuffer): Promise<WebSamples | null>
		from "((c, b) => c.decodeAudioData(b).catch(() => null))(#, #)";
	extern function pageSuspend(context: WebContext, when: number): Promise<void> from "#.suspend(#)";
	extern function pageResume(context: WebContext): Promise<void> from "#.resume()";
	extern function pageRender(context: WebContext): Promise<WebSamples | null> from "#.startRendering()";
	export class OfflineRun {
		private readonly context: WebContext;
		constructor(context: WebContext, channels: int32, length: int32) { this.context = context; }
		suspend(when: number): Promise<void> { return pageSuspend(this.context, when); }
		resume(): Promise<void> { return pageResume(this.context); }
		render(): Promise<WebSamples | null> { return pageRender(this.context); }
	}
} else {
	import {
		ionWebContext, ionWebRate, ionWebContextDrop, ionWebNodeDrop,
		ionWebSamples, ionWebSamplesDrop, ionWebSamplesFrames, ionWebSamplesRate, ionWebSamplesRead, ionWebSamplesWrite,
		ionWebMedia, ionWebMediaDrop, ionWebNewest,
	} from "./platform/bridge.h";

	export type WebContext = Ptr<void>;
	export type WebNode = Ptr<void>;
	export type WebSamples = Ptr<void>;
	export type WebMedia = Ptr<void>;

	export function openContext(): WebContext {
		const context = ionWebContext();
		if (context === null) throw new Error(noContext());
		return context;
	}
	export function dropContext(context: WebContext): void { ionWebContextDrop(context); }
	export function dropNode(node: WebNode): void { ionWebNodeDrop(node); }
	export function dropSamples(samples: WebSamples): void { ionWebSamplesDrop(samples); }
	export function dropMedia(media: WebMedia): void { ionWebMediaDrop(media); }

	function mediaOf(bytes: ArrayBuffer): WebMedia | null {
		if (bytes.byteLength === 0) throw new Error("AudioElement: the file is empty");
		const octets: Span<uint8> = new Uint8Array(bytes);
		return ionWebMedia(octets[0], octets.length as int32);
	}

	function floats(data: Span<float32>): Ptr<float32> { return (data as Ptr<void>) as Ptr<float32>; }

	export function channelData(samples: WebSamples, channel: int32): Float32Array {
		const data = new Float32Array(ionWebSamplesFrames(samples));
		ionWebSamplesRead(samples, channel, floats(data));
		return data;
	}
	export function readNewest(node: WebNode, size: int32, into: Float32Array): void {
		ionWebNewest(node, size, floats(into), Math.min(size, into.length) as int32);
	}
	// New samples: the channels in `given`, the others as they were.
	export function withChannels(samples: WebSamples, given: (Float32Array | null)[]): WebSamples {
		const next = ionWebSamples(given.length, ionWebSamplesFrames(samples), ionWebSamplesRate(samples));
		if (next === null) throw new RangeError("AudioBuffer: no memory for a copy of its samples");
		for (let c = 0; c < given.length; c++) {
			const data: Span<float32> = given[c] ?? channelData(samples, c);
			ionWebSamplesWrite(next, c, data[0]);
		}
		return next;
	}
	export {
		ionWebOffline, ionWebTime, ionWebRate, ionWebState, ionWebDestination, ionWebListener,
		ionWebSamples, ionWebSamplesChannels, ionWebSamplesFrames, ionWebSamplesRate,
		ionWebNode, ionWebConnect, ionWebDisconnect, ionWebField, ionWebParam, ionWebParamSet, ionWebParamValue,
		ionWebSourceSamples, ionWebSourceStart, ionWebSourceStop, ionWebSourceEnded,
		ionWebMediaNode, ionWebMediaClose, ionWebMediaPause, ionWebMediaState, ionWebMediaLoop, ionWebMediaSeek,
		ionWebMediaTime, ionWebMediaDuration,
	} from "./platform/bridge.h";

	when (emcc) {
		@compile("./platform/web/webAudio.c");
		import {
			ionWebPageChange, ionWebPageDecode, ionWebPageRender, ionWebPageGiven,
			ionWebPageMedia, ionWebPageMediaPlay, ionWebPageMediaError, ionWebPageRefusal,
		} from "./platform/bridge.h";

		function noContext(): string { return "AudioContext: this page has no Web Audio"; }

		async function given(promise: int32): Promise<int32> {
			for (;;) {
				const answer = ionWebPageGiven(promise);
				if (answer !== 0) return answer;
				await sleepAsync(2);
			}
		}
		async function samplesOf(promise: int32): Promise<WebSamples | null> {
			const answer = await given(promise);
			return answer < 0 ? null : (answer as uint64) as Ptr<void>;
		}
		function startDecode(context: WebContext, bytes: ArrayBuffer): int32 {
			const octets: Span<uint8> = new Uint8Array(bytes);
			return ionWebPageDecode(context, octets[0], octets.length as int32);
		}
		export async function decodeSamples(context: WebContext, bytes: ArrayBuffer): Promise<WebSamples | null> {
			if (bytes.byteLength === 0) return null;
			return await samplesOf(startDecode(context, bytes));
		}
		export async function changeState(context: WebContext, state: int32): Promise<void> {
			if (await given(ionWebPageChange(context, state, 0)) < 0) throw new Error("AudioContext: the page refused it");
		}

		export function openMedia(source: ArrayBuffer | string): WebMedia {
			const media = typeof source === "string" ? ionWebPageMedia(source) : mediaOf(source);
			if (media === null) throw new Error("AudioElement: the page has none");
			return media;
		}
		export function mediaError(media: WebMedia): string { return ionWebPageMediaError(media) as string; }
		export async function playMedia(media: WebMedia): Promise<void> {
			if (await given(ionWebPageMediaPlay(media)) < 0) throw new Error(ionWebPageRefusal() as string);
		}
		export class OfflineRun {
			private readonly context: WebContext;
			constructor(context: WebContext, channels: int32, length: int32) { this.context = context; }
			async suspend(when: number): Promise<void> {
				if (await given(ionWebPageChange(this.context, 3, when)) < 0) throw new Error("suspend: the page refused it");
			}
			resume(): Promise<void> { return changeState(this.context, 1); }
			render(): Promise<WebSamples | null> { return samplesOf(ionWebPageRender(this.context)); }
		}
	} else {
		@compile("./platform/common/webAudio.c");
		@compile("./platform/common/webAudioMedia.c");
		@compile("./platform/common/webAudioEnd.c");
		import "./audio";
		import { audioError } from "./audio";
		import {
			ionWebContextError, ionWebRender, ionWebSetState, ionWebEncoded, ionWebDecode,
			ionWebMediaOpen, ionWebMediaError, ionWebMediaPlay,
		} from "./platform/bridge.h";

		function noContext(): string { return audioError("AudioContext", ionWebContextError()); }

		export function openMedia(source: ArrayBuffer | string): WebMedia {
			if (typeof source === "string") throw new Error(`AudioElement: only a page plays from an address; give it the bytes of ${source}`);
			const media = mediaOf(source);
			if (media === null) throw new Error("AudioElement: no thread to decode it on");
			const key = media as uint64;
			_opening.set(key, openFile(key));
			return media;
		}
		const _opening = new Map<uint64, Promise<void>>();
		async function openFile(media: uint64): Promise<void> {
			await spawn((): int32 => ionWebMediaOpen(media as Ptr<void>));
			_opening.delete(media);
		}
		export function mediaError(media: WebMedia): string {
			return ionWebMediaError(media) === 0 ? "" : "AudioElement: no decoder takes this file";
		}
		export async function playMedia(media: WebMedia): Promise<void> {
			ionWebMediaPlay(media);
			await (_opening.get(media as uint64) ?? Promise.resolve());
			if (ionWebMediaError(media) !== 0) {
				ionWebMediaPause(media);
				throw new Error(mediaError(media));
			}
			if (ionWebMediaState(media) === 0) throw new Error("play: pause() came before it started");
		}

		function encodedOf(context: WebContext, bytes: ArrayBuffer): uint64 {
			const octets: Span<uint8> = new Uint8Array(bytes);
			return ionWebEncoded(octets[0], octets.length as int32, ionWebRate(context)) as uint64;
		}
		export async function decodeSamples(context: WebContext, bytes: ArrayBuffer): Promise<WebSamples | null> {
			if (bytes.byteLength === 0) return null;
			const encoded = encodedOf(context, bytes);
			return await spawn((): WebSamples | null => ionWebDecode(encoded as Ptr<void>));
		}

		interface Stop {
			frame: int32;
			reached: () => void;
		}

		// The standard's block: an offline context stops only between two.
		const QUANTUM = 128;

		export class OfflineRun {
			private readonly context: WebContext;
			private readonly channels: int32;
			private readonly length: int32;
			private stops: Stop[] = [];
			private goOn: (() => void) | null = null;

			constructor(context: WebContext, channels: int32, length: int32) {
				this.context = context;
				this.channels = channels;
				this.length = length;
			}

			suspend(when: number): Promise<void> {
				const frame = (Math.ceil(when * ionWebRate(this.context) / QUANTUM - 0.000001) * QUANTUM) as int32;
				return new Promise<void>((resolve): void => { this.stops.push({ frame, reached: (): void => { resolve(); } }); });
			}

			async resume(): Promise<void> {
				const goOn = this.goOn;
				this.goOn = null;
				if (goOn !== null) goOn();
			}

			async render(): Promise<WebSamples | null> {
				const samples = ionWebSamples(this.channels, this.length, ionWebRate(this.context));
				if (samples === null) return null;
				const context = this.context as uint64;
				const into = samples as uint64;
				for (;;) {
					const next = this.stops.reduce((first: int32, stop: Stop): int32 => Math.min(first, stop.frame) as int32, this.length);
					await spawn((): void => ionWebRender(context as Ptr<void>, into as Ptr<void>, next));
					if (next === this.length) return samples;
					const resumed = new Promise<void>((resolve): void => { this.goOn = (): void => { resolve(); }; });
					const reached = this.stops.filter((stop: Stop): boolean => stop.frame === next);
					this.stops = this.stops.filter((stop: Stop): boolean => stop.frame !== next);
					for (const stop of reached) stop.reached();
					await resumed;
				}
			}
		}

		export async function changeState(context: WebContext, state: int32): Promise<void> { ionWebSetState(context, state); }
	}
}
