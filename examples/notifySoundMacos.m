#import <Foundation/Foundation.h>
#import <UserNotifications/UserNotifications.h>
#include <stdatomic.h>
#include "notifySoundMacos.h"

static atomic_int s_auth = -1;
static NSDictionary<NSString *, NSNumber *> *s_sounds = nil;

void nsQuery(void) {
    UNUserNotificationCenter *c = [UNUserNotificationCenter currentNotificationCenter];
    atomic_store(&s_auth, -1);
    @synchronized ([UNUserNotificationCenter class]) { s_sounds = nil; }
    [c getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *s) {
        atomic_store(&s_auth, (int)s.authorizationStatus);
    }];
    [c getDeliveredNotificationsWithCompletionHandler:^(NSArray<UNNotification *> *list) {
        NSMutableDictionary *sounds = [NSMutableDictionary dictionary];
        for (UNNotification *n in list) sounds[n.request.identifier] = @(n.request.content.sound != nil);
        @synchronized ([UNUserNotificationCenter class]) { s_sounds = sounds; }
    }];
}

int nsAuth(void) { return atomic_load(&s_auth); }

int nsSound(const char *id) {
    @synchronized ([UNUserNotificationCenter class]) {
        NSNumber *n = s_sounds[[NSString stringWithUTF8String:id]];
        return n == nil ? -1 : n.intValue;
    }
}
