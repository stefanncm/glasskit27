#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <objc/message.h>
#import <dlfcn.h>
#import <notify.h>

@interface LCRootListController : PSListController
@end

@implementation LCRootListController

- (NSArray *)specifiers {
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    notify_post("com.lucent.prefs/changed");
}

// Icon styles are applied when SpringBoard draws icons, so they need a respring.
- (void)respring {
    notify_post("com.lucent.prefs/changed");
    if (!NSClassFromString(@"SBSRelaunchAction"))
        dlopen("/System/Library/PrivateFrameworks/SpringBoardServices.framework/SpringBoardServices", RTLD_NOW);
    if (!NSClassFromString(@"FBSSystemService"))
        dlopen("/System/Library/PrivateFrameworks/FrontBoardServices.framework/FrontBoardServices", RTLD_NOW);
    Class actionClass = NSClassFromString(@"SBSRelaunchAction"), serviceClass = NSClassFromString(@"FBSSystemService");
    if (!actionClass || !serviceClass) return;
    // options 4 = fade to black, like most tweaks' respring buttons
    id action = ((id (*)(Class, SEL, NSString *, NSUInteger, NSURL *))objc_msgSend)(
        actionClass, NSSelectorFromString(@"actionWithReason:options:targetURL:"), @"RestartRenderServer", 4, nil);
    id service = ((id (*)(Class, SEL))objc_msgSend)(serviceClass, NSSelectorFromString(@"sharedService"));
    if (action && service)
        ((void (*)(id, SEL, NSSet *, id))objc_msgSend)(service, NSSelectorFromString(@"sendActions:withResult:"), [NSSet setWithObject:action], nil);
}

@end
