#import <Cocoa/Cocoa.h>
#include "badgeMacos.h"

const char *bmLabel(void) { return (NSApp.dockTile.badgeLabel ?: @"").UTF8String; }
