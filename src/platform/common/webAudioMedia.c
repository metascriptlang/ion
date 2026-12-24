// The streamed source of webAudio.c: a file's bytes decoded about two thirds of a second ahead of what is
// heard, on one thread for all of them, as miniaudio's resource manager has one for its streams.
//
// What is decoded always runs on from the file's end into its start, before its rate is converted, so a loop
// has no seam; whether the file starts over or ends is settled when the seam is played, so `loop` may change
// until then. A seek is a number: what was decoded before it carries an older one and is dropped.

#include "audioGraph.h"
#include "webAudioMedia.h"
#include "../bridge.h"
#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

#define QUANTUM ION_WEB_QUANTUM
#define BLOCKS 256
#define BLOCKS_A_TURN 32
#define FILE_FRAMES 512
#define LOWEST_RATE 3000   // of the standard; the converter's filter blows up far below it

typedef struct {
	float data[2][QUANTUM];
	unsigned seek;
	int seam;         // frames before the file starts over, or -1
	double end;       // seconds of the file
} Block;

struct Media {
	Media *next;
	atomic_int refs;
	int size;
	uint8_t *bytes;
	ma_decoder decoder;        // at the file's own rate
	ma_resampler resampler;
	int channels;
	ma_uint32 fileRate;
	_Atomic double duration;   // NaN until it is open
	atomic_int error;
	atomic_int loop;

	// A play is a number, 0 while it is paused; it has ended once the render thread says that number.
	unsigned plays;
	atomic_uint play, ended;

	_Atomic double target;     // of the seek numbered `asked`
	atomic_uint asked, heardSeek;
	_Atomic double heard;      // the time reached, after the seek numbered `heardSeek`

	unsigned decodedSeek;      // the decoding thread's, as `at` is
	ma_uint64 at;              // frames of the file
	Block *blocks;
	atomic_uint written, read;
};

static ma_event g_wake;
static _Atomic(Media *) g_opened;

int ionMediaDecoder(const uint8_t *bytes, int size, double rate, ma_decoder *decoder) {
	ma_decoder_config cfg = ma_decoder_config_init(ma_format_f32, 0, (ma_uint32)rate);
	ma_result r = ma_decoder_init_memory(bytes, (size_t)size, &cfg, decoder);
	if (r == MA_SUCCESS && decoder->outputChannels > 2) {
		ma_decoder_uninit(decoder);
		cfg.channels = 2;
		r = ma_decoder_init_memory(bytes, (size_t)size, &cfg, decoder);
	}
	if (r != MA_SUCCESS) return (int)r;
	ma_uint32 own = 0;
	ma_data_source_get_data_format(decoder->pBackend, NULL, NULL, &own, NULL, 0);
	if (own >= LOWEST_RATE) return 0;
	ma_decoder_uninit(decoder);
	return (int)MA_FORMAT_NOT_SUPPORTED;
}

void ionMediaHold(Media *m) { atomic_fetch_add(&m->refs, 1); }

void ionMediaRelease(Media *m) {
	int left = atomic_fetch_sub(&m->refs, 1) - 1;
	if (left == 1) ma_event_signal(&g_wake);
	if (left > 0) return;
	if (m->blocks) {
		ma_decoder_uninit(&m->decoder);
		ma_resampler_uninit(&m->resampler, NULL);
	}
	free(m->blocks);
	free(m->bytes);
	free(m);
}

// ---- the decoding thread ------------------------------------------------------

// The file's next frames; `seam` is how many come before it starts over, or -1.
static int readFile(Media *m, float *to, int frames, int *seam) {
	ma_uint64 got = 0;
	*seam = -1;
	ma_decoder_read_pcm_frames(&m->decoder, to, (ma_uint64)frames, &got);
	m->at += got;
	if (got == (ma_uint64)frames) return frames;
	*seam = (int)got;
	atomic_store(&m->duration, (double)m->at / m->fileRate);
	ma_decoder_seek_to_pcm_frame(&m->decoder, 0);
	m->at = 0;
	if (got > 0) return (int)got;
	ma_decoder_read_pcm_frames(&m->decoder, to, (ma_uint64)frames, &got);
	m->at = got;
	if (got == 0) memset(to, 0, (size_t)(frames * m->channels) * sizeof(float));
	return got > 0 ? (int)got : frames;
}

static void decodeBlock(Media *m) {
	unsigned written = atomic_load(&m->written);
	Block *b = &m->blocks[written % BLOCKS];
	float mixed[2 * QUANTUM], file[2 * FILE_FRAMES];
	b->seam = -1;
	for (int made = 0; made < QUANTUM;) {
		int seam;
		ma_uint64 out = (ma_uint64)(QUANTUM - made), in = out;
		if (m->fileRate == ION_AUDIO_RATE) {
			out = (ma_uint64)readFile(m, mixed + made * m->channels, (int)in, &seam);
			if (seam >= 0 && b->seam < 0) b->seam = made + seam;
		} else {
			ma_resampler_get_required_input_frame_count(&m->resampler, out, &in);
			in = in > FILE_FRAMES ? FILE_FRAMES : in;
			seam = -1;
			if (in > 0) in = (ma_uint64)readFile(m, file, (int)in, &seam);
			if (seam >= 0 && b->seam < 0) b->seam = made + (int)lround((double)seam * ION_AUDIO_RATE / m->fileRate);
			ma_resampler_process_pcm_frames(&m->resampler, file, &in, mixed + made * m->channels, &out);
		}
		made += (int)out;
	}
	if (b->seam > QUANTUM) b->seam = QUANTUM;
	for (int c = 0; c < m->channels; c++) for (int i = 0; i < QUANTUM; i++) b->data[c][i] = mixed[i * m->channels + c];
	b->end = (double)m->at / m->fileRate;
	b->seek = m->decodedSeek;
	atomic_store(&m->written, written + 1);
}

// From the start each time: dr_mp3 going forward lands early by the silence an encoder puts before the sound.
static void seekFile(Media *m) {
	m->at = (ma_uint64)llround(fmin(atomic_load(&m->target), atomic_load(&m->duration)) * m->fileRate);
	ma_decoder_seek_to_pcm_frame(&m->decoder, 0);
	ma_decoder_seek_to_pcm_frame(&m->decoder, m->at);
	ma_resampler_reset(&m->resampler);
}

// Whether there was something to decode.
static int fill(Media *m) {
	unsigned asked = atomic_load(&m->asked);
	if (asked != m->decodedSeek) {
		seekFile(m);
		m->decodedSeek = asked;
	}
	int count = 0;
	while (count < BLOCKS_A_TURN && atomic_load(&m->written) - atomic_load(&m->read) < BLOCKS) {
		decodeBlock(m);
		count++;
	}
	return count;
}

static void decodeAll(void) {
	Media *all = NULL;
	for (;;) {
		ma_event_wait(&g_wake);
		for (int busy = 1; busy;) {
			busy = 0;
			for (Media *m = atomic_exchange(&g_opened, NULL); m;) {
				Media *next = m->next;
				m->next = all;
				all = m;
				m = next;
			}
			for (Media **slot = &all; *slot;) {
				Media *m = *slot;
				if (atomic_load(&m->refs) == 1) {
					*slot = m->next;
					ionMediaRelease(m);
					continue;
				}
				busy |= fill(m);
				slot = &m->next;
			}
		}
	}
}

// ---- the render thread --------------------------------------------------------

int ionMediaPlaying(const Media *m) {
	unsigned play = atomic_load(&m->play);
	return play != 0 && play != atomic_load(&m->ended);
}

int ionMediaRender(Media *m, float out[2][QUANTUM], int wait) {
	for (;;) {
		unsigned play = atomic_load(&m->play), asked = atomic_load(&m->asked);
		unsigned read = atomic_load(&m->read), left = atomic_load(&m->written) - read, stale = 0;
		while (stale < left && (int)(asked - m->blocks[(read + stale) % BLOCKS].seek) > 0) stale++;
		read += stale;
		left -= stale;
		atomic_store(&m->read, read);
		if (stale > 0 || left == BLOCKS / 2) ma_event_signal(&g_wake);
		if (play == 0 || play == atomic_load(&m->ended)) return 0;
		if (left == 0) {
			if (!wait) return 0;
			ionAudioSleep(1);
			continue;
		}
		const Block *b = &m->blocks[read % BLOCKS];
		if (b->seek != asked) continue;
		int ends = b->seam >= 0 && !atomic_load(&m->loop);
		size_t count = (size_t)(ends ? b->seam : QUANTUM);
		for (int c = 0; c < m->channels; c++) {
			memcpy(out[c], b->data[c], count * sizeof(float));
			memset(out[c] + count, 0, (QUANTUM - count) * sizeof(float));
		}
		atomic_store(&m->heard, ends ? atomic_load(&m->duration) : b->end);
		atomic_store(&m->heardSeek, asked);
		atomic_store(&m->read, read + 1);
		if (ends) atomic_store(&m->ended, play);
		return m->channels;
	}
}

// ---- the control thread -------------------------------------------------------

// Plays nothing until it is open; NULL when there is no thread to decode on.
void *ionWebMedia(const uint8_t *bytes, int size) {
	static int started;
	if (!started) {
		if (ma_event_init(&g_wake) != MA_SUCCESS) return NULL;
		if (ionAudioThread(decodeAll) != MA_SUCCESS) { ma_event_uninit(&g_wake); return NULL; }
		started = 1;
	}
	Media *m = calloc(1, sizeof *m);
	if (!m || !(m->bytes = malloc((size_t)size + 1))) abort();
	memcpy(m->bytes, bytes, (size_t)size);
	m->size = size;
	atomic_init(&m->refs, 2);
	atomic_init(&m->duration, NAN);
	return m;
}

// 0, or why these bytes do not play. Once, on any thread: without a length in its header the file is read through.
int ionWebMediaOpen(void *media) {
	Media *m = media;
	int e = ionMediaDecoder(m->bytes, m->size, 0, &m->decoder);
	if (e == 0) {
		m->channels = (int)m->decoder.outputChannels;
		m->fileRate = m->decoder.outputSampleRate;
		ma_resampler_config cfg = ma_resampler_config_init(ma_format_f32, m->decoder.outputChannels, m->fileRate, ION_AUDIO_RATE, ma_resample_algorithm_linear);
		e = (int)ma_resampler_init(&cfg, NULL, &m->resampler);
		if (e != 0) ma_decoder_uninit(&m->decoder);
	}
	if (e != 0) {
		atomic_store(&m->error, e);
		ionMediaRelease(m);
		return e;
	}
	m->blocks = calloc(BLOCKS, sizeof *m->blocks);
	if (!m->blocks) abort();
	ma_uint64 frames = 0;
	ma_decoder_get_length_in_pcm_frames(&m->decoder, &frames);
	atomic_store(&m->duration, frames > 0 ? (double)frames / m->fileRate : INFINITY);
	m->next = atomic_load(&g_opened);
	while (!atomic_compare_exchange_weak(&g_opened, &m->next, m)) {}
	ma_event_signal(&g_wake);
	return 0;
}

int ionWebMediaError(void *media) { return atomic_load(&((Media *)media)->error); }

void ionWebMediaDrop(void *media) { ionMediaRelease(media); }

double ionWebMediaDuration(void *media) { return atomic_load(&((Media *)media)->duration); }

double ionWebMediaTime(void *media) {
	Media *m = media;
	double at = atomic_load(&m->heardSeek) == atomic_load(&m->asked) ? atomic_load(&m->heard) : atomic_load(&m->target);
	return fmin(at, atomic_load(&m->duration));
}

void ionWebMediaSeek(void *media, double seconds) {
	Media *m = media;
	atomic_store(&m->target, fmax(0, seconds));
	atomic_fetch_add(&m->asked, 1);
	ma_event_signal(&g_wake);
}

void ionWebMediaLoop(void *media, int loop) { atomic_store(&((Media *)media)->loop, loop); }

int ionWebMediaState(void *media) {
	Media *m = media;
	return atomic_load(&m->play) == 0 ? 0 : ionMediaPlaying(m) ? 1 : 2;
}

void ionWebMediaPause(void *media) { atomic_store(&((Media *)media)->play, 0); }

// From the start when it stands at its end.
void ionWebMediaPlay(void *media) {
	Media *m = media;
	if (ionMediaPlaying(m)) return;
	if (!atomic_load(&m->loop) && ionWebMediaTime(m) >= atomic_load(&m->duration)) ionWebMediaSeek(m, 0);
	if (++m->plays == 0) m->plays = 1;
	atomic_store(&m->play, m->plays);
}
