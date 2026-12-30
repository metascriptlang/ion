// Game audio with the W3C Web Audio API: decode a sound once, play it any number of times at once, through
// gains (buses), panners (a place in space) and params that move over time.
//
//   const audio = new AudioContext();
//   const effects = audio.createGain();
//   effects.connect(audio.destination);
//   const hit = await audio.decodeAudioData(bytes);
//
//   const shot = audio.createBufferSource();   // one per play; let it go, it plays to its end
//   shot.buffer = hit;
//   shot.connect(effects);
//   shot.start();
//
//   const music = new AudioElement(file);      // decoded while it plays, for a long one
//   music.loop = true;
//   audio.createMediaElementSource(music).connect(audio.destination);
//   await music.play();
//
// In a browser these are the page's own nodes, so the page starts the sound at the first tap. Elsewhere Ion
// mixes them on the device `loadSound` uses, in mono or stereo. It needs no window: a Void app imports this
// file alone. What the standard has and this does not is in TODO.md.

import {
	WebContext, WebNode, WebSamples,
	openContext, ionWebOffline, ionWebTime, ionWebRate, ionWebState, ionWebDestination, ionWebListener, dropContext,
	ionWebSamples, ionWebSamplesChannels, ionWebSamplesFrames, ionWebSamplesRate, dropSamples, channelData, withChannels,
	ionWebNode, ionWebConnect, ionWebDisconnect, dropNode, ionWebField, ionWebParam, ionWebParamSet, ionWebParamValue,
	ionWebSourceSamples, ionWebSourceStart, ionWebSourceStop, ionWebSourceEnded, readNewest,
	WebMedia, openMedia, dropMedia, mediaError, playMedia, hearEnds, hearNoMore, ionWebMediaNode, ionWebMediaClose, ionWebMediaPause,
	ionWebMediaState, ionWebMediaLoop, ionWebMediaSeek, ionWebMediaTime, ionWebMediaDuration,
	changeState, decodeSamples, OfflineRun,
} from "./webAudioNative";

export type AudioContextState = "suspended" | "running" | "closed" | "interrupted";
export type DistanceModelType = "linear" | "inverse" | "exponential";

const SOURCE: int32 = 2;
const GAIN: int32 = 3;
const PANNER: int32 = 4;
const STEREO_PANNER: int32 = 5;
const ANALYSER: int32 = 7;

const SET_VALUE: int32 = 0;
const LINEAR_RAMP: int32 = 1;
const EXPONENTIAL_RAMP: int32 = 2;
const SET_TARGET: int32 = 3;
const CANCEL: int32 = 4;

const LOOP: int32 = 0;
const LOOP_START: int32 = 1;
const LOOP_END: int32 = 2;
const DISTANCE_MODEL: int32 = 3;
const REF_DISTANCE: int32 = 4;
const MAX_DISTANCE: int32 = 5;
const ROLLOFF: int32 = 6;
const CONE_INNER: int32 = 7;
const CONE_OUTER: int32 = 8;
const CONE_OUTER_GAIN: int32 = 9;

const MOST = 3.4028234663852886e38;
const STATES: AudioContextState[] = ["suspended", "running", "closed", "interrupted"];

function finite(what: string, value: number): number {
	if (!Number.isFinite(value)) throw new TypeError(`${what}: ${value} is not a finite number`);
	return value;
}

function notNegative(what: string, value: number): number {
	if (finite(what, value) < 0) throw new RangeError(`${what}: ${value} is negative`);
	return value;
}

function checkFrames(what: string, channels: int32, length: int32, sampleRate: number): void {
	if (channels < 1 || channels > 2) throw new RangeError(`${what}: ${channels} channels, 1 or 2 are supported`);
	if (length < 1) throw new RangeError(`${what}: a length of ${length}`);
	if (!(sampleRate >= 3000 && sampleRate <= 768000)) throw new RangeError(`${what}: a sample rate of ${sampleRate}`);
}

// ---- what the engine holds ----------------------------------------------------

class ContextHold {
	readonly context: WebContext;
	constructor(context: WebContext) { this.context = context; }
	closed(): boolean { return ionWebState(this.context) === 2; }
}
function onDestroy(this held: ContextHold): void { dropContext(held.context); }

class NodeHold {
	readonly node: WebNode;
	readonly of: ContextHold;
	readonly made: boolean;
	constructor(of: ContextHold, node: WebNode, made: boolean) {
		this.of = of;
		this.node = node;
		this.made = made;
	}
}
function onDestroy(this held: NodeHold): void { if (held.made) dropNode(held.node); }

class SamplesHold {
	readonly samples: WebSamples;
	constructor(samples: WebSamples) { this.samples = samples; }
}
function onDestroy(this held: SamplesHold): void { dropSamples(held.samples); }

class MediaHold {
	readonly media: WebMedia;
	constructor(media: WebMedia) { this.media = media; }
}
function onDestroy(this held: MediaHold): void { dropMedia(held.media); }

// ---- buffers ------------------------------------------------------------------

export class AudioBuffer {
	private held: SamplesHold;
	private given: (Float32Array | null)[] = [];

	constructor(held: SamplesHold) {
		this.held = held;
		for (let c = 0; c < ionWebSamplesChannels(held.samples); c++) this.given.push(null);
	}

	get numberOfChannels(): int32 { return ionWebSamplesChannels(this.held.samples); }
	get length(): int32 { return ionWebSamplesFrames(this.held.samples); }
	get sampleRate(): number { return ionWebSamplesRate(this.held.samples); }
	get duration(): number { return this.length / this.sampleRate; }

	// The channel's samples to read and write; a source plays what they hold when it starts.
	getChannelData(channel: int32): Float32Array {
		if (channel < 0 || channel >= this.given.length) throw new RangeError(`getChannelData: no channel ${channel} of ${this.given.length}`);
		const before = this.given[channel];
		if (before !== null) return before;
		const data = channelData(this.held.samples, channel);
		this.given[channel] = data;
		return data;
	}

	copyToChannel(source: Float32Array, channel: int32, start: int32 = 0): void {
		const to = this.getChannelData(channel);
		const count = Math.min(source.length, to.length - start);
		for (let i = 0; i < count; i++) to[start + i] = source[i];
	}

	copyFromChannel(destination: Float32Array, channel: int32, start: int32 = 0): void {
		const from = this.getChannelData(channel);
		const count = Math.min(destination.length, from.length - start);
		for (let i = 0; i < count; i++) destination[i] = from[start + i];
	}

	// The samples as they are now: a sound already playing keeps those it started with.
	taken(): WebSamples {
		if (this.given.some((data: Float32Array | null): boolean => data !== null)) {
			this.held = new SamplesHold(withChannels(this.held.samples, this.given));
		}
		return this.held.samples;
	}
}

// ---- params -------------------------------------------------------------------

export class AudioParam {
	readonly defaultValue: number;
	readonly minValue: number;
	readonly maxValue: number;
	private readonly held: NodeHold;
	private readonly index: int32;

	constructor(held: NodeHold, index: int32, defaultValue: number, limit: number = MOST) {
		this.held = held;
		this.index = index;
		this.defaultValue = defaultValue;
		this.minValue = -limit;
		this.maxValue = limit;
	}

	get value(): number { return ionWebParamValue(this.held.node, this.index); }
	set value(value: number) { ionWebParamSet(this.held.node, this.index, finite("AudioParam.value", value)); }

	private schedule(kind: int32, value: number, time: number, constant: number = 0): AudioParam {
		ionWebParam(this.held.node, this.index, kind, value, time, constant);
		return this;
	}

	setValueAtTime(value: number, startTime: number): AudioParam {
		return this.schedule(SET_VALUE, finite("setValueAtTime", value), notNegative("setValueAtTime", startTime));
	}
	// Starts from the last event scheduled, `value = v` included, however long ago: to fade from now, call
	// `setValueAtTime(param.value, context.currentTime)` first. The same holds for the exponential ramp.
	linearRampToValueAtTime(value: number, endTime: number): AudioParam {
		return this.schedule(LINEAR_RAMP, finite("linearRampToValueAtTime", value), notNegative("linearRampToValueAtTime", endTime));
	}
	exponentialRampToValueAtTime(value: number, endTime: number): AudioParam {
		if (value === 0) throw new RangeError("exponentialRampToValueAtTime: 0 cannot be reached; use setTargetAtTime");
		return this.schedule(EXPONENTIAL_RAMP, finite("exponentialRampToValueAtTime", value), notNegative("exponentialRampToValueAtTime", endTime));
	}
	setTargetAtTime(target: number, startTime: number, timeConstant: number): AudioParam {
		return this.schedule(SET_TARGET, finite("setTargetAtTime", target), notNegative("setTargetAtTime", startTime), notNegative("setTargetAtTime", timeConstant));
	}
	cancelScheduledValues(cancelTime: number): AudioParam {
		return this.schedule(CANCEL, 0, notNegative("cancelScheduledValues", cancelTime));
	}
}

// ---- nodes --------------------------------------------------------------------

export class AudioNode {
	protected readonly held: NodeHold;
	constructor(held: NodeHold) { this.held = held; }

	// Gives `destination`, so a chain reads `source.connect(gain).connect(audio.destination)`.
	connect(destination: AudioNode): AudioNode {
		if (ionWebConnect(this.held.node, destination.held.node) === 0) throw new Error("connect: the nodes belong to two contexts");
		return destination;
	}

	// From every node, or from one.
	disconnect(destination: AudioNode | null = null): void {
		if (ionWebDisconnect(this.held.node, destination === null ? null : destination.held.node) === 0 && destination !== null) {
			throw new Error("disconnect: the nodes are not connected");
		}
	}
}

export class GainNode extends AudioNode {
	readonly gain: AudioParam;
	constructor(held: NodeHold) {
		super(held);
		this.gain = new AudioParam(held, 0, 1);
	}
}

export class StereoPannerNode extends AudioNode {
	readonly pan: AudioParam;
	constructor(held: NodeHold) {
		super(held);
		this.pan = new AudioParam(held, 0, 0, 1);
	}
}

// Passes its input on unchanged and keeps the newest of it to read.
export class AnalyserNode extends AudioNode {
	private size: int32 = 2048;

	get fftSize(): int32 { return this.size; }
	set fftSize(frames: int32) {
		if (frames < 32 || frames > 32768 || (frames & (frames - 1)) !== 0) throw new RangeError(`fftSize: ${frames} is not a power of 2 from 32 to 32768`);
		this.size = frames;
	}

	// The last `fftSize` frames in one channel, oldest first; the newest is the one before `currentTime`. A
	// shorter array takes the oldest of them.
	getFloatTimeDomainData(into: Float32Array): void { readNewest(this.held.node, this.size, into); }
}

type Playing = AudioBufferSourceNode | AudioElement;

// Playing with an `onended` to call.
let _awaited: Playing[] = [];

function awaitEnd(source: Playing): void {
	if (_awaited.includes(source)) return;
	_awaited.push(source);
	hearEnds(askEnded);
}

// What had not ended when its context closed never does.
function askEnded(): void {
	const closed = _awaited.filter((source: Playing): boolean => source.isClosed());
	const ended = _awaited.filter((source: Playing): boolean => source.hasEnded());
	for (const source of closed) awaitNoMore(source);
	for (const source of ended) awaitNoMore(source);
	for (const source of ended) source.tellEnded();
}

function awaitNoMore(source: Playing): void {
	if (!_awaited.includes(source)) return;
	_awaited = _awaited.filter((other: Playing): boolean => other !== source);
	if (_awaited.length === 0) hearNoMore();
}

export class AudioBufferSourceNode extends AudioNode {
	readonly playbackRate: AudioParam;
	readonly detune: AudioParam;
	private _buffer: AudioBuffer | null = null;
	private _onended: (() => void) | null = null;
	private _loop: boolean = false;
	private _loopStart: number = 0;
	private _loopEnd: number = 0;
	private started: boolean = false;

	constructor(held: NodeHold) {
		super(held);
		this.playbackRate = new AudioParam(held, 0, 1);
		this.detune = new AudioParam(held, 1, 0);
	}

	get buffer(): AudioBuffer | null { return this._buffer; }
	set buffer(buffer: AudioBuffer | null) {
		if (buffer !== null && this._buffer !== null) throw new Error("buffer: a source takes one buffer; make another source");
		this._buffer = buffer;
		if (this.started) ionWebSourceSamples(this.held.node, buffer === null ? null : buffer.taken());
	}

	get loop(): boolean { return this._loop; }
	set loop(loop: boolean) {
		this._loop = loop;
		ionWebField(this.held.node, LOOP, loop ? 1 : 0);
	}
	get loopStart(): number { return this._loopStart; }
	set loopStart(seconds: number) {
		this._loopStart = finite("loopStart", seconds);
		ionWebField(this.held.node, LOOP_START, seconds);
	}
	get loopEnd(): number { return this._loopEnd; }
	set loopEnd(seconds: number) {
		this._loopEnd = finite("loopEnd", seconds);
		ionWebField(this.held.node, LOOP_END, seconds);
	}

	// Called on this thread once the sound has ended or was stopped.
	get onended(): (() => void) | null { return this._onended; }
	set onended(fn: (() => void) | null) {
		this._onended = fn;
		if (fn !== null && this.started) awaitEnd(this);
	}

	isClosed(): boolean { return this.held.of.closed(); }
	hasEnded(): boolean { return ionWebSourceEnded(this.held.node) !== 0; }
	tellEnded(): void {
		const fn = this._onended;
		if (fn !== null) fn();
	}

	// Once for each source. `when` is a time of `currentTime`, the past being now; `offset` and `duration`
	// are seconds of the buffer.
	start(when: number = 0, offset: number = 0, duration: number = Infinity): void {
		if (this.started) throw new Error("start: a source plays once; make another source");
		notNegative("start", when);
		notNegative("start", offset);
		if (!(duration >= 0)) throw new RangeError(`start: a duration of ${duration}`);
		this.started = true;
		const buffer = this._buffer;
		if (buffer !== null) ionWebSourceSamples(this.held.node, buffer.taken());
		ionWebSourceStart(this.held.node, when, offset, duration === Infinity ? -1 : duration);
		if (this._onended !== null) awaitEnd(this);
	}

	stop(when: number = 0): void {
		if (!this.started) throw new Error("stop: the source has not been started");
		ionWebSourceStop(this.held.node, notNegative("stop", when));
	}
}

// The page's HTMLAudioElement, or as much of it as music needs: a file decoded while it plays, from its bytes,
// or from an address in a browser. It is heard through `createMediaElementSource`, as loud as the gains after it.
//
// Its loop has no gap, except in a browser, where the page starts its element over: Chrome 159 leaves 5 to 9 ms
// of silence there. An AudioBufferSourceNode loops without one everywhere, with the whole sound in memory.
export class AudioElement {
	private held: MediaHold | null;
	private node: NodeHold | null = null;
	private _onended: (() => void) | null = null;
	private _loop: boolean = false;

	constructor(source: ArrayBuffer | string) { this.held = new MediaHold(openMedia(source)); }

	private get media(): WebMedia {
		const held = this.held;
		if (held === null) throw new Error("AudioElement: it is closed");
		return held.media;
	}

	// The node it is heard through, from now on.
	through(of: ContextHold): NodeHold {
		if (this.node !== null) throw new Error("createMediaElementSource: the element has its source already");
		const node = new NodeHold(of, ionWebMediaNode(of.context, this.media), true);
		this.node = node;
		return node;
	}

	// Goes on from `currentTime`, or from the start after the end. Rejected when the file does not play, which
	// `error` then says too, when `pause` comes first, and when the page waits for a tap before any sound.
	async play(): Promise<void> {
		const media = this.media;
		if (this.node === null) throw new Error("play: give the element to createMediaElementSource first");
		await playMedia(media);
		if (this._onended !== null) awaitEnd(this);
	}

	pause(): void {
		ionWebMediaPause(this.media);
		awaitNoMore(this);
	}

	// Stops it for good and lets its file go.
	close(): void {
		const held = this.held;
		if (held === null) return;
		awaitNoMore(this);
		const node = this.node;
		ionWebMediaClose(held.media, node === null ? null : node.node);
		this.held = null;
	}

	get paused(): boolean { return this.held === null || ionWebMediaState(this.media) !== 1; }
	get error(): Error | null {
		const why = mediaError(this.media);
		return why === "" ? null : new Error(why);
	}

	// Seconds; not a number until the file is open.
	get duration(): number { return ionWebMediaDuration(this.media); }
	get currentTime(): number { return ionWebMediaTime(this.media); }
	set currentTime(seconds: number) { ionWebMediaSeek(this.media, Math.max(0, finite("currentTime", seconds))); }

	get loop(): boolean { return this._loop; }
	set loop(loop: boolean) {
		this._loop = loop;
		ionWebMediaLoop(this.media, loop ? 1 : 0);
	}

	// Called on this thread once it has played to its end; a loop has none.
	get onended(): (() => void) | null { return this._onended; }
	set onended(fn: (() => void) | null) {
		this._onended = fn;
		if (fn !== null && !this.paused) awaitEnd(this);
	}

	isClosed(): boolean { return this.node?.of.closed() ?? false; }
	hasEnded(): boolean { return ionWebMediaState(this.media) === 2; }
	tellEnded(): void {
		const fn = this._onended;
		if (fn !== null) fn();
	}
}

export class MediaElementAudioSourceNode extends AudioNode {
	readonly mediaElement: AudioElement;
	constructor(held: NodeHold, mediaElement: AudioElement) {
		super(held);
		this.mediaElement = mediaElement;
	}
}

// A place in space, heard from where `listener` is: louder on its side, softer with distance.
export class PannerNode extends AudioNode {
	readonly positionX: AudioParam;
	readonly positionY: AudioParam;
	readonly positionZ: AudioParam;
	readonly orientationX: AudioParam;
	readonly orientationY: AudioParam;
	readonly orientationZ: AudioParam;
	private _distanceModel: DistanceModelType = "inverse";
	private _refDistance: number = 1;
	private _maxDistance: number = 10000;
	private _rolloffFactor: number = 1;
	private _coneInnerAngle: number = 360;
	private _coneOuterAngle: number = 360;
	private _coneOuterGain: number = 0;

	constructor(held: NodeHold) {
		super(held);
		this.positionX = new AudioParam(held, 0, 0);
		this.positionY = new AudioParam(held, 1, 0);
		this.positionZ = new AudioParam(held, 2, 0);
		this.orientationX = new AudioParam(held, 3, 1);
		this.orientationY = new AudioParam(held, 4, 0);
		this.orientationZ = new AudioParam(held, 5, 0);
	}

	private field(field: int32, value: number): number {
		ionWebField(this.held.node, field, value);
		return value;
	}

	get distanceModel(): DistanceModelType { return this._distanceModel; }
	set distanceModel(model: DistanceModelType) {
		this._distanceModel = model;
		this.field(DISTANCE_MODEL, model === "linear" ? 0 : model === "inverse" ? 1 : 2);
	}
	get refDistance(): number { return this._refDistance; }
	set refDistance(distance: number) { this._refDistance = this.field(REF_DISTANCE, notNegative("refDistance", distance)); }
	get maxDistance(): number { return this._maxDistance; }
	set maxDistance(distance: number) {
		if (!(finite("maxDistance", distance) > 0)) throw new RangeError(`maxDistance: ${distance} is not above 0`);
		this._maxDistance = this.field(MAX_DISTANCE, distance);
	}
	get rolloffFactor(): number { return this._rolloffFactor; }
	set rolloffFactor(factor: number) { this._rolloffFactor = this.field(ROLLOFF, notNegative("rolloffFactor", factor)); }
	get coneInnerAngle(): number { return this._coneInnerAngle; }
	set coneInnerAngle(degrees: number) { this._coneInnerAngle = this.field(CONE_INNER, finite("coneInnerAngle", degrees)); }
	get coneOuterAngle(): number { return this._coneOuterAngle; }
	set coneOuterAngle(degrees: number) { this._coneOuterAngle = this.field(CONE_OUTER, finite("coneOuterAngle", degrees)); }
	get coneOuterGain(): number { return this._coneOuterGain; }
	set coneOuterGain(gain: number) {
		if (!(gain >= 0 && gain <= 1)) throw new RangeError(`coneOuterGain: ${gain} is not within 0 to 1`);
		this._coneOuterGain = this.field(CONE_OUTER_GAIN, gain);
	}
}

export class AudioListener {
	readonly positionX: AudioParam;
	readonly positionY: AudioParam;
	readonly positionZ: AudioParam;
	readonly forwardX: AudioParam;
	readonly forwardY: AudioParam;
	readonly forwardZ: AudioParam;
	readonly upX: AudioParam;
	readonly upY: AudioParam;
	readonly upZ: AudioParam;

	constructor(held: NodeHold) {
		this.positionX = new AudioParam(held, 0, 0);
		this.positionY = new AudioParam(held, 1, 0);
		this.positionZ = new AudioParam(held, 2, 0);
		this.forwardX = new AudioParam(held, 3, 0);
		this.forwardY = new AudioParam(held, 4, 0);
		this.forwardZ = new AudioParam(held, 5, -1);
		this.upX = new AudioParam(held, 6, 0);
		this.upY = new AudioParam(held, 7, 1);
		this.upZ = new AudioParam(held, 8, 0);
	}
}

// ---- contexts -----------------------------------------------------------------

export class BaseAudioContext {
	readonly destination: AudioNode;
	readonly listener: AudioListener;
	protected readonly held: ContextHold;

	constructor(context: WebContext) {
		const held = new ContextHold(context);
		this.held = held;
		this.destination = new AudioNode(new NodeHold(held, ionWebDestination(context), false));
		this.listener = new AudioListener(new NodeHold(held, ionWebListener(context), false));
	}

	get currentTime(): number { return ionWebTime(this.held.context); }
	get sampleRate(): number { return ionWebRate(this.held.context); }
	get state(): AudioContextState { return STATES[ionWebState(this.held.context)]; }

	private made(kind: int32): NodeHold { return new NodeHold(this.held, ionWebNode(this.held.context, kind), true); }

	createBufferSource(): AudioBufferSourceNode { return new AudioBufferSourceNode(this.made(SOURCE)); }
	createGain(): GainNode { return new GainNode(this.made(GAIN)); }
	createAnalyser(): AnalyserNode { return new AnalyserNode(this.made(ANALYSER)); }
	createPanner(): PannerNode { return new PannerNode(this.made(PANNER)); }
	createStereoPanner(): StereoPannerNode { return new StereoPannerNode(this.made(STEREO_PANNER)); }

	createBuffer(numberOfChannels: int32, length: int32, sampleRate: number): AudioBuffer {
		checkFrames("createBuffer", numberOfChannels, length, sampleRate);
		const samples = ionWebSamples(numberOfChannels, length, sampleRate);
		if (samples === null) throw new RangeError(`createBuffer: no memory for ${length} frames`);
		return new AudioBuffer(new SamplesHold(samples));
	}

	// A wav, flac, mp3 or ogg vorbis file, at this context's rate; decoded off this thread.
	async decodeAudioData(audioData: ArrayBuffer): Promise<AudioBuffer> {
		const samples = await decodeSamples(this.held.context, audioData);
		if (samples === null) throw new Error(`decodeAudioData: no decoder takes these ${audioData.byteLength} bytes`);
		return new AudioBuffer(new SamplesHold(samples));
	}
}

// Plays on the default output, and starts running; in a browser at the first tap.
export class AudioContext extends BaseAudioContext {
	onstatechange: (() => void) | null = null;

	constructor() { super(openContext()); }

	private async change(state: int32): Promise<void> {
		const before = this.state;
		if (before === "closed") throw new Error("AudioContext: it is closed");
		await changeState(this.held.context, state);
		const fn = this.onstatechange;
		if (fn !== null && this.state !== before) fn();
	}

	createMediaElementSource(mediaElement: AudioElement): MediaElementAudioSourceNode {
		return new MediaElementAudioSourceNode(mediaElement.through(this.held), mediaElement);
	}

	suspend(): Promise<void> { return this.change(0); }
	resume(): Promise<void> { return this.change(1); }
	close(): Promise<void> { return this.change(2); }
}

function offline(channels: int32, length: int32, sampleRate: number): WebContext {
	checkFrames("OfflineAudioContext", channels, length, sampleRate);
	return ionWebOffline(channels, length, sampleRate);
}

// Renders its graph to a buffer instead of playing it.
export class OfflineAudioContext extends BaseAudioContext {
	readonly length: int32;
	private rendered: boolean = false;
	private readonly run: OfflineRun;

	constructor(numberOfChannels: int32, length: int32, sampleRate: number) {
		super(offline(numberOfChannels, length, sampleRate));
		this.length = length;
		this.run = new OfflineRun(this.held.context, numberOfChannels, length);
	}

	// Resolves when the rendering reaches `when`, which then waits for `resume`.
	suspend(when: number): Promise<void> { return this.run.suspend(notNegative("suspend", when)); }
	resume(): Promise<void> { return this.run.resume(); }

	async startRendering(): Promise<AudioBuffer> {
		if (this.rendered) throw new Error("startRendering: it renders once");
		this.rendered = true;
		const samples = await this.run.render();
		if (samples === null) throw new RangeError(`startRendering: no memory for ${this.length} frames`);
		return new AudioBuffer(new SamplesHold(samples));
	}
}
