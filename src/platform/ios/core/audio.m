// iOS's part of common/audio.c, which miniaudio makes Objective-C there: sounds are held while the app is not
// in front, as Godot does, and during an interruption (a call, Siri, an alarm).

#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#include "../../common/audio.c"

// Apple does not promise the notification that ends an interruption; becoming active ends it too, as in SDL.
// iOS 15 also reports the app's own suspension as one, after the app is active again.
void ionAudioWatchApp(void) {
	NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
	[center addObserverForName:UIApplicationWillResignActiveNotification object:nil queue:nil usingBlock:^(NSNotification *note) { ionAudioHold(1); }];
	[center addObserverForName:UIApplicationDidBecomeActiveNotification object:nil queue:nil usingBlock:^(NSNotification *note) { ionAudioHold(0); }];
	[center addObserverForName:AVAudioSessionInterruptionNotification object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
		BOOL began = [note.userInfo[AVAudioSessionInterruptionTypeKey] unsignedIntegerValue] == AVAudioSessionInterruptionTypeBegan;
		NSNumber *reason = note.userInfo[AVAudioSessionInterruptionReasonKey];
		if (began && reason.unsignedIntegerValue != AVAudioSessionInterruptionReasonAppWasSuspended) ionAudioHold(1);
		else if (!began && UIApplication.sharedApplication.applicationState == UIApplicationStateActive) ionAudioHold(0);
	}];
}
