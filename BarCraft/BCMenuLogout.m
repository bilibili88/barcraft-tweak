// Only the explicitly tapped logout action uses private system services.
#import <UIKit/UIKit.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <notify.h>

static void BCMenuSafeLogout(void) {
    @try {
        dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_LAZY);
        dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_LAZY);
        Class actionClass = NSClassFromString(@"SBSRelaunchAction");
        Class serviceClass = NSClassFromString(@"FBSSystemService");
        SEL create = NSSelectorFromString(@"actionWithReason:options:targetURL:");
        SEL shared = NSSelectorFromString(@"sharedService");
        SEL send = NSSelectorFromString(@"sendActions:withResult:");
        if ([actionClass respondsToSelector:create] && [serviceClass respondsToSelector:shared]) {
            id action = ((id (*)(id, SEL, NSString *, NSUInteger, NSURL *))objc_msgSend)
                (actionClass, create, @"BarCraft user requested logout", 1, nil);
            id service = ((id (*)(id, SEL))objc_msgSend)(serviceClass, shared);
            if (action && [service respondsToSelector:send]) {
                NSLog(@"logout:dispatch-relaunch-action");
                ((void (*)(id, SEL, NSSet *, id))objc_msgSend)(service, send, [NSSet setWithObject:action], nil);
                return;
            }
        }
        NSLog(@"logout:system-service-unavailable");
        notify_post("com.research.barcraft/logout-failed");
    } @catch (__unused NSException *exception) {
        NSLog(@"logout:exception");
        notify_post("com.research.barcraft/logout-failed");
    }
}

__attribute__((constructor)) static void BCRegisterMenuLogout(void) {
    if (![[NSProcessInfo processInfo].processName isEqualToString:@"SpringBoard"]) return;
    NSLog(@"BarCraft menu logout receiver registered");
    static int logoutToken;
    notify_register_dispatch("com.research.barcraft/logout", &logoutToken,
        dispatch_get_main_queue(), ^(__unused int token) { BCMenuSafeLogout(); });
}
