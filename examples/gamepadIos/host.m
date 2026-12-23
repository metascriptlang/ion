#import <GameController/GameController.h>
#import <UIKit/UIKit.h>
#include "host.h"
#include <stdio.h>

static void (*s_tick)(void);

@interface GamepadProbeDelegate : UIResponder <UIApplicationDelegate>
@property (nonatomic, strong) UIWindow *window;
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic, strong) GCVirtualController *pad;
@end

@implementation GamepadProbeDelegate
- (BOOL)application:(UIApplication *)application didFinishLaunchingWithOptions:(NSDictionary *)options {
	self.window = [[UIWindow alloc] initWithFrame:UIScreen.mainScreen.bounds];
	self.window.rootViewController = [UIViewController new];
	[self.window makeKeyAndVisible];
	self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(frame)];
	[self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];

	GCVirtualControllerConfiguration *configuration = [GCVirtualControllerConfiguration new];
	configuration.hidden = YES;
	configuration.elements = [NSSet setWithObjects:GCInputButtonA, GCInputButtonB, GCInputButtonX, GCInputButtonY,
		GCInputLeftTrigger, GCInputDirectionPad, GCInputLeftThumbstick, GCInputRightThumbstick, nil];
	self.pad = [GCVirtualController virtualControllerWithConfiguration:configuration];
	[self.pad connectWithReplyHandler:^(NSError *error) {
		ghLog(error ? error.description.UTF8String : "virtual controller made");
		dispatch_async(dispatch_get_main_queue(), ^{ [self drive]; });
	}];
	return YES;
}

- (void)frame { s_tick(); }

- (void)drive {
	GCVirtualController *pad = self.pad;
	NSArray<dispatch_block_t> *steps = @[
		^{ [pad setValue:1 forButtonElement:GCInputButtonA]; },
		^{ [pad setValue:0 forButtonElement:GCInputButtonA]; },
		^{ [pad setPosition:CGPointMake(1, 0) forDirectionPadElement:GCInputLeftThumbstick]; },
		^{ [pad setPosition:CGPointZero forDirectionPadElement:GCInputLeftThumbstick]; },
		^{ [pad setPosition:CGPointMake(0, 1) forDirectionPadElement:GCInputRightThumbstick]; },
		^{ [pad setPosition:CGPointZero forDirectionPadElement:GCInputRightThumbstick]; },
		^{ [pad setPosition:CGPointMake(-1, 0) forDirectionPadElement:GCInputDirectionPad]; },
		^{ [pad setPosition:CGPointZero forDirectionPadElement:GCInputDirectionPad]; },
		^{ [pad disconnect]; },
		^{ ghLog("end"); exit(0); },
	];
	[steps enumerateObjectsUsingBlock:^(dispatch_block_t step, NSUInteger i, BOOL *stop) {
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)((1.0 + i * 0.4) * NSEC_PER_SEC)), dispatch_get_main_queue(), step);
	}];
}
@end

void ghLog(const char *line) {
	printf("IonGamepad: %s\n", line);
	fflush(stdout);
}

void ghRun(void (*tick)(void)) {
	s_tick = tick;
	UIApplicationMain(0, nil, nil, NSStringFromClass(GamepadProbeDelegate.class));
}
