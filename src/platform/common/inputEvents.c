#include "inputEvents.h"
#include "strconv.h"
#include "windowRegistry.h"

#include <stdlib.h>
#include <string.h>

#define ION_INPUT_CAP 256

static IonInputRecord s_ring[ION_INPUT_CAP];
static int s_head = 0, s_tail = 0, s_count = 0;
static IonInputRecord s_current;

static char *dupText(const char *s) {
    if (s == NULL || s[0] == '\0') return NULL;
    size_t n = strlen(s) + 1;
    char *d = (char *)malloc(n);
    if (d) memcpy(d, s, n);
    return d;
}

static void freeTexts(IonInputRecord *r) {
    free((void *)r->text);
    free((void *)r->chordText);
    free((void *)r->allModsText);
    for (int i = 0; i < r->pathCount; i++) free((void *)r->paths[i]);
    free((void *)r->paths);
}

static const char *const *dupPaths(const char *const *paths, int count) {
    if (count <= 0) return NULL;
    char **d = (char **)calloc((size_t)count, sizeof *d);
    if (d == NULL) return NULL;
    for (int i = 0; i < count; i++) d[i] = strdup(paths[i]);
    return (const char *const *)d;
}

int ion_input_push_record(const IonInputRecord *r) {
    if (s_count >= ION_INPUT_CAP) {
        // Drop oldest to keep the latest interaction responsive.
        freeTexts(&s_ring[s_head]);
        s_head = (s_head + 1) % ION_INPUT_CAP;
        s_count--;
    }
    s_ring[s_tail] = *r;
    s_ring[s_tail].text = dupText(r->text);
    s_ring[s_tail].chordText = dupText(r->chordText);
    s_ring[s_tail].allModsText = dupText(r->allModsText);
    s_ring[s_tail].paths = dupPaths(r->paths, r->pathCount);
    s_ring[s_tail].pathCount = s_ring[s_tail].paths ? r->pathCount : 0;
    s_tail = (s_tail + 1) % ION_INPUT_CAP;
    s_count++;
    return 0;
}

int ion_input_push(int type, double x, double y, double p1, double p2) {
    IonInputRecord r;
    memset(&r, 0, sizeof r);
    r.type = type;
    r.window = -1;
    r.x = x;
    r.y = y;
    r.p1 = p1;
    r.p2 = p2;
    return ion_input_push_record(&r);
}

int ion_input_next(void) {
    if (s_count == 0) return 0;
    freeTexts(&s_current);
    s_current = s_ring[s_head];
    s_head = (s_head + 1) % ION_INPUT_CAP;
    s_count--;
    return 1;
}

int      ionInputType(void)         { return s_current.type; }
IonWindowId ionInputWindow(void)  { return s_current.window; }
double   ionInputX(void)            { return s_current.x; }
double   ionInputY(void)            { return s_current.y; }
double   ionInputP1(void)           { return s_current.p1; }
double   ionInputP2(void)           { return s_current.p2; }
int      ionInputKey(void)          { return s_current.key; }
int      ionInputScancode(void)     { return s_current.scancode; }
int      ionInputMods(void)         { return s_current.mods; }
int      ionInputConsumedMods(void) { return s_current.consumedMods; }
int      ionInputUnshifted(void)    { return (int)s_current.unshifted; }
msString ionInputText(void)         { return cStringToMs(s_current.text); }
msString ionInputChordText(void)    { return cStringToMs(s_current.chordText); }
msString ionInputAllModsText(void)  { return cStringToMs(s_current.allModsText); }
int      ionInputWindowsVirtualKey(void) { return s_current.windowsVirtualKey; }
int      ionInputImeHandled(void) { return s_current.imeHandled; }
int      ionInputPhase(void) { return s_current.phase; }
int      ionInputMomentumPhase(void) { return s_current.momentumPhase; }
int      ionInputPathCount(void) { return s_current.pathCount; }
msString ionInputPath(int i) {
    return cStringToMs(i >= 0 && i < s_current.pathCount ? s_current.paths[i] : NULL);
}
