// Ion Android - the app's data directory, which the generated MainActivity hands to the generated ionAssets.c
// before MsMain runs, and its identifier: Android names that directory after the package.

#include <string.h>
#include "../../bridge.h"

extern char *ionAndroidDataDir;

msString ionAppDataDir(void) {
    return ionAndroidDataDir ? msStringFromCStr(ionAndroidDataDir) : MS_EMPTY_STRING;
}

msString ionAppIdentifier(void) {
    const char *name = ionAndroidDataDir ? strrchr(ionAndroidDataDir, '/') : NULL;
    return name ? msStringFromCStr(name + 1) : MS_EMPTY_STRING;
}
