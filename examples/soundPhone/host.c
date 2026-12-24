#include "host.h"
#include <android/choreographer.h>
#include <android/log.h>
#include <jni.h>
#include <stddef.h>

extern void MsMain(void);

static void (*s_tick)(void);
static void (*s_front)(int);
static int s_started;

static void frame(long nanos, void *data) {
	(void)nanos;
	AChoreographer_postFrameCallback(AChoreographer_getInstance(), frame, data);
	s_tick();
}

void shRun(void (*tick)(void), void (*front)(int)) {
	s_tick = tick;
	s_front = front;
	AChoreographer_postFrameCallback(AChoreographer_getInstance(), frame, NULL);
}

void shLog(const char *line) { __android_log_print(ANDROID_LOG_INFO, "IonSound", "%s", line); }
const char *shSession(void) { return "none"; }
void shInterrupt(int began) { (void)began; }

JNIEXPORT void JNICALL Java_dev_metascript_app_NativeApp_start(JNIEnv *env, jclass cls, jobject root) {
	(void)env; (void)cls; (void)root;
	if (s_started) return;
	s_started = 1;
	MsMain();
}
JNIEXPORT void JNICALL Java_dev_metascript_app_NativeApp_resize(JNIEnv *env, jclass cls, jint w, jint h) { (void)env; (void)cls; (void)w; (void)h; }
JNIEXPORT void JNICALL Java_dev_metascript_app_NativeApp_pause(JNIEnv *env, jclass cls) { (void)env; (void)cls; if (s_front) s_front(0); }
JNIEXPORT void JNICALL Java_dev_metascript_app_NativeApp_resume(JNIEnv *env, jclass cls) { (void)env; (void)cls; if (s_front) s_front(1); }
JNIEXPORT void JNICALL Java_dev_metascript_app_NativeApp_destroy(JNIEnv *env, jclass cls) { (void)env; (void)cls; }
JNIEXPORT void JNICALL Java_dev_metascript_app_NativeApp_newIntent(JNIEnv *env, jclass cls, jobject intent) { (void)env; (void)cls; (void)intent; }
JNIEXPORT void JNICALL Java_dev_metascript_app_NativeApp_permissionsResult(JNIEnv *env, jclass cls, jint code, jobjectArray names, jintArray results) {
	(void)env; (void)cls; (void)code; (void)names; (void)results;
}
JNIEXPORT void JNICALL Java_dev_metascript_app_NativeApp_activityResult(JNIEnv *env, jclass cls, jint code, jint result, jobject data) {
	(void)env; (void)cls; (void)code; (void)result; (void)data;
}
