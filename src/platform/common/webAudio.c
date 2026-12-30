// The W3C Web Audio graph on every platform but the browser, which has its own (web/webAudio.c). It is
// rendered in blocks of 128 frames on the device thread and changed only by messages the control thread
// queues. After the W3C text and web-audio-api-rs; where the text leaves a choice, as Chromium does.
//
// The render thread takes no lock the control thread holds for long, and neither allocates nor frees: what it
// is done with goes to the context's trash, which the control thread empties.

#include "audioGraph.h"
#include "webAudioMedia.h"
#include "../bridge.h"
#include <math.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#define QUANTUM ION_WEB_QUANTUM
#define PI 3.14159265358979323846
// Chromium's SilentSinkSuspender: how long a running context keeps the device open in silence.
#define SILENT_FRAMES (30 * ION_AUDIO_RATE)
#define NEWEST 65536   // twice the largest fftSize, so a read is done long before its frames are written over

enum { DESTINATION, LISTENER, SOURCE, GAIN, PANNER, STEREO_PANNER, MEDIA, ANALYSER };
enum { SUSPENDED, RUNNING, CLOSED, INTERRUPTED };
enum { SET_VALUE, LINEAR_RAMP, EXPONENTIAL_RAMP, SET_TARGET, CANCEL };
enum { LINEAR, INVERSE, EXPONENTIAL };
enum { POSITION_X, POSITION_Y, POSITION_Z, FORWARD_X, FORWARD_Y, FORWARD_Z, UP_X, UP_Y, UP_Z };
enum { LOOP, LOOP_START, LOOP_END, DISTANCE_MODEL, REF_DISTANCE, MAX_DISTANCE, ROLLOFF, CONE_INNER, CONE_OUTER, CONE_OUTER_GAIN, FIELDS };

typedef struct Item {
	struct Item *next;
	void (*drop)(struct Item *);
} Item;

typedef struct {
	atomic_int refs;
	int channels, frames;
	double rate;
	float data[];
} Samples;

typedef struct {
	Item item;
	int kind;
	double at;        // frames
	double called;
	double constant;
	float value;
} Event;

typedef struct {
	float min, max;
	Event *events;    // by time, all still to come
	double fromFrame; // the last event passed; a ramp starts there, however long ago it was
	float fromValue;
	int cut;          // a ramp was cancelled under way: `last` stays until something else is scheduled
	float last;
	int approaching;
	float target;
	double constant;
	int steady;
	float block[QUANTUM];
	unsigned applied;
	_Atomic float shown;
	atomic_uint seen;
	unsigned sent, setAs;   // the control thread's, as `set` is
	float set;
} Param;

typedef struct Node Node;
typedef struct Context Context;

typedef struct Edge {
	Item item;
	Node *to;
	struct Edge *next;
} Edge;

struct Node {
	Item item;
	Context *ctx;
	int kind;
	int letGo;
	int fed;
	int gone;
	int mark, muted;
	Node *next, *ordered, *caller;
	Edge *outs;
	double fields[FIELDS];
	int inChannels, outChannels;
	float in[2][QUANTUM], out[2][QUANTUM];
	Samples *samples;
	Media *media;
	_Atomic float *newest;   // an analyser's input in one channel; frame f is at f % NEWEST
	int scheduled, begun, entered;
	double start, stop, offset, duration, at, elapsed;
	atomic_int ended;
	unsigned id;      // the control thread's, as `to` is
	unsigned *to;
	int toCount, toCap;
	int paramCount;
	Param params[];
};

typedef struct Message {
	Item item;
	void (*run)(Context *ctx, struct Message *m);
	Node *node, *to;
	Param *param;
	Edge *edge;
	Event *event;
	Samples *samples;
	Media *media;
	int index;
	double a, b, c;
} Message;

struct Context {
	Context *next;
	double rate;
	int channels, length;
	unsigned lastId;
	atomic_int state;
	atomic_ullong frame;
	_Atomic(Item *) messages;
	_Atomic(Item *) trash;
	Node *nodes, *order;
	int reorder, anyGone;
	Node *destination, *listener;
	float block[2][QUANTUM];
	int read;
};

static void push(_Atomic(Item *) *list, Item *item) {
	item->next = atomic_load(list);
	while (!atomic_compare_exchange_weak(list, &item->next, item)) {}
}

static void discard(Context *ctx, Item *item) { push(&ctx->trash, item); }

static void dropPlain(Item *item) { free(item); }

static void emptyTrash(Context *ctx) {
	Item *item = atomic_exchange(&ctx->trash, NULL);
	while (item) {
		Item *next = item->next;
		item->drop(item);
		item = next;
	}
}

// ---- samples ----------------------------------------------------------------

void *ionWebSamples(int channels, int frames, double rate) {
	Samples *s = calloc(1, sizeof *s + (size_t)channels * (size_t)frames * sizeof(float));
	if (!s) return NULL;
	atomic_init(&s->refs, 1);
	s->channels = channels;
	s->frames = frames;
	s->rate = rate;
	return s;
}

static Samples *hold(Samples *s) {
	if (s) atomic_fetch_add(&s->refs, 1);
	return s;
}

void ionWebSamplesDrop(void *samples) {
	Samples *s = samples;
	if (s && atomic_fetch_sub(&s->refs, 1) == 1) free(s);
}

int    ionWebSamplesChannels(void *samples) { return ((Samples *)samples)->channels; }
int    ionWebSamplesFrames(void *samples) { return ((Samples *)samples)->frames; }
double ionWebSamplesRate(void *samples) { return ((Samples *)samples)->rate; }

static float *channel(const Samples *s, int c) { return (float *)s->data + (size_t)c * (size_t)s->frames; }

void ionWebSamplesRead(void *samples, int c, float *out) {
	Samples *s = samples;
	memcpy(out, channel(s, c), (size_t)s->frames * sizeof(float));
}

void ionWebSamplesWrite(void *samples, int c, const float *in) {
	Samples *s = samples;
	memcpy(channel(s, c), in, (size_t)s->frames * sizeof(float));
}

typedef struct {
	double rate;
	int size;
	uint8_t bytes[];
} Encoded;

// A copy of a file's bytes for ionWebDecode, which frees it.
void *ionWebEncoded(const uint8_t *bytes, int size, double rate) {
	Encoded *e = malloc(sizeof *e + (size_t)size);
	if (!e) abort();
	e->rate = rate;
	e->size = size;
	if (size > 0) memcpy(e->bytes, bytes, (size_t)size);
	return e;
}

static Samples *decode(const uint8_t *bytes, int size, double rate) {
	ma_decoder dec;
	if (ionMediaDecoder(bytes, size, rate, &dec) != 0) return NULL;
	int channels = (int)dec.outputChannels;
	size_t cap = (size_t)rate, frames = 0;
	float *all = malloc(cap * (size_t)channels * sizeof(float));
	for (;;) {
		ma_uint64 got = 0;
		if (!all) break;
		ma_decoder_read_pcm_frames(&dec, all + frames * (size_t)channels, cap - frames, &got);
		if (got == 0) break;
		frames += (size_t)got;
		if (frames < cap) continue;
		cap *= 2;
		float *more = realloc(all, cap * (size_t)channels * sizeof(float));
		if (!more) free(all);
		all = more;
	}
	ma_decoder_uninit(&dec);
	Samples *s = all && frames > 0 && frames <= INT32_MAX ? ionWebSamples(channels, (int)frames, rate) : NULL;
	for (int c = 0; s && c < channels; c++) {
		float *to = channel(s, c);
		for (size_t i = 0; i < frames; i++) to[i] = all[i * (size_t)channels + (size_t)c];
	}
	free(all);
	return s;
}

// Any file miniaudio decodes, at `rate` and in at most two channels; NULL for one it cannot. Safe on any thread.
void *ionWebDecode(void *encoded) {
	Encoded *e = encoded;
	Samples *s = decode(e->bytes, e->size, e->rate);
	free(e);
	return s;
}

// ---- params -----------------------------------------------------------------

static float clamped(const Param *p, float v) { return v < p->min ? p->min : v > p->max ? p->max : v; }

static int isRamp(const Event *e) { return e && (e->kind == LINEAR_RAMP || e->kind == EXPONENTIAL_RAMP); }

static float approach(const Param *p, double frame) {
	return (float)(p->target + ((double)p->fromValue - p->target) * exp(-(frame - p->fromFrame) / p->constant));
}

static Event *nextEvent(const Event *e) { return (Event *)e->item.next; }

static void pass(Context *ctx, Param *p) {
	Event *e = p->events;
	if (e->kind == SET_TARGET) {
		if (p->approaching) p->fromValue = approach(p, e->at);
		p->approaching = !isRamp(nextEvent(e));
		p->target = e->value;
		p->constant = e->constant;
	} else {
		p->approaching = 0;
		p->fromValue = e->value;
	}
	p->fromFrame = e->at;
	p->events = nextEvent(e);
	discard(ctx, &e->item);
}

static float valueAt(Context *ctx, Param *p, double frame) {
	while (p->events && p->events->at <= frame) pass(ctx, p);
	Event *e = p->events;
	if (isRamp(e)) {
		if (p->approaching) {
			p->fromValue = approach(p, frame);
			p->fromFrame = frame;
			p->approaching = 0;
		}
		double part = (frame - p->fromFrame) / (e->at - p->fromFrame);
		if (e->kind == LINEAR_RAMP) return (float)(p->fromValue + ((double)e->value - p->fromValue) * part);
		return p->fromValue * e->value > 0 ? (float)(p->fromValue * pow((double)e->value / p->fromValue, part)) : p->fromValue;
	}
	if (!p->approaching) return p->cut ? p->last : p->fromValue;
	float v = approach(p, frame);
	if (v == p->target) {
		p->approaching = 0;
		p->fromValue = v;
	}
	return v;
}

// A param read once a block ("k-rate") asks for one frame.
static void renderParam(Context *ctx, Param *p, int frames) {
	double first = (double)atomic_load(&ctx->frame);
	p->steady = frames == 1 || (!p->approaching && (!p->events || (!isRamp(p->events) && p->events->at >= first + frames)));
	int count = p->steady ? 1 : frames;
	for (int i = 0; i < count; i++) {
		p->last = valueAt(ctx, p, first + i);
		p->block[i] = clamped(p, p->last);
	}
	atomic_store(&p->shown, p->block[count - 1]);
	atomic_store(&p->seen, p->applied);
}

static float at(const Param *p, int i) { return p->block[p->steady ? 0 : i]; }

static void insert(Context *ctx, Param *p, Event *e) {
	double now = (double)atomic_load(&ctx->frame);
	if (e->at < now) e->at = now;
	if (e->called < now) e->called = now;
	if (isRamp(e) && p->fromFrame == -INFINITY && (!p->events || p->events->at > e->at)) p->fromFrame = e->called;
	p->cut = 0;
	Event **slot = &p->events;
	while (*slot && (*slot)->at <= e->at) slot = (Event **)&(*slot)->item.next;
	e->item.next = (Item *)*slot;
	*slot = e;
}

static void cancel(Context *ctx, Param *p, double from) {
	double now = (double)atomic_load(&ctx->frame);
	if (from < now) from = now;
	if (isRamp(p->events) && p->events->at >= from) p->cut = p->fromFrame + 1.5 * QUANTUM < now;
	Event **slot = &p->events;
	while (*slot && (*slot)->at < from) slot = (Event **)&(*slot)->item.next;
	Event *e = *slot;
	*slot = NULL;
	while (e) {
		Event *next = nextEvent(e);
		discard(ctx, &e->item);
		e = next;
	}
}

// ---- nodes ------------------------------------------------------------------

static void mixInto(Node *to, const Node *from) {
	if (from->outChannels == 0) return;
	if (to->inChannels == 0) {
		memcpy(to->in, from->out, (size_t)from->outChannels * sizeof from->out[0]);
		to->inChannels = from->outChannels;
		return;
	}
	if (to->inChannels < from->outChannels) {
		memcpy(to->in[1], to->in[0], sizeof to->in[0]);
		to->inChannels = 2;
	}
	for (int c = 0; c < to->inChannels; c++) {
		const float *add = from->out[from->outChannels == 1 ? 0 : c];
		for (int i = 0; i < QUANTUM; i++) to->in[c][i] += add[i];
	}
}

static void renderGain(Node *n) {
	n->outChannels = n->inChannels;
	const Param *gain = &n->params[0];
	for (int c = 0; c < n->inChannels; c++) {
		if (gain->steady) for (int i = 0; i < QUANTUM; i++) n->out[c][i] = n->in[c][i] * gain->block[0];
		else for (int i = 0; i < QUANTUM; i++) n->out[c][i] = n->in[c][i] * gain->block[i];
	}
}

// Both panners; a stereo input keeps the channel on the side it is moved to.
static void panFrame(Node *n, int i, float left, float right, int leftHalf, float gain) {
	float l = n->in[0][i], r = n->in[1][i];
	if (n->inChannels == 1) {
		n->out[0][i] = l * left * gain;
		n->out[1][i] = l * right * gain;
	} else if (leftHalf) {
		n->out[0][i] = (l + r * left) * gain;
		n->out[1][i] = r * right * gain;
	} else {
		n->out[0][i] = l * left * gain;
		n->out[1][i] = (r + l * right) * gain;
	}
}

static void renderStereoPanner(Node *n) {
	if (n->inChannels == 0) { n->outChannels = 0; return; }
	n->outChannels = 2;
	double pan = 0;
	float left = 0, right = 0;
	for (int i = 0; i < QUANTUM; i++) {
		if (i == 0 || !n->params[0].steady) {
			pan = at(&n->params[0], i);
			double x = n->inChannels == 1 ? (pan + 1) / 2 : pan <= 0 ? pan + 1 : pan;
			left = (float)cos(x * PI / 2);
			right = (float)sin(x * PI / 2);
		}
		panFrame(n, i, left, right, pan <= 0, 1);
	}
}

typedef struct { double x, y, z; } Vec;

static Vec vecAt(const Param *p, int i) { return (Vec){ at(&p[0], i), at(&p[1], i), at(&p[2], i) }; }
static Vec minus(Vec a, Vec b) { return (Vec){ a.x - b.x, a.y - b.y, a.z - b.z }; }
static Vec scaled(Vec a, double k) { return (Vec){ a.x * k, a.y * k, a.z * k }; }
static Vec cross(Vec a, Vec b) { return (Vec){ a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x }; }
static double dot(Vec a, Vec b) { return a.x * b.x + a.y * b.y + a.z * b.z; }
static double size(Vec a) { return sqrt(dot(a, a)); }
static Vec unit(Vec a) { double s = size(a); return s > 0 ? scaled(a, 1 / s) : a; }
static double degrees(double cosine) { return 180 * acos(fmax(-1, fmin(1, cosine))) / PI; }

static double azimuth(Vec toSource, Vec forward, Vec up) {
	Vec right = cross(forward, up);
	if (size(toSource) == 0 || size(right) == 0) return 0;
	Vec r = unit(right), f = unit(forward), u = cross(r, f), s = unit(toSource);
	Vec flat = unit(minus(s, scaled(u, dot(s, u))));
	double a = degrees(dot(flat, r));
	if (dot(flat, f) < 0) a = 360 - a;
	return a <= 270 ? 90 - a : 450 - a;
}

static double distanceGain(const Node *n, double distance) {
	double ref = n->fields[REF_DISTANCE], max = n->fields[MAX_DISTANCE], rolloff = fmax(0, n->fields[ROLLOFF]);
	switch ((int)n->fields[DISTANCE_MODEL]) {
	case LINEAR: {
		double near = fmin(ref, max), far = fmax(ref, max);
		rolloff = fmin(1, rolloff);
		return near == far ? 1 - rolloff : 1 - rolloff * (fmax(near, fmin(far, distance)) - near) / (far - near);
	}
	case EXPONENTIAL: return ref == 0 ? 0 : pow(fmax(distance, ref) / ref, -rolloff);
	default: return ref == 0 ? 0 : ref / (ref + rolloff * (fmax(distance, ref) - ref));
	}
}

static double coneGain(const Node *n, Vec toSource, Vec orientation) {
	double inner = fabs(n->fields[CONE_INNER]) / 2, outer = fabs(n->fields[CONE_OUTER]) / 2, outerGain = n->fields[CONE_OUTER_GAIN];
	if (size(orientation) == 0 || (inner == 180 && outer == 180)) return 1;
	double angle = degrees(-dot(unit(toSource), unit(orientation)));
	if (angle <= inner) return 1;
	if (angle >= outer) return outerGain;
	double x = (angle - inner) / (outer - inner);
	return 1 - x + outerGain * x;
}

static void renderPanner(Context *ctx, Node *n) {
	if (n->inChannels == 0) { n->outChannels = 0; return; }
	n->outChannels = 2;
	const Param *ears = ctx->listener->params;
	int steady = 1;
	for (int k = 0; k < n->paramCount; k++) steady &= n->params[k].steady;
	for (int k = 0; k < ctx->listener->paramCount; k++) steady &= ears[k].steady;
	double a = 0;
	float gain = 1, left = 0, right = 0;
	for (int i = 0; i < QUANTUM; i++) {
		if (i == 0 || !steady) {
			Vec toSource = minus(vecAt(&n->params[0], i), vecAt(&ears[POSITION_X], i));
			a = azimuth(toSource, vecAt(&ears[FORWARD_X], i), vecAt(&ears[UP_X], i));
			if (a < -90) a = -180 - a;
			else if (a > 90) a = 180 - a;
			double x = n->inChannels == 1 ? (a + 90) / 180 : a <= 0 ? (a + 90) / 90 : a / 90;
			left = (float)cos(x * PI / 2);
			right = (float)sin(x * PI / 2);
			gain = (float)(distanceGain(n, size(toSource)) * coneGain(n, toSource, vecAt(&n->params[3], i)));
		}
		panFrame(n, i, left, right, a <= 0, gain);
	}
}

static float between(const Samples *s, int c, double at, int looping, double loopStart, double loopEnd) {
	const float *data = channel(s, c);
	int i = (int)at, next = i + 1;
	double part = at - i;
	if (part == 0) return data[i];
	if (looping && i < loopEnd && next >= loopEnd) {
		next = (int)(loopStart + fmod(at + 1 - loopStart, loopEnd - loopStart));
	} else if (next >= s->frames) {
		return i == 0 ? data[i] : (float)(data[i] + ((double)data[i] - data[i - 1]) * part);
	}
	return (float)((1 - part) * data[i] + part * data[next]);
}

static void finish(Node *n) {
	n->scheduled = 0;
	atomic_store(&n->ended, 1);
	ionWebEndsTell();
}

static void renderSource(Context *ctx, Node *n) {
	n->outChannels = 0;
	double first = (double)atomic_load(&ctx->frame);
	if (!n->scheduled) return;
	if (n->stop <= first) { finish(n); return; }
	if (n->start >= first + QUANTUM) return;
	const Samples *s = n->samples;
	if (!s || s->frames == 0) { finish(n); return; }

	double step = (double)n->params[0].block[0] * pow(2, n->params[1].block[0] / 1200) * s->rate / ctx->rate;
	int looping = n->fields[LOOP] != 0;
	double loopStart = n->fields[LOOP_START] * s->rate, loopEnd = fmin(n->fields[LOOP_END] * s->rate, s->frames);
	if (!(loopStart >= 0 && loopEnd > 0 && loopStart < loopEnd)) { loopStart = 0; loopEnd = s->frames; }
	if (!looping) n->entered = 0;
	double span = loopEnd - loopStart, duration = n->duration * s->rate;

	n->outChannels = s->channels;
	memset(n->out, 0, (size_t)s->channels * sizeof n->out[0]);
	int i = n->start > first ? (int)ceil(n->start - first) : 0;
	while (i < QUANTUM) {
		double now = first + i;
		if (now >= n->stop || n->elapsed >= duration) { finish(n); return; }
		if (!n->begun) {
			n->at = fmin(n->offset * s->rate, s->frames);
			if (looping && step >= 0 && n->at >= loopEnd) n->at = loopEnd;
			if (looping && step < 0 && n->at < loopStart) n->at = loopStart;
			n->entered = looping && n->at < loopEnd && n->at >= loopStart;
			n->at += (now - n->start) * step;
			n->elapsed = (now - n->start) * fabs(step);
			n->begun = 1;
		}
		if (looping) {
			if (step >= 0 ? n->at >= loopStart : n->at < loopEnd) n->entered = 1;
			if (n->entered && n->at >= loopEnd) n->at = loopStart + fmod(n->at - loopStart, span);
			if (n->entered && n->at < loopStart) n->at = loopEnd - fmod(loopStart - n->at, span);
			if (n->entered && n->at >= loopEnd) n->at = loopStart;
		}
		if (n->at < 0 || n->at >= s->frames) {
			if (!looping && (n->at < 0 ? step <= 0 : step >= 0)) { finish(n); return; }
			n->at += step;
			n->elapsed += fabs(step);
			i++;
			continue;
		}
		int run = 1;
		if (step == 1 && n->at == floor(n->at) && loopEnd == floor(loopEnd) && loopStart == floor(loopStart)) {
			double room = fmin((looping && n->at < loopEnd ? loopEnd : s->frames) - n->at, QUANTUM - i);
			room = fmin(room, fmin(ceil(n->stop - now), ceil(duration - n->elapsed)));
			run = (int)room;
			for (int c = 0; c < s->channels; c++) memcpy(&n->out[c][i], channel(s, c) + (size_t)n->at, (size_t)run * sizeof(float));
		} else {
			for (int c = 0; c < s->channels; c++) n->out[c][i] = between(s, c, n->at, looping, loopStart, loopEnd);
		}
		n->at += step * run;
		n->elapsed += fabs(step) * run;
		i += run;
	}
	if (first + QUANTUM >= n->stop || n->elapsed >= duration || (!looping && (step > 0 ? n->at >= s->frames : step < 0 && n->at < 0))) finish(n);
}

static void keepNewest(Context *ctx, Node *n) {
	unsigned long long first = atomic_load(&ctx->frame);
	for (int i = 0; i < QUANTUM; i++) {
		float v = n->inChannels == 0 ? 0 : n->inChannels == 1 ? n->in[0][i] : 0.5f * (n->in[0][i] + n->in[1][i]);
		atomic_store_explicit(&n->newest[(first + (unsigned)i) % NEWEST], v, memory_order_relaxed);
	}
}

static void renderAnalyser(Node *n) {
	n->outChannels = n->inChannels;
	memcpy(n->out, n->in, sizeof n->in);
}

static void renderMedia(Context *ctx, Node *n) {
	n->outChannels = n->media ? ionMediaRender(n->media, n->out, ctx->length > 0) : 0;
	n->scheduled = n->media && ionMediaPlaying(n->media);
}

static void renderDestination(Context *ctx, Node *n) {
	if (n->inChannels == 0) memset(ctx->block, 0, sizeof ctx->block);
	else if (n->inChannels == 1) for (int c = 0; c < ctx->channels; c++) memcpy(ctx->block[c], n->in[0], sizeof n->in[0]);
	else if (ctx->channels == 2) memcpy(ctx->block, n->in, sizeof n->in);
	else for (int i = 0; i < QUANTUM; i++) ctx->block[0][i] = 0.5f * (n->in[0][i] + n->in[1][i]);
}

// ---- the graph ----------------------------------------------------------------

enum { UNSEEN, VISITING, VISITED };

// A cycle is silent: only a DelayNode may close one, and there is none yet.
static void visit(Context *ctx, Node *n, Node *caller) {
	if (n->mark == VISITING) {
		for (Node *c = caller; ; c = c->caller) {
			c->muted = 1;
			if (c == n) return;
		}
	}
	if (n->mark == VISITED) return;
	n->mark = VISITING;
	n->caller = caller;
	for (Edge *e = n->outs; e; e = e->next) visit(ctx, e->to, n);
	n->mark = VISITED;
	n->ordered = ctx->order;
	ctx->order = n;
}

static void orderNodes(Context *ctx) {
	for (Node *n = ctx->nodes; n; n = n->next) n->mark = UNSEEN, n->muted = 0;
	ctx->order = NULL;
	for (Node *n = ctx->nodes; n; n = n->next) visit(ctx, n, NULL);
	ctx->reorder = 0;
}

static void unlinkEdge(Context *ctx, Edge **slot) {
	Edge *e = *slot;
	*slot = e->next;
	e->to->fed--;
	discard(ctx, &e->item);
}

static void removeGone(Context *ctx) {
	Node **slot = &ctx->order;
	while (*slot) if ((*slot)->gone) *slot = (*slot)->ordered; else slot = &(*slot)->ordered;
	slot = &ctx->nodes;
	while (*slot) {
		Node *n = *slot;
		if (!n->gone) { slot = &n->next; continue; }
		*slot = n->next;
		discard(ctx, &n->item);
	}
	ctx->anyGone = 0;
}

static void runMessages(Context *ctx) {
	Item *newest = atomic_exchange(&ctx->messages, NULL), *oldest = NULL;
	while (newest) {
		Item *next = newest->next;
		newest->next = oldest;
		oldest = newest;
		newest = next;
	}
	while (oldest) {
		Message *m = (Message *)oldest;
		oldest = oldest->next;
		m->run(ctx, m);
		discard(ctx, &m->item);
	}
}

static void renderBlock(Context *ctx) {
	runMessages(ctx);
	if (atomic_load(&ctx->state) != RUNNING) {
		memset(ctx->block, 0, sizeof ctx->block);
		return;
	}
	if (ctx->reorder) orderNodes(ctx);
	for (int k = 0; k < ctx->listener->paramCount; k++) renderParam(ctx, &ctx->listener->params[k], QUANTUM);
	for (Node *n = ctx->order; n; n = n->ordered) {
		if (n != ctx->listener) for (int k = 0; k < n->paramCount; k++) renderParam(ctx, &n->params[k], n->kind == SOURCE ? 1 : QUANTUM);
		n->outChannels = 0;
		if (n->kind == ANALYSER) keepNewest(ctx, n);
		if (!n->muted) switch (n->kind) {
		case SOURCE: renderSource(ctx, n); break;
		case MEDIA: renderMedia(ctx, n); break;
		case GAIN: renderGain(n); break;
		case ANALYSER: renderAnalyser(n); break;
		case PANNER: renderPanner(ctx, n); break;
		case STEREO_PANNER: renderStereoPanner(n); break;
		case DESTINATION: renderDestination(ctx, n); break;
		}
		n->inChannels = 0;
		for (Edge *e = n->outs; e; e = e->next) mixInto(e->to, n);
		if (!n->letGo || n->fed > 0 || n->scheduled) continue;
		while (n->outs) unlinkEdge(ctx, &n->outs);
		n->gone = ctx->anyGone = 1;
	}
	if (ctx->anyGone) removeGone(ctx);
	atomic_fetch_add(&ctx->frame, QUANTUM);
}

// ---- messages -----------------------------------------------------------------

static void dropMessage(Item *item) {
	Message *m = (Message *)item;
	ionWebSamplesDrop(m->samples);
	if (m->media) ionMediaRelease(m->media);
	free(m);
}

static Message *message(Node *node, void (*run)(Context *, Message *)) {
	Message *m = calloc(1, sizeof *m);
	if (!m) abort();
	m->item.drop = dropMessage;
	m->run = run;
	m->node = node;
	return m;
}

static ma_spinlock g_lock;

// Nothing renders a context that is not running, so its messages run here instead of piling up.
static void send(Context *ctx, Message *m) {
	push(&ctx->messages, &m->item);
	if (atomic_load(&ctx->state) != RUNNING) {
		ma_spinlock_lock(&g_lock);
		if (atomic_load(&ctx->state) != RUNNING) runMessages(ctx);
		ma_spinlock_unlock(&g_lock);
	}
	emptyTrash(ctx);
}

static void runAdd(Context *ctx, Message *m) {
	m->node->next = ctx->nodes;
	ctx->nodes = m->node;
	ctx->reorder = 1;
}

static void runLetGo(Context *ctx, Message *m) { (void)ctx; m->node->letGo = 1; }

static void runConnect(Context *ctx, Message *m) {
	m->edge->next = m->node->outs;
	m->node->outs = m->edge;
	m->to->fed++;
	ctx->reorder = 1;
}

static void runDisconnect(Context *ctx, Message *m) {
	Edge **slot = &m->node->outs;
	while (*slot) if (!m->to || (*slot)->to == m->to) unlinkEdge(ctx, slot); else slot = &(*slot)->next;
	ctx->reorder = 1;
}

static void runEvent(Context *ctx, Message *m) {
	if (m->event->kind == CANCEL) {
		cancel(ctx, m->param, m->event->at);
		discard(ctx, &m->event->item);
	} else {
		insert(ctx, m->param, m->event);
	}
	m->param->applied = (unsigned)m->index;
}

static void runField(Context *ctx, Message *m) { (void)ctx; m->node->fields[m->index] = m->a; }

static void runSamples(Context *ctx, Message *m) {
	(void)ctx;
	Samples *before = m->node->samples;
	m->node->samples = m->samples;
	m->samples = before;
}

static void runMedia(Context *ctx, Message *m) {
	(void)ctx;
	Media *before = m->node->media;
	m->node->media = m->media;
	m->media = before;
}

static void runStart(Context *ctx, Message *m) {
	Node *n = m->node;
	n->start = fmax(m->a, (double)atomic_load(&ctx->frame));
	n->offset = m->b;
	n->duration = m->c;
	n->scheduled = 1;
}

static void runStop(Context *ctx, Message *m) { (void)ctx; m->node->stop = m->a; }

// ---- the control thread -----------------------------------------------------

static Context *g_contexts;
static atomic_uint g_silent;
static double g_passed;

// 3 / 44100 * 44100 is not 3: a time this close to a frame means that frame.
static double toFrames(const Context *ctx, double seconds) {
	double frames = seconds * ctx->rate, whole = round(frames);
	return fabs(frames - whole) < 1e-5 ? whole : frames;
}

static void dropNode(Item *item) {
	Node *n = (Node *)item;
	ionWebSamplesDrop(n->samples);
	if (n->media) ionMediaRelease(n->media);
	free(n->newest);
	free(n->to);
	free(n);
}

static Node *makeNode(Context *ctx, int kind, int params) {
	Node *n = calloc(1, sizeof *n + (size_t)params * sizeof(Param));
	if (!n) abort();
	n->item.drop = dropNode;
	n->ctx = ctx;
	n->kind = kind;
	n->stop = INFINITY;
	n->id = ++ctx->lastId;
	n->paramCount = params;
	if (kind == ANALYSER && !(n->newest = calloc(NEWEST, sizeof *n->newest))) abort();
	n->fields[DISTANCE_MODEL] = INVERSE;
	n->fields[REF_DISTANCE] = 1;
	n->fields[MAX_DISTANCE] = 10000;
	n->fields[ROLLOFF] = 1;
	n->fields[CONE_INNER] = n->fields[CONE_OUTER] = 360;
	send(ctx, message(n, runAdd));
	return n;
}

static void initParam(Param *p, float value, float limit) {
	p->min = -limit;
	p->max = limit;
	p->fromValue = p->set = value;
	p->fromFrame = -INFINITY;
	atomic_init(&p->shown, value);
}

#define MOST 3.4028234663852886e38f

static Context *makeContext(int channels, double rate) {
	Context *ctx = calloc(1, sizeof *ctx);
	if (!ctx) abort();
	ctx->channels = channels;
	ctx->rate = rate;
	ctx->read = QUANTUM;
	ctx->destination = makeNode(ctx, DESTINATION, 0);
	ctx->listener = makeNode(ctx, LISTENER, 9);
	for (int i = 0; i < 9; i++) initParam(&ctx->listener->params[i], i == FORWARD_Z ? -1 : i == UP_Y ? 1 : 0, MOST);
	return ctx;
}

static void freeContext(Context *ctx) {
	runMessages(ctx);
	emptyTrash(ctx);
	for (Node *n = ctx->nodes; n; n = n->next) {
		while (n->outs) { Edge *e = n->outs; n->outs = e->next; free(e); }
		for (int k = 0; k < n->paramCount; k++) while (n->params[k].events) {
			Event *e = n->params[k].events;
			n->params[k].events = nextEvent(e);
			free(e);
		}
	}
	while (ctx->nodes) { Node *n = ctx->nodes; ctx->nodes = n->next; dropNode(&n->item); }
	free(ctx);
}

static void detach(Context *ctx) {
	ma_spinlock_lock(&g_lock);
	Context **slot = &g_contexts;
	while (*slot && *slot != ctx) slot = &(*slot)->next;
	if (*slot) *slot = ctx->next;
	ma_spinlock_unlock(&g_lock);
}

static void mixBlock(const Context *ctx, float *stereo, int from, int frames) {
	for (int i = 0; i < frames; i++) {
		stereo[i * 2] += ctx->block[0][from + i];
		stereo[i * 2 + 1] += ctx->block[1][from + i];
	}
}

static int silentBlock(const Context *ctx) {
	for (int i = 0; i < QUANTUM; i++) if (ctx->block[0][i] != 0 || ctx->block[1][i] != 0) return 0;
	return 1;
}

static void mixContexts(float *stereo, unsigned frames) {
	int silent = 1;
	ma_spinlock_lock(&g_lock);
	for (Context *ctx = g_contexts; ctx; ctx = ctx->next) {
		for (unsigned done = 0; done < frames;) {
			if (ctx->read == QUANTUM) {
				renderBlock(ctx);
				ctx->read = 0;
			}
			silent &= silentBlock(ctx);
			unsigned count = (unsigned)(QUANTUM - ctx->read) < frames - done ? (unsigned)(QUANTUM - ctx->read) : frames - done;
			mixBlock(ctx, stereo + done * 2, ctx->read, (int)count);
			ctx->read += (int)count;
			done += count;
		}
	}
	ma_spinlock_unlock(&g_lock);
	if (silent) atomic_fetch_add(&g_silent, frames);
	else atomic_store(&g_silent, 0);
	g_passed = ionAudioClock();
}

static int anyRunning(void) {
	int any = 0;
	ma_spinlock_lock(&g_lock);
	for (Context *ctx = g_contexts; ctx; ctx = ctx->next) any |= atomic_load(&ctx->state) == RUNNING;
	ma_spinlock_unlock(&g_lock);
	return any;
}

static int anyHeard(void) { return atomic_load(&g_silent) < SILENT_FRAMES && anyRunning(); }

static void passTime(int keep) {
	double now = ionAudioClock();
	int blocks = (int)((now - g_passed) * ION_AUDIO_RATE / QUANTUM);
	g_passed += (double)blocks * QUANTUM / ION_AUDIO_RATE;
	ma_spinlock_lock(&g_lock);
	for (int b = 0; b < blocks; b++) {
		int heard = 0;
		for (Context *ctx = g_contexts; ctx; ctx = ctx->next) {
			if (ctx->read == QUANTUM) renderBlock(ctx);
			heard |= !silentBlock(ctx);
			ctx->read = keep && heard ? 0 : QUANTUM;
		}
		if (keep && heard) {
			atomic_store(&g_silent, 0);
			break;
		}
	}
	ma_spinlock_unlock(&g_lock);
}

static int g_error;

static void restTime(void) { g_passed = ionAudioClock(); }

// Plays on Ion's device from now on, whatever becomes of the handle, until it is closed.
void *ionWebContext(void) {
	static const IonAudioGraph graph = { anyHeard, anyRunning, mixContexts, passTime, restTime };
	static int started;
	if (!started) {
		g_error = ionAudioSetGraph(&graph);
		if (g_error) return NULL;
		started = 1;
	}
	Context *ctx = makeContext(2, ION_AUDIO_RATE);
	atomic_store(&ctx->state, RUNNING);
	ma_spinlock_lock(&g_lock);
	ctx->next = g_contexts;
	g_contexts = ctx;
	ma_spinlock_unlock(&g_lock);
	atomic_store(&g_silent, 0);
	ionAudioWake();
	return ctx;
}

int ionWebContextError(void) { return g_error; }

void *ionWebOffline(int channels, int length, double rate) {
	Context *ctx = makeContext(channels, rate);
	ctx->length = length;
	return ctx;
}

// An offline context's frames up to `until` into its samples. Safe on any thread.
void ionWebRender(void *context, void *samples, int until) {
	Context *ctx = context;
	ma_spinlock_lock(&g_lock);
	atomic_store(&ctx->state, RUNNING);
	ma_spinlock_unlock(&g_lock);
	for (int done = (int)atomic_load(&ctx->frame); done < until; done += QUANTUM) {
		renderBlock(ctx);
		int count = ctx->length - done < QUANTUM ? ctx->length - done : QUANTUM;
		for (int c = 0; c < ctx->channels; c++) memcpy(channel(samples, c) + done, ctx->block[c], (size_t)count * sizeof(float));
	}
	atomic_store(&ctx->state, until < ctx->length ? SUSPENDED : CLOSED);
	ionWebEndsTell();
}

double ionWebTime(void *context) { return (double)atomic_load(&((Context *)context)->frame) / ((Context *)context)->rate; }
double ionWebRate(void *context) { return ((Context *)context)->rate; }

int ionWebState(void *context) {
	Context *ctx = context;
	int state = atomic_load(&ctx->state);
	return state == RUNNING && ctx->length == 0 && ionAudioHeld() ? INTERRUPTED : state;
}

void ionWebSetState(void *context, int state) {
	Context *ctx = context;
	atomic_store(&ctx->state, state);
	if (state == CLOSED) {
		detach(ctx);
		ionWebEndsTell();
	}
	if (state != RUNNING) return;
	atomic_store(&g_silent, 0);
	ionAudioWake();
}

void *ionWebDestination(void *context) { return ((Context *)context)->destination; }
void *ionWebListener(void *context) { return ((Context *)context)->listener; }

// After every handle to its nodes. A context not closed plays on without them, as in a browser.
void ionWebContextDrop(void *context) {
	Context *ctx = context;
	if (ctx->length > 0 || atomic_load(&ctx->state) == CLOSED) freeContext(ctx);
}

void *ionWebNode(void *context, int kind) {
	Context *ctx = context;
	Node *n = makeNode(ctx, kind, kind == PANNER ? 6 : kind == SOURCE ? 2 : kind == MEDIA || kind == ANALYSER ? 0 : 1);
	if (kind == PANNER) for (int i = 0; i < 6; i++) initParam(&n->params[i], i == 3 ? 1 : 0, MOST);
	else if (kind != MEDIA && kind != ANALYSER) initParam(&n->params[0], kind == STEREO_PANNER ? 0 : 1, kind == STEREO_PANNER ? 1 : MOST);
	if (kind == SOURCE) initParam(&n->params[1], 0, MOST);
	return n;
}

void ionWebNodeDrop(void *node) {
	Node *n = node;
	send(n->ctx, message(n, runLetGo));
}

// 0 when the two belong to different contexts.
int ionWebConnect(void *from, void *to) {
	Node *a = from, *b = to;
	if (a->ctx != b->ctx) return 0;
	for (int i = 0; i < a->toCount; i++) if (a->to[i] == b->id) return 1;
	if (a->toCount == a->toCap) {
		a->toCap = a->toCap ? a->toCap * 2 : 4;
		a->to = realloc(a->to, (size_t)a->toCap * sizeof *a->to);
		if (!a->to) abort();
	}
	a->to[a->toCount++] = b->id;
	Message *m = message(a, runConnect);
	m->to = b;
	m->edge = calloc(1, sizeof *m->edge);
	if (!m->edge) abort();
	m->edge->item.drop = dropPlain;
	m->edge->to = b;
	send(a->ctx, m);
	return 1;
}

// From every node when `to` is NULL; 0 when the two are not connected.
int ionWebDisconnect(void *from, void *to) {
	Node *a = from, *b = to;
	int kept = 0;
	for (int i = 0; b && i < a->toCount; i++) if (a->to[i] != b->id) a->to[kept++] = a->to[i];
	if (b && kept == a->toCount) return 0;
	a->toCount = kept;
	Message *m = message(a, runDisconnect);
	m->to = b;
	send(a->ctx, m);
	return 1;
}

void ionWebParam(void *node, int param, int kind, double value, double time, double constant) {
	Node *n = node;
	Param *p = &n->params[param];
	Event *e = calloc(1, sizeof *e);
	if (!e) abort();
	e->item.drop = dropPlain;
	e->kind = kind == SET_TARGET && constant == 0 ? SET_VALUE : kind;
	e->value = (float)value;
	e->at = toFrames(n->ctx, time);
	e->called = (double)atomic_load(&n->ctx->frame);
	e->constant = constant * n->ctx->rate;
	Message *m = message(n, runEvent);
	m->param = p;
	m->event = e;
	m->index = (int)++p->sent;
	send(n->ctx, m);
}

// `value = v`: read back at once, whenever the render thread gets to it.
void ionWebParamSet(void *node, int param, double value) {
	Node *n = node;
	Param *p = &n->params[param];
	ionWebParam(node, param, SET_VALUE, value, ionWebTime(n->ctx), 0);
	p->set = clamped(p, (float)value);
	p->setAs = p->sent;
}

double ionWebParamValue(void *node, int param) {
	Param *p = &((Node *)node)->params[param];
	return (int)(p->setAs - atomic_load(&p->seen)) > 0 ? p->set : atomic_load(&p->shown);
}

void ionWebField(void *node, int field, double value) {
	Message *m = message(node, runField);
	m->index = field;
	m->a = value;
	send(m->node->ctx, m);
}

void ionWebSourceSamples(void *node, void *samples) {
	Message *m = message(node, runSamples);
	m->samples = hold(samples);
	send(m->node->ctx, m);
}

static void setMedia(Node *node, Media *media) {
	Message *m = message(node, runMedia);
	m->media = media;
	if (media) ionMediaHold(media);
	send(node->ctx, m);
}

void *ionWebMediaNode(void *context, void *media) {
	Node *n = ionWebNode(context, MEDIA);
	setMedia(n, media);
	return n;
}

void ionWebMediaClose(void *media, void *node) {
	ionWebMediaPause(media);
	if (node) setMedia(node, NULL);
}

// A negative duration plays to the end.
void ionWebSourceStart(void *node, double when, double offset, double duration) {
	Message *m = message(node, runStart);
	m->a = toFrames(m->node->ctx, when);
	m->b = offset;
	m->c = duration < 0 ? INFINITY : duration;
	send(m->node->ctx, m);
}

void ionWebSourceStop(void *node, double when) {
	Message *m = message(node, runStop);
	m->a = toFrames(m->node->ctx, when);
	send(m->node->ctx, m);
}

void ionWebNewest(void *node, int size, float *into, int count) {
	Node *n = node;
	unsigned long long first = atomic_load(&n->ctx->frame) - (unsigned)size;
	for (int i = 0; i < count; i++) into[i] = atomic_load_explicit(&n->newest[(first + (unsigned)i) % NEWEST], memory_order_relaxed);
}

int ionWebSourceEnded(void *node) { return atomic_load(&((Node *)node)->ended); }
