// Gamepads that dev.ion.gamepad.Gamepads reads on the activity's thread. The app's thread polls a copy.

#include "../../bridge.h"
#include <jni.h>
#include <pthread.h>
#include <string.h>

typedef struct {
    int device;
    int instance;
    char id[256];
    double axes[4];
    double buttons[ION_GAMEPAD_BUTTONS];
} Pad;

static pthread_mutex_t s_lock = PTHREAD_MUTEX_INITIALIZER;
static Pad s_live[ION_GAMEPAD_SLOTS];
static Pad s_polled[ION_GAMEPAD_SLOTS];
static int s_lastInstance;
static JavaVM *s_vm;
static jclass s_class;

int ionGamepadStart(void) { return 0; }
msString ionGamepadError(void) { return MS_EMPTY_STRING; }

void ionGamepadUpdate(void) {
    pthread_mutex_lock(&s_lock);
    memcpy(s_polled, s_live, sizeof s_polled);
    pthread_mutex_unlock(&s_lock);
}

int ionGamepadInstance(int slot) { return s_polled[slot].instance; }
msString ionGamepadId(int slot) { return msStringFromCStr(s_polled[slot].id); }
double ionGamepadAxis(int slot, int axis) { return s_polled[slot].axes[axis]; }
double ionGamepadButton(int slot, int button) { return s_polled[slot].buttons[button]; }

int ionGamepadRumble(int slot, double strong, double weak, int ms) {
    if (s_polled[slot].instance == 0) return 0;
    JNIEnv *env = NULL;
    int attach = (*s_vm)->GetEnv(s_vm, (void **)&env, JNI_VERSION_1_6) == JNI_EDETACHED;
    if (attach && (*s_vm)->AttachCurrentThread(s_vm, &env, NULL) != JNI_OK) return 0;
    jmethodID rumble = (*env)->GetStaticMethodID(env, s_class, "rumble", "(IFFI)Z");
    int done = (*env)->CallStaticBooleanMethod(env, s_class, rumble, s_polled[slot].device, (jfloat)strong, (jfloat)weak, ms);
    if (attach) (*s_vm)->DetachCurrentThread(s_vm);
    return done;
}

static Pad *find(int device) {
    for (int slot = 0; slot < ION_GAMEPAD_SLOTS; slot++)
        if (s_live[slot].instance != 0 && s_live[slot].device == device) return &s_live[slot];
    return NULL;
}

JNIEXPORT void JNICALL Java_dev_ion_gamepad_Gamepads_attach(JNIEnv *env, jclass cls) {
    (*env)->GetJavaVM(env, &s_vm);
    s_class = (*env)->NewGlobalRef(env, cls);
}

JNIEXPORT void JNICALL Java_dev_ion_gamepad_Gamepads_connected(JNIEnv *env, jclass cls, jint device, jstring id) {
    (void)cls;
    const char *text = (*env)->GetStringUTFChars(env, id, NULL);
    pthread_mutex_lock(&s_lock);
    for (int slot = 0; slot < ION_GAMEPAD_SLOTS; slot++) {
        Pad *pad = &s_live[slot];
        if (pad->instance != 0) continue;
        memset(pad, 0, sizeof *pad);
        pad->device = device;
        pad->instance = ++s_lastInstance;
        strncpy(pad->id, text, sizeof pad->id - 1);
        break;
    }
    pthread_mutex_unlock(&s_lock);
    (*env)->ReleaseStringUTFChars(env, id, text);
}

JNIEXPORT void JNICALL Java_dev_ion_gamepad_Gamepads_disconnected(JNIEnv *env, jclass cls, jint device) {
    (void)env; (void)cls;
    pthread_mutex_lock(&s_lock);
    Pad *pad = find(device);
    if (pad != NULL) pad->instance = 0;
    pthread_mutex_unlock(&s_lock);
}

JNIEXPORT void JNICALL Java_dev_ion_gamepad_Gamepads_button(JNIEnv *env, jclass cls, jint device, jint button, jfloat value) {
    (void)env; (void)cls;
    pthread_mutex_lock(&s_lock);
    Pad *pad = find(device);
    if (pad != NULL) pad->buttons[button] = value;
    pthread_mutex_unlock(&s_lock);
}

JNIEXPORT void JNICALL Java_dev_ion_gamepad_Gamepads_sticks(JNIEnv *env, jclass cls, jint device,
                                                            jfloat leftX, jfloat leftY, jfloat rightX, jfloat rightY) {
    (void)env; (void)cls;
    pthread_mutex_lock(&s_lock);
    Pad *pad = find(device);
    if (pad != NULL) {
        pad->axes[0] = leftX;
        pad->axes[1] = leftY;
        pad->axes[2] = rightX;
        pad->axes[3] = rightY;
    }
    pthread_mutex_unlock(&s_lock);
}

JNIEXPORT void JNICALL Java_dev_ion_gamepad_Gamepads_rest(JNIEnv *env, jclass cls) {
    (void)env; (void)cls;
    pthread_mutex_lock(&s_lock);
    for (int slot = 0; slot < ION_GAMEPAD_SLOTS; slot++) {
        memset(s_live[slot].axes, 0, sizeof s_live[slot].axes);
        memset(s_live[slot].buttons, 0, sizeof s_live[slot].buttons);
    }
    pthread_mutex_unlock(&s_lock);
}
