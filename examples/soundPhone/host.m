#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#include "host.h"
#include <stdio.h>

static void (*s_tick)(void);
static void (*s_front)(int);

@interface SoundProbeDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) CADisplayLink *link;
@end

@implementation SoundProbeDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
	self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
	self.window.rootViewController = [UIViewController new];
	[self.window makeKeyAndVisible];
	self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(frame)];
	[self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
	return YES;
}
- (void)frame { s_tick(); }
- (void)applicationWillResignActive:(UIApplication *)application { s_front(0); }
- (void)applicationDidBecomeActive:(UIApplication *)application { s_front(1); }
@end

void shLog(const char *line) {
	printf("IonSound: %s\n", line);
	fflush(stdout);
}

const char *shSession(void) { return AVAudioSession.sharedInstance.category.UTF8String; }

void shInterrupt(int began) {
	[NSNotificationCenter.defaultCenter postNotificationName:AVAudioSessionInterruptionNotification object:AVAudioSession.sharedInstance
		userInfo:@{ AVAudioSessionInterruptionTypeKey: @(began ? AVAudioSessionInterruptionTypeBegan : AVAudioSessionInterruptionTypeEnded) }];
}

void shRun(void (*tick)(void), void (*front)(int)) {
	s_tick = tick;
	s_front = front;
	UIApplicationMain(0, nil, nil, NSStringFromClass(SoundProbeDelegate.class));
}
