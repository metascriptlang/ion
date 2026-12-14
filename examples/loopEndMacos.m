#import <Cocoa/Cocoa.h>
#include <signal.h>
#include <unistd.h>
#include "loopEndMacos.h"

int leSendQuitAppleEvent(void) {
    NSAppleEventDescriptor *self = [NSAppleEventDescriptor descriptorWithProcessIdentifier:getpid()];
    NSAppleEventDescriptor *quit = [NSAppleEventDescriptor appleEventWithEventClass:kCoreEventClass
        eventID:kAEQuitApplication targetDescriptor:self returnID:kAutoGenerateReturnID transactionID:kAnyTransactionID];
    NSError *error = nil;
    [quit sendEventWithOptions:NSAppleEventSendNoReply timeout:5 error:&error];
    if (error != nil) fprintf(stderr, "loopEndMacos: %s\n", error.description.UTF8String);
    return error == nil;
}

int lePid(void) { return (int)getpid(); }

void leSendSigterm(void) { kill(getpid(), SIGTERM); }
