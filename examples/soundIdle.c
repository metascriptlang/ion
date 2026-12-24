#include <math.h>
#include <stdio.h>
#include <string.h>
#include "../vendor/miniaudio/miniaudio.h"
#include "soundIdle.h"

#define RATE 48000

int siWriteTone(const char *path, int ms) {
	ma_encoder enc;
	ma_encoder_config cfg = ma_encoder_config_init(ma_encoding_format_wav, ma_format_f32, 2, RATE);
	ma_result r = ma_encoder_init_file(path, &cfg, &enc);
	for (int i = 0; r == MA_SUCCESS && i < RATE / 1000 * ms; i++) {
		float v = (i / 24) % 2 ? 0.5f : -0.5f;
		float frame[2] = { v, v };
		r = ma_encoder_write_pcm_frames(&enc, frame, 1, NULL);
	}
	ma_encoder_uninit(&enc);
	return (int)r;
}

#if defined(__APPLE__)
#include <CoreAudio/CoreAudio.h>
#include <unistd.h>

int siOutputRunning(void) {
	AudioObjectPropertyAddress at = { kAudioHardwarePropertyTranslatePIDToProcessObject, kAudioObjectPropertyScopeGlobal, kAudioObjectPropertyElementMain };
	pid_t pid = getpid();
	AudioObjectID process = kAudioObjectUnknown;
	UInt32 size = sizeof process, running = 0;
	if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &at, sizeof pid, &pid, &size, &process) != noErr) return -1;
	if (process == kAudioObjectUnknown) return 0;
	at.mSelector = kAudioProcessPropertyIsRunningOutput;
	size = sizeof running;
	if (AudioObjectGetPropertyData(process, &at, 0, NULL, &size, &running) != noErr) return -1;
	return running != 0;
}
int siHeardStart(void) { return -1; }
double siHeardMs(void) { return -1; }
void siHeardStop(void) {}

#elif defined(_WIN32)
#define COBJMACROS
#include <windows.h>
#include <initguid.h>
#include <mmdeviceapi.h>
#include <audiopolicy.h>

int siOutputRunning(void) {
	IMMDeviceEnumerator *devices = NULL;
	IMMDevice *device = NULL;
	IAudioSessionManager2 *manager = NULL;
	IAudioSessionEnumerator *sessions = NULL;
	int count = 0, running = -1;
	CoInitializeEx(NULL, COINIT_MULTITHREADED);
	if (SUCCEEDED(CoCreateInstance(&CLSID_MMDeviceEnumerator, NULL, CLSCTX_ALL, &IID_IMMDeviceEnumerator, (void **)&devices))
		&& SUCCEEDED(IMMDeviceEnumerator_GetDefaultAudioEndpoint(devices, eRender, eConsole, &device))
		&& SUCCEEDED(IMMDevice_Activate(device, &IID_IAudioSessionManager2, CLSCTX_ALL, NULL, (void **)&manager))
		&& SUCCEEDED(IAudioSessionManager2_GetSessionEnumerator(manager, &sessions))
		&& SUCCEEDED(IAudioSessionEnumerator_GetCount(sessions, &count))) running = 0;
	for (int i = 0; i < count; i++) {
		IAudioSessionControl *control = NULL;
		IAudioSessionControl2 *control2 = NULL;
		AudioSessionState state = AudioSessionStateInactive;
		DWORD pid = 0;
		if (FAILED(IAudioSessionEnumerator_GetSession(sessions, i, &control))) continue;
		if (SUCCEEDED(IAudioSessionControl_QueryInterface(control, &IID_IAudioSessionControl2, (void **)&control2))) {
			IAudioSessionControl2_GetProcessId(control2, &pid);
			IAudioSessionControl2_GetState(control2, &state);
			if (pid == GetCurrentProcessId() && state == AudioSessionStateActive) running = 1;
			IAudioSessionControl2_Release(control2);
		}
		IAudioSessionControl_Release(control);
	}
	if (sessions) IAudioSessionEnumerator_Release(sessions);
	if (manager) IAudioSessionManager2_Release(manager);
	if (device) IMMDevice_Release(device);
	if (devices) IMMDeviceEnumerator_Release(devices);
	return running;
}

// How long a tone of 440 Hz, 60 dB down, stays under the threshold as it passes zero, and some more.
#define ZERO_CROSSING_FRAMES 8

static ma_device g_loopback;
static volatile LONG g_heardFrames;
static int g_quietFrames;

static void heard(ma_device *dev, void *out, const void *in, ma_uint32 frames) {
	const float *f = (const float *)in;
	(void)dev; (void)out;
	for (ma_uint32 i = 0; i < frames; i++) {
		g_quietFrames = fabsf(f[i * 2]) > 0.0001f ? 0 : g_quietFrames + 1;
		if (g_quietFrames < ZERO_CROSSING_FRAMES) InterlockedIncrement(&g_heardFrames);
	}
}

int siHeardStart(void) {
	ma_device_config cfg = ma_device_config_init(ma_device_type_loopback);
	cfg.capture.format = ma_format_f32;
	cfg.capture.channels = 2;
	cfg.sampleRate = RATE;
	cfg.dataCallback = heard;
	g_heardFrames = 0;
	g_quietFrames = ZERO_CROSSING_FRAMES;
	ma_result r = ma_device_init(NULL, &cfg, &g_loopback);
	return (int)(r == MA_SUCCESS ? ma_device_start(&g_loopback) : r);
}
double siHeardMs(void) { return g_heardFrames * 1000.0 / RATE; }
void siHeardStop(void) { ma_device_uninit(&g_loopback); }

#else
#include <unistd.h>

int siOutputRunning(void) {
	char command[256], line[16] = "";
	snprintf(command, sizeof command, "LC_ALL=C pactl list sink-inputs | awk '/Corked:/{open=$2==\"no\"} /application.process.id/&&/\"%d\"/{n+=open} END{print n+0}'", (int)getpid());
	FILE *p = popen(command, "r");
	if (!p) return -1;
	char *got = fgets(line, sizeof line, p);
	if (pclose(p) != 0 || !got) return -1;
	return line[0] != '0';
}
int siHeardStart(void) { return -1; }
double siHeardMs(void) { return -1; }
void siHeardStop(void) {}
#endif
