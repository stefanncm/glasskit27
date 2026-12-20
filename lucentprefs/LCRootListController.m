#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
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

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Respring button at the top right, next to the title.
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Respring" style:UIBarButtonItemStylePlain target:self action:@selector(respring)];
}

// Icon styles are applied when SpringBoard draws icons, so they need a respring.
// Settings may not restart SpringBoard itself: Lucent in SpringBoard does it.
- (void)respring {
    notify_post("com.lucent.prefs/changed");
    notify_post("com.lucent.respring");
}

@end
