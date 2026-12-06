#import <Cocoa/Cocoa.h>
#include "dropMacos.h"

#pragma clang diagnostic ignored "-Wprotocol"

@interface DpDragInfo : NSObject <NSDraggingInfo>
@property (nonatomic) NSPasteboard *board;
@property (nonatomic) NSPoint at;
@property (nonatomic) NSWindow *target;
@end

@implementation DpDragInfo
- (NSWindow *)draggingDestinationWindow { return self.target; }
- (NSDragOperation)draggingSourceOperationMask { return NSDragOperationCopy | NSDragOperationGeneric; }
- (NSPoint)draggingLocation { return self.at; }
- (NSPasteboard *)draggingPasteboard { return self.board; }
- (NSInteger)draggingSequenceNumber { return 1; }
- (id)draggingSource { return nil; }
@end

static NSWindow *s_window;

void dpBind(void *root) { s_window = ((__bridge NSView *)root).window; }

bool SDL_EventEnabled(unsigned type);

int dpAcceptsFiles(void) {
    const unsigned dropFile = 0x1000, dropText = 0x1001;
    return SDL_EventEnabled(dropFile) && SDL_EventEnabled(dropText);
}

double dpScale(void) { return s_window.backingScaleFactor; }

static int drop(NSPasteboard *board, double x, double yFromTop) {
    DpDragInfo *info = [DpDragInfo new];
    info.board = board;
    info.target = s_window;
    info.at = NSMakePoint(x, s_window.contentView.frame.size.height - yFromTop);
    [(id<NSDraggingDestination>)s_window draggingEntered:info];
    [(id<NSDraggingDestination>)s_window draggingUpdated:info];
    BOOL ok = [(id<NSDraggingDestination>)s_window performDragOperation:info];
    [board releaseGlobally];
    return ok;
}

int dpDropFiles(const char *paths, double x, double yFromTop) {
    NSMutableArray<NSURL *> *urls = [NSMutableArray new];
    for (NSString *p in [@(paths) componentsSeparatedByString:@"\n"]) [urls addObject:[NSURL fileURLWithPath:p]];
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board clearContents];
    [board writeObjects:urls];
    return drop(board, x, yFromTop);
}

int dpDropText(const char *text, double x, double yFromTop) {
    NSPasteboard *board = [NSPasteboard pasteboardWithUniqueName];
    [board clearContents];
    [board setString:@(text) forType:NSPasteboardTypeString];
    return drop(board, x, yFromTop);
}
