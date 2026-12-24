#ifndef ION_WEB_AUDIO_MEDIA_H
#define ION_WEB_AUDIO_MEDIA_H

#include "../../../vendor/miniaudio/miniaudio.h"
#include <stdint.h>

// A file decoded while it plays, for webAudio.c's graph.

#define ION_WEB_QUANTUM 128

typedef struct Media Media;

void ionMediaHold(Media *m);
void ionMediaRelease(Media *m);
int  ionMediaPlaying(const Media *m);
// The render thread's: the next quantum, and its channels, 0 for silence. An offline graph is ahead of any
// decoder, so with `wait` it waits for one instead of leaving a hole.
int  ionMediaRender(Media *m, float out[2][ION_WEB_QUANTUM], int wait);

// A decoder of 32-bit floats in one or two channels, at `rate` or at the file's own when that is 0; 0 or a
// miniaudio error.
int  ionMediaDecoder(const uint8_t *bytes, int size, double rate, ma_decoder *decoder);

#endif
