#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import <notify.h>

#define kDomain @"com.stefanncm.glasskit27.prefs"

@interface GKRootListController : PSListController <UIColorPickerViewControllerDelegate>
@end

// Settings saved under the tweak's old name (Lucent) are copied over once, the first
// time the new settings are empty, so an update keeps the user's choices.
static void MigrateOldSettings(void) {
    CFStringRef newDomain = (__bridge CFStringRef)kDomain;
    CFArrayRef have = CFPreferencesCopyKeyList(newDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    BOOL empty = !have || CFArrayGetCount(have) == 0;
    if (have) CFRelease(have);
    if (!empty) return;
    CFStringRef oldDomain = CFSTR("com.lucent.prefs");
    CFArrayRef keys = CFPreferencesCopyKeyList(oldDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (!keys) return;
    if (CFArrayGetCount(keys) > 0) {
        CFDictionaryRef old = CFPreferencesCopyMultiple(keys, oldDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
        if (old) {
            CFPreferencesSetMultiple(old, NULL, newDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
            CFPreferencesSynchronize(newDomain, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
            CFRelease(old);
        }
    }
    CFRelease(keys);
}

@implementation GKRootListController

- (NSArray *)specifiers {
    static dispatch_once_t once; dispatch_once(&once, ^{ MigrateOldSettings(); });
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    return _specifiers;
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    notify_post("com.stefanncm.glasskit27.prefs/changed");
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    // Respring button at the top right, next to the title.
    self.navigationItem.rightBarButtonItem =
        [[UIBarButtonItem alloc] initWithTitle:@"Respring" style:UIBarButtonItemStylePlain target:self action:@selector(respring)];
}

// Icon styles are applied when SpringBoard draws icons, so they need a respring.
// Settings may not restart SpringBoard itself: GlassKit 27 in SpringBoard does it.
- (void)respring {
    notify_post("com.stefanncm.glasskit27.prefs/changed");
    notify_post("com.stefanncm.glasskit27.respring");
}

// ---------------------------------------------------------- tint colour ---

// The named colours of versions before 1.0.27, so an earlier choice carries over.
static UIColor *NamedTint(NSString *name) {
    NSDictionary *c = @{ @"blue": @[@0.25, @0.55, @1.0],  @"purple": @[@0.62, @0.42, @1.0], @"pink": @[@1.0, @0.38, @0.62],
                         @"red": @[@1.0, @0.33, @0.30],   @"orange": @[@1.0, @0.60, @0.20], @"yellow": @[@1.0, @0.82, @0.20],
                         @"green": @[@0.30, @0.82, @0.40], @"mint": @[@0.30, @0.88, @0.78],  @"teal": @[@0.25, @0.75, @0.90],
                         @"graphite": @[@0.62, @0.64, @0.68] };
    NSArray *v = c[name] ?: c[@"blue"];
    return [UIColor colorWithRed:[v[0] doubleValue] green:[v[1] doubleValue] blue:[v[2] doubleValue] alpha:1];
}

- (UIColor *)currentTint {
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kDomain];
    NSString *hex = [d stringForKey:@"tintColor"];
    unsigned int rgb = 0;
    if (hex.length == 7 && [hex hasPrefix:@"#"] && [[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&rgb])
        return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0 green:((rgb >> 8) & 0xFF) / 255.0 blue:(rgb & 0xFF) / 255.0 alpha:1];
    return NamedTint([d stringForKey:@"tint"] ?: @"blue");
}

- (void)pickTint {
    UIColorPickerViewController *picker = [UIColorPickerViewController new];
    picker.delegate = self;
    picker.supportsAlpha = NO;
    picker.selectedColor = [self currentTint];
    picker.title = @"Tint Colour";
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)saveTint:(UIColor *)color {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    if (![color getRed:&r green:&g blue:&b alpha:&a]) return;
    r = MIN(MAX(r, 0), 1); g = MIN(MAX(g, 0), 1); b = MIN(MAX(b, 0), 1);
    NSString *hex = [NSString stringWithFormat:@"#%02X%02X%02X", (int)lround(r * 255), (int)lround(g * 255), (int)lround(b * 255)];
    [[[NSUserDefaults alloc] initWithSuiteName:kDomain] setObject:hex forKey:@"tintColor"];
    notify_post("com.stefanncm.glasskit27.prefs/changed");
    [self reloadSpecifiers];
}

- (void)colorPickerViewController:(UIColorPickerViewController *)picker didSelectColor:(UIColor *)color continuously:(BOOL)continuously {
    if (!continuously) [self saveTint:color];
}

- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)picker {
    [self saveTint:picker.selectedColor];
}

// A swatch of the current colour on the Tint Colour row.
- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [super tableView:tableView cellForRowAtIndexPath:indexPath];
    if ([cell.textLabel.text isEqualToString:@"Tint Colour"]) {
        UIView *swatch = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 26, 26)];
        swatch.backgroundColor = [self currentTint];
        swatch.layer.cornerRadius = 13;
        swatch.layer.borderWidth = 1;
        swatch.layer.borderColor = [UIColor colorWithWhite:1 alpha:0.35].CGColor;
        cell.accessoryView = swatch;
    } else if ([cell.accessoryView isKindOfClass:UIView.class] && cell.accessoryView.layer.cornerRadius == 13 &&
               ![cell.accessoryView isKindOfClass:UISwitch.class] && ![cell.accessoryView isKindOfClass:UISlider.class]) {
        cell.accessoryView = nil;   // a reused cell that showed the swatch before
    }
    [self addValueLabelTo:cell];
    return cell;
}

// Each slider shows its value (0 to 100%) at the right end of its section's
// title line (for example "LIQUID GLASS          50%"), updated as it moves.
static UISlider *GKFindSlider(UIView *v) {
    if ([v isKindOfClass:UISlider.class]) return (UISlider *)v;
    for (UIView *s in v.subviews) { UISlider *f = GKFindSlider(s); if (f) return f; }
    return nil;
}

static NSString *GKPercent(UISlider *slider) {
    float range = slider.maximumValue - slider.minimumValue;
    int pct = range > 0 ? (int)lroundf((slider.value - slider.minimumValue) / range * 100.f) : 0;
    return [NSString stringWithFormat:@"%d%%", pct];
}

- (UISlider *)sliderInSection:(NSInteger)section {
    if (section >= [self.table numberOfSections] || [self.table numberOfRowsInSection:section] == 0) return nil;
    UITableViewCell *cell = [self.table cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:section]];
    return cell ? GKFindSlider(cell.contentView) : nil;
}

- (void)addValueLabelTo:(UITableViewCell *)cell {
    UISlider *slider = GKFindSlider(cell.contentView);
    if (!slider) return;
    // Settings sliders report their value only when let go; report it while
    // dragging too, so the number follows the thumb.
    slider.continuous = YES;
    // ...and update on every drag movement as well, in case iOS turns
    // continuous reporting back off.
    UIControlEvents ev = UIControlEventValueChanged | UIControlEventTouchDragInside | UIControlEventTouchDragOutside |
                         UIControlEventTouchDown | UIControlEventTouchUpInside | UIControlEventTouchUpOutside;
    [slider removeTarget:self action:@selector(sliderMoved:) forControlEvents:ev];
    [slider addTarget:self action:@selector(sliderMoved:) forControlEvents:ev];
    NSIndexPath *ip = [self.table indexPathForCell:cell];
    if (ip) [self updateHeaderForSection:ip.section slider:slider];
}

- (void)updateHeaderForSection:(NSInteger)section slider:(UISlider *)slider {
    UITableViewHeaderFooterView *header = [self.table headerViewForSection:section];
    if (![header isKindOfClass:UITableViewHeaderFooterView.class]) return;
    UILabel *label = (UILabel *)[header.contentView viewWithTag:4927];
    if (!slider) { [label removeFromSuperview]; return; }
    if (!label) {
        label = [UILabel new];
        label.tag = 4927;
        label.textAlignment = NSTextAlignmentRight;
        label.translatesAutoresizingMaskIntoConstraints = NO;
        [header.contentView addSubview:label];
        UILabel *title = header.textLabel;
        NSMutableArray *c = [@[
            [label.trailingAnchor constraintEqualToAnchor:header.contentView.layoutMarginsGuide.trailingAnchor],
            [label.widthAnchor constraintEqualToConstant:60],
        ] mutableCopy];
        if (title.superview) [c addObject:[label.firstBaselineAnchor constraintEqualToAnchor:title.firstBaselineAnchor]];
        else [c addObject:[label.bottomAnchor constraintEqualToAnchor:header.contentView.bottomAnchor constant:-6]];
        [NSLayoutConstraint activateConstraints:c];
    }
    UILabel *title = header.textLabel;
    label.font = title.font ?: [UIFont systemFontOfSize:13];
    label.textColor = title.textColor ?: UIColor.secondaryLabelColor;
    label.text = GKPercent(slider);
}

- (void)tableView:(UITableView *)tableView willDisplayHeaderView:(UIView *)view forSection:(NSInteger)section {
    // Pass the call on only if Preferences' own controller handles it
    // ([super respondsToSelector:] would ask about this class and always say yes).
    if ([PSListController instancesRespondToSelector:@selector(tableView:willDisplayHeaderView:forSection:)])
        [super tableView:tableView willDisplayHeaderView:view forSection:section];
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        GKRootListController *me = weakSelf;
        if (me && me.table && section < [me.table numberOfSections]) [me updateHeaderForSection:section slider:[me sliderInSection:section]];
    });
}

- (void)sliderMoved:(UISlider *)slider {
    UIView *v = slider;
    while (v && ![v isKindOfClass:UITableViewCell.class]) v = v.superview;
    NSIndexPath *ip = v ? [self.table indexPathForCell:(UITableViewCell *)v] : nil;
    if (ip) [self updateHeaderForSection:ip.section slider:slider];
}

@end
