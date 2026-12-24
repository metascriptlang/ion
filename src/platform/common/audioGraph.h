#ifndef ION_AUDIO_GRAPH_H
#define ION_AUDIO_GRAPH_H

// What audio.c's device plays besides its own sounds: the Web Audio graph (webAudio.c), there only in a
// program that uses it. All but `wanted` and `running` run on the device thread, or on the thread that opens
// the device while there is none.

#define ION_AUDIO_RATE 48000

typedef struct {
	int  (*wanted)(void);                      // there is something to hear, so the device is to be open
	int  (*running)(void);                     // its time goes on, with a device or without
	void (*mix)(float *stereo, unsigned frames);   // adds to what is there
	void (*passTime)(int keep);                // without a device, up to now; with `keep` it stops before the first block to be heard
	void (*restTime)(void);                    // time stood still until now
} IonAudioGraph;

// Starts the thread that opens the device; 0 or a miniaudio error.
int  ionAudioSetGraph(const IonAudioGraph *graph);
void ionAudioWake(void);
int  ionAudioHeld(void);
double ionAudioClock(void);   // seconds, from ionAudioSetGraph on
int  ionAudioThread(void (*run)(void));   // one that never ends; 0 or a miniaudio error
void ionAudioSleep(int ms);

#endif
