// webAudio.ms's functions on the page's own Web Audio: a handle is the number of an entry in a table. The
// browser keeps a playing node alive without its entry, so a handle is only let go of.

#include "../bridge.h"
#include <emscripten.h>
#include <stdint.h>
#include <stdlib.h>

EM_JS(int, webKeep, (int unused), {
	Module.ionWeb = { last: 0, held: new Map(), keep(v) { this.held.set(++this.last, v); return this.last; }, get(h) { return this.held.get(h); } };
	return 0;
});

static void start(void) {
	static int started;
	if (!started) webKeep(started = 1);
}

EM_JS(int, webContext, (void), { return typeof AudioContext === 'undefined' ? 0 : Module.ionWeb.keep(new AudioContext()); });
EM_JS(int, webOffline, (int channels, int length, double rate), { return Module.ionWeb.keep(new OfflineAudioContext(channels, length, rate)); });
EM_JS(void, webDrop, (int h), { Module.ionWeb.held.delete(h); });
EM_JS(double, webTime, (int c), { return Module.ionWeb.get(c).currentTime; });
EM_JS(double, webRate, (int c), { return Module.ionWeb.get(c).sampleRate; });
EM_JS(int, webState, (int c), { return ['suspended', 'running', 'closed', 'interrupted'].indexOf(Module.ionWeb.get(c).state); });
EM_JS(int, webDestination, (int c), { return Module.ionWeb.keep(Module.ionWeb.get(c).destination); });
EM_JS(int, webListener, (int c), { return Module.ionWeb.keep(Module.ionWeb.get(c).listener); });

EM_JS(int, webSamples, (int numberOfChannels, int length, double sampleRate), {
	try { return Module.ionWeb.keep(new AudioBuffer({ numberOfChannels, length, sampleRate })); } catch { return 0; }
});
EM_JS(int, webChannels, (int s), { return Module.ionWeb.get(s).numberOfChannels; });
EM_JS(int, webFrames, (int s), { return Module.ionWeb.get(s).length; });
EM_JS(double, webSamplesRate, (int s), { return Module.ionWeb.get(s).sampleRate; });
EM_JS(void, webRead, (int s, int channel, float *to), { HEAPF32.set(Module.ionWeb.get(s).getChannelData(channel), to >> 2); });
EM_JS(void, webWrite, (int s, int channel, const float *from), {
	const samples = Module.ionWeb.get(s);
	samples.copyToChannel(HEAPF32.slice(from >> 2, (from >> 2) + samples.length), channel);
});

// What a promise gives, asked for until it is there: 0 while it waits, -1 when it was refused.
EM_JS(int, webPromised, (int p), { const job = Module.ionWeb.get(p); if (job.given === -1) Module.ionWeb.why = job.why; return job.given; });
EM_JS(int, webDecode, (int c, const uint8_t *from, int size), {
	const web = Module.ionWeb, job = { given: 0 };
	web.get(c).decodeAudioData(HEAPU8.slice(from, from + size).buffer).then((s) => { job.given = web.keep(s); }, () => { job.given = -1; });
	return web.keep(job);
});
EM_JS(int, webRender, (int c), {
	const web = Module.ionWeb, job = { given: 0 };
	web.get(c).startRendering().then((s) => { job.given = web.keep(s); }, () => { job.given = -1; });
	return web.keep(job);
});
EM_JS(int, webChange, (int c, int kind, double when), {
	const web = Module.ionWeb, job = { given: 0 }, context = web.get(c);
	(kind === 0 ? context.suspend() : kind === 1 ? context.resume() : kind === 2 ? context.close() : context.suspend(when)).then(() => { job.given = 1; }, () => { job.given = -1; });
	return web.keep(job);
});

EM_JS(int, webNode, (int c, int kind), {
	const context = Module.ionWeb.get(c);
	if (kind !== 2) return Module.ionWeb.keep(kind === 3 ? context.createGain() : kind === 4 ? context.createPanner() : kind === 7 ? context.createAnalyser() : context.createStereoPanner());
	const source = context.createBufferSource();
	source.onended = () => { source.ionEnded = true; };
	return Module.ionWeb.keep(source);
});
EM_JS(int, webConnect, (int from, int to), {
	const a = Module.ionWeb.get(from), b = Module.ionWeb.get(to);
	if (a.context !== b.context) return 0;
	a.connect(b);
	return 1;
});
EM_JS(int, webDisconnect, (int from, int to), {
	const a = Module.ionWeb.get(from);
	try { to ? a.disconnect(Module.ionWeb.get(to)) : a.disconnect(); return 1; } catch { return 0; }
});
EM_JS(void, webField, (int node, int field, double value), {
	const n = Module.ionWeb.get(node);
	if (field === 0) n.loop = value !== 0;
	else if (field === 3) n.distanceModel = ['linear', 'inverse', 'exponential'][value];
	else n[['', 'loopStart', 'loopEnd', '', 'refDistance', 'maxDistance', 'rolloffFactor', 'coneInnerAngle', 'coneOuterAngle', 'coneOuterGain'][field]] = value;
});
// kind 5 sets `value`, 6 reads it.
EM_JS(double, webParam, (int node, int param, int kind, double value, double time, double constant), {
	const n = Module.ionWeb.get(node);
	const p = n.playbackRate ? (param ? n.detune : n.playbackRate) : n.gain ?? n.pan ?? n[(n.forwardX
		? ['positionX', 'positionY', 'positionZ', 'forwardX', 'forwardY', 'forwardZ', 'upX', 'upY', 'upZ']
		: ['positionX', 'positionY', 'positionZ', 'orientationX', 'orientationY', 'orientationZ'])[param]];
	if (kind === 0) p.setValueAtTime(value, time);
	else if (kind === 1) p.linearRampToValueAtTime(value, time);
	else if (kind === 2) p.exponentialRampToValueAtTime(value, time);
	else if (kind === 3) p.setTargetAtTime(value, time, constant);
	else if (kind === 4) p.cancelScheduledValues(time);
	else if (kind === 5) p.value = value;
	return p.value;
});
EM_JS(void, webSourceSamples, (int node, int samples), { Module.ionWeb.get(node).buffer = samples ? Module.ionWeb.get(samples) : null; });
EM_JS(void, webStart, (int node, double when, double offset, double duration), {
	const n = Module.ionWeb.get(node);
	duration < 0 ? n.start(when, offset) : n.start(when, offset, duration);
});
EM_JS(void, webStop, (int node, double when), { Module.ionWeb.get(node).stop(when); });
EM_JS(int, webEnded, (int node), { return Module.ionWeb.get(node).ionEnded ? 1 : 0; });

EM_JS(void, webNewest, (int node, int size, float *into, int count), {
	const n = Module.ionWeb.get(node), data = new Float32Array(count);
	n.fftSize = size;
	n.getFloatTimeDomainData(data);
	HEAPF32.set(data, into >> 2);
});

EM_JS(int, webMedia, (const char *url, const uint8_t *from, int size), {
	const e = new Audio();
	e.crossOrigin = 'anonymous';
	if (!url) e.ionUrl = URL.createObjectURL(new Blob([HEAPU8.slice(from, from + size)]));
	e.src = url ? UTF8ToString(url) : e.ionUrl;
	return Module.ionWeb.keep(e);
});
EM_JS(int, webMediaNode, (int c, int e), { return Module.ionWeb.keep(Module.ionWeb.get(c).createMediaElementSource(Module.ionWeb.get(e))); });
EM_JS(void, webMediaClose, (int h), {
	const e = Module.ionWeb.get(h);
	e.pause();
	e.removeAttribute('src');
	e.load();
	if (e.ionUrl) URL.revokeObjectURL(e.ionUrl);
});
EM_JS(int, webMediaPlay, (int e), {
	const web = Module.ionWeb, job = { given: 0 };
	web.get(e).play().then(() => { job.given = 1; }, (why) => { job.given = -1; job.why = String(why); });
	return web.keep(job);
});
EM_JS(void, webMediaPause, (int e), { Module.ionWeb.get(e).pause(); });
EM_JS(int, webMediaState, (int h), { const e = Module.ionWeb.get(h); return e.ended ? 2 : e.paused ? 0 : 1; });
EM_JS(void, webMediaLoop, (int e, int loop), { Module.ionWeb.get(e).loop = loop !== 0; });
EM_JS(void, webMediaSeek, (int e, double seconds), { Module.ionWeb.get(e).currentTime = seconds; });
EM_JS(double, webMediaTime, (int e), { return Module.ionWeb.get(e).currentTime; });
EM_JS(double, webMediaDuration, (int e), { return Module.ionWeb.get(e).duration; });
EM_JS(void, webWhy, (int e, char *to, int size), { stringToUTF8((e ? Module.ionWeb.get(e).error?.message : Module.ionWeb.why) ?? '', to, size); });

#define H(p) ((int)(intptr_t)(p))
#define P(h) ((void *)(intptr_t)(h))

void  *ionWebContext(void) { start(); return P(webContext()); }
int    ionWebContextError(void) { return 0; }
void  *ionWebOffline(int channels, int length, double rate) { start(); return P(webOffline(channels, length, rate)); }
void   ionWebContextDrop(void *context) { webDrop(H(context)); }
double ionWebTime(void *context) { return webTime(H(context)); }
double ionWebRate(void *context) { return webRate(H(context)); }
int    ionWebState(void *context) { return webState(H(context)); }
void  *ionWebDestination(void *context) { return P(webDestination(H(context))); }
void  *ionWebListener(void *context) { return P(webListener(H(context))); }

void  *ionWebSamples(int channels, int frames, double rate) { start(); return P(webSamples(channels, frames, rate)); }
void   ionWebSamplesDrop(void *samples) { webDrop(H(samples)); }
int    ionWebSamplesChannels(void *samples) { return webChannels(H(samples)); }
int    ionWebSamplesFrames(void *samples) { return webFrames(H(samples)); }
double ionWebSamplesRate(void *samples) { return webSamplesRate(H(samples)); }
void   ionWebSamplesRead(void *samples, int channel, float *data) { webRead(H(samples), channel, data); }
void   ionWebSamplesWrite(void *samples, int channel, const float *data) { webWrite(H(samples), channel, data); }

void  *ionWebNode(void *context, int kind) { return P(webNode(H(context), kind)); }
void   ionWebNodeDrop(void *node) { webDrop(H(node)); }
int    ionWebConnect(void *from, void *to) { return webConnect(H(from), H(to)); }
int    ionWebDisconnect(void *from, void *to) { return webDisconnect(H(from), H(to)); }
void   ionWebField(void *node, int field, double value) { webField(H(node), field, value); }
void   ionWebParam(void *node, int param, int kind, double value, double time, double constant) { webParam(H(node), param, kind, value, time, constant); }
void   ionWebParamSet(void *node, int param, double value) { webParam(H(node), param, 5, value, 0, 0); }
double ionWebParamValue(void *node, int param) { return webParam(H(node), param, 6, 0, 0, 0); }
void   ionWebSourceSamples(void *node, void *samples) { webSourceSamples(H(node), H(samples)); }
void   ionWebSourceStart(void *node, double when, double offset, double duration) { webStart(H(node), when, offset, duration); }
void   ionWebSourceStop(void *node, double when) { webStop(H(node), when); }
int    ionWebSourceEnded(void *node) { return webEnded(H(node)); }

void   ionWebNewest(void *node, int size, float *into, int count) { webNewest(H(node), size, into, count); }

int    ionWebPageChange(void *context, int kind, double when) { return webChange(H(context), kind, when); }
int    ionWebPageDecode(void *context, const uint8_t *bytes, int size) { return webDecode(H(context), bytes, size); }
int    ionWebPageRender(void *context) { return webRender(H(context)); }
int    ionWebPageGiven(int promise) {
	int given = webPromised(promise);
	if (given) webDrop(promise);
	return given;
}

void  *ionWebMedia(const uint8_t *bytes, int size) { start(); return P(webMedia(NULL, bytes, size)); }
void  *ionWebPageMedia(const char *url) { start(); return P(webMedia(url, NULL, 0)); }
void   ionWebMediaDrop(void *media) { webDrop(H(media)); }
void  *ionWebMediaNode(void *context, void *media) { return P(webMediaNode(H(context), H(media))); }
void   ionWebMediaClose(void *media, void *node) { (void)node; webMediaClose(H(media)); }
int    ionWebPageMediaPlay(void *media) { return webMediaPlay(H(media)); }
void   ionWebMediaPause(void *media) { webMediaPause(H(media)); }
int    ionWebMediaState(void *media) { return webMediaState(H(media)); }
void   ionWebMediaLoop(void *media, int loop) { webMediaLoop(H(media), loop); }
void   ionWebMediaSeek(void *media, double seconds) { webMediaSeek(H(media), seconds); }
double ionWebMediaTime(void *media) { return webMediaTime(H(media)); }
double ionWebMediaDuration(void *media) { return webMediaDuration(H(media)); }

static char g_why[256];
const char *ionWebPageMediaError(void *media) { webWhy(H(media), g_why, sizeof g_why); return g_why; }
const char *ionWebPageRefusal(void) { webWhy(0, g_why, sizeof g_why); return g_why; }
