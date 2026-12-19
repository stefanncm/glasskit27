// Lucent: a Liquid Glass look for iOS 15 - 17 (Dopamine rootless / roothide).
//
//  - App icons: every app's icon is restyled on the device (Default with a glass
//    edge, Dark, Clear light/dark, Tinted light/dark), like iOS 26/27's icon
//    customisation. See LGIconStyler.c.
//  - Glass panels: SpringBoard's frosted materials (dock, folders, Control
//    Center, notifications, widgets, menus) get a light edge, a top sheen and
//    a tint, and the iOS 27-style Liquid Glass slider makes them clearer or
//    more frosted.
//  - Apps (optional): rounded menus, alerts and popovers in apps get the same
//    glass edge.
//
// Everything that touches private SpringBoard API checks that the API exists,
// with the expected signature, before using it.

#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <notify.h>
#import "LGIconStyler.h"

#define kDomain  @"com.lucent.prefs"
#define kChanged "com.lucent.prefs/changed"

// ---------------------------------------------------------------- settings ---

enum { LGAreaUnknown = 0, LGAreaDock, LGAreaFolder, LGAreaCC, LGAreaNotif, LGAreaWidget, LGAreaMenu, LGAreaOther, LGAreaApp, LGAreaSkip };

static BOOL  gEnabled = YES;
static float gGlass = 0.5f;          // iOS 27 slider: 0 = More Clear, 0.5 = Default, 1 = More Tinted
static float gHighlights = 0.7f;     // strength of edge light and sheen
static BOOL  gAreaOn[LGAreaSkip + 1];
static int   gIconStyle = LG_DEFAULT;
static float gTint[3] = { 0.25f, 0.55f, 1.0f };
static BOOL  gIconGlass = YES;       // glass edge on icons
static BOOL  gIconsOn = YES;
static BOOL  gIsSpringBoard = NO;

static NSDictionary *TintColors(void) {
    return @{ @"blue": @[@0.25, @0.55, @1.0],  @"purple": @[@0.62, @0.42, @1.0], @"pink": @[@1.0, @0.38, @0.62],
              @"red": @[@1.0, @0.33, @0.30],   @"orange": @[@1.0, @0.60, @0.20], @"yellow": @[@1.0, @0.82, @0.20],
              @"green": @[@0.30, @0.82, @0.40], @"mint": @[@0.30, @0.88, @0.78],  @"teal": @[@0.25, @0.75, @0.90],
              @"graphite": @[@0.62, @0.64, @0.68] };
}

static BOOL PBool(NSDictionary *p, NSString *k, BOOL d) { id v = p[k]; return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : d; }
static float PFloat(NSDictionary *p, NSString *k, float d) { id v = p[k]; return [v respondsToSelector:@selector(floatValue)] ? [v floatValue] : d; }

static void LoadPrefs(void) {
    NSDictionary *p = [[[NSUserDefaults alloc] initWithSuiteName:kDomain] dictionaryRepresentation] ?: @{};
    gEnabled    = PBool(p, @"enabled", YES);
    gGlass      = fminf(fmaxf(PFloat(p, @"glass", 50) / 100.f, 0), 1);
    gHighlights = fminf(fmaxf(PFloat(p, @"highlights", 70) / 100.f, 0), 1);
    gAreaOn[LGAreaDock]   = PBool(p, @"dock", YES);
    gAreaOn[LGAreaFolder] = PBool(p, @"folders", YES);
    gAreaOn[LGAreaCC]     = PBool(p, @"controlCenter", YES);
    gAreaOn[LGAreaNotif]  = PBool(p, @"notifications", YES);
    gAreaOn[LGAreaWidget] = PBool(p, @"widgets", YES);
    gAreaOn[LGAreaMenu]   = PBool(p, @"menus", YES);
    gAreaOn[LGAreaOther]  = PBool(p, @"otherPanels", YES);
    gAreaOn[LGAreaApp]    = PBool(p, @"apps", YES);
    gIconsOn   = PBool(p, @"icons", YES);
    gIconStyle = (int)PFloat(p, @"iconStyle", LG_DEFAULT);
    if (gIconStyle < LG_DEFAULT || gIconStyle > LG_TINT_DARK) gIconStyle = LG_DEFAULT;
    gIconGlass = PBool(p, @"iconGlass", YES);
    NSArray *t = TintColors()[[p[@"tint"] isKindOfClass:NSString.class] ? p[@"tint"] : @"blue"] ?: TintColors()[@"blue"];
    for (int i = 0; i < 3; i++) gTint[i] = [t[i] floatValue];
}

// ------------------------------------------------------------- glass decor ---

static char kDecorKey, kAreaKey;

// Which part of the system a material view belongs to, from its ancestors' class names.
static int AreaForView(UIView *v) {
    if (!gIsSpringBoard) return LGAreaApp;
    int depth = 0;
    for (UIView *s = v; s && depth < 14; s = s.superview, depth++) {
        NSString *n = NSStringFromClass(s.class);
        if ([n containsString:@"Dock"]) return LGAreaDock;
        if ([n containsString:@"Folder"]) return LGAreaFolder;
        if ([n hasPrefix:@"CCUI"] || [n containsString:@"ControlCenter"]) return LGAreaCC;
        if ([n hasPrefix:@"NCNotification"] || [n hasPrefix:@"PLPlatter"] || [n containsString:@"Banner"] ||
            [n hasPrefix:@"NCNotificationList"]) return LGAreaNotif;
        if ([n containsString:@"Widget"] || [n hasPrefix:@"WG"] || [n hasPrefix:@"CHUIS"]) return LGAreaWidget;
        if ([n containsString:@"ContextMenu"] || [n containsString:@"PreviewPlatter"] || [n containsString:@"ShortcutItem"]) return LGAreaMenu;
    }
    return LGAreaOther;
}

static CGFloat CornerRadiusFor(UIView *v) {
    CGFloat r = v.layer.cornerRadius;
    if (r <= 0 && [v respondsToSelector:@selector(_continuousCornerRadius)])
        r = ((CGFloat (*)(id, SEL))objc_msgSend)(v, @selector(_continuousCornerRadius));
    // Often the rounding (and clipping) is on a parent of the same size.
    UIView *s = v.superview;
    for (int i = 0; r <= 0 && s && i < 3; i++, s = s.superview) {
        if (fabs(s.bounds.size.width - v.bounds.size.width) > 2 || fabs(s.bounds.size.height - v.bounds.size.height) > 2) break;
        r = s.layer.cornerRadius;
    }
    return r;
}

static void RemoveDecor(UIView *v) {
    CALayer *d = objc_getAssociatedObject(v, &kDecorKey);
    if (d) { [d removeFromSuperlayer]; objc_setAssociatedObject(v, &kDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
}

// Draws (or updates) one glass shape: `frame` in `host`'s coordinates, rounded by
// `radius`, inserted below `below` or above `above` (else on top). The layers are
// kept on `owner` under `key`.
static void ApplyDecor(UIView *owner, const void *key, CALayer *host, CGRect frame, CGFloat radius,
                       CALayer *below, CALayer *above) {
    CALayer *decor = objc_getAssociatedObject(owner, key);
    CALayer *tint; CAGradientLayer *sheen, *rimLayer; CAShapeLayer *rimMask;
    if (!decor) {
        decor = [CALayer layer];
        decor.name = @"LucentGlass";
        decor.allowsGroupOpacity = NO;
        tint = [CALayer layer];
        sheen = [CAGradientLayer layer];
        rimLayer = [CAGradientLayer layer];
        rimMask = [CAShapeLayer layer];
        rimMask.fillColor = UIColor.clearColor.CGColor;
        rimMask.strokeColor = UIColor.blackColor.CGColor;
        rimLayer.mask = rimMask;
        rimLayer.startPoint = CGPointMake(0, 0); rimLayer.endPoint = CGPointMake(1, 1);
        sheen.startPoint = CGPointMake(0.5, 0); sheen.endPoint = CGPointMake(0.5, 0.55);
        for (CALayer *l in @[tint, sheen]) { l.masksToBounds = YES; if (@available(iOS 13.0, *)) l.cornerCurve = kCACornerCurveContinuous; }
        [decor addSublayer:tint]; [decor addSublayer:sheen]; [decor addSublayer:rimLayer];
        objc_setAssociatedObject(owner, key, decor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        tint = decor.sublayers[0]; sheen = (CAGradientLayer *)decor.sublayers[1]; rimLayer = (CAGradientLayer *)decor.sublayers[2];
        rimMask = (CAShapeLayer *)rimLayer.mask;
    }

    // Keep it at the right place in the layer order.
    NSArray *subs = host.sublayers;
    NSUInteger mine = [subs indexOfObject:decor];
    BOOL placed = decor.superlayer == host;
    if (placed && below && below.superlayer == host && mine > [subs indexOfObject:below]) placed = NO;
    if (placed && above && above.superlayer == host && mine < [subs indexOfObject:above]) placed = NO;
    if (!placed) {
        [decor removeFromSuperlayer];
        if (below && below.superlayer == host) [host insertSublayer:decor below:below];
        else if (above && above.superlayer == host) [host insertSublayer:decor above:above];
        else [host addSublayer:decor];
    }

    BOOL dark = owner.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    float tintAlpha = gGlass > 0.5f ? (gGlass - 0.5f) / 0.5f * (dark ? 0.45f : 0.55f) : 0;
    float hi = gHighlights;
    CGRect b = { CGPointZero, frame.size };

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    decor.frame = frame;
    tint.frame = b; sheen.frame = b; rimLayer.frame = b; rimMask.frame = b;
    tint.cornerRadius = radius; sheen.cornerRadius = radius;
    tint.backgroundColor = (dark ? [UIColor colorWithWhite:0.08 alpha:tintAlpha] : [UIColor colorWithWhite:1 alpha:tintAlpha]).CGColor;
    sheen.colors = @[(id)[UIColor colorWithWhite:1 alpha:(dark ? 0.10 : 0.18) * hi].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
    rimLayer.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.75 * hi].CGColor,
                        (id)[UIColor colorWithWhite:1 alpha:0.12 * hi].CGColor,
                        (id)[UIColor colorWithWhite:1 alpha:0.08 * hi].CGColor,
                        (id)[UIColor colorWithWhite:1 alpha:0.45 * hi].CGColor];
    rimLayer.locations = @[@0, @0.42, @0.62, @1];
    CGFloat lw = 1.1;
    rimMask.lineWidth = lw;
    rimMask.path = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(b, lw / 2, lw / 2) cornerRadius:MAX(radius - lw / 2, 0)].CGPath;
    [CATransaction commit];
}

// Glass on a material view itself. `below`: insert under this layer (content).
static void UpdateDecor(UIView *v, CALayer *below) {
    if (!v.window) return;
    NSNumber *areaN = objc_getAssociatedObject(v, &kAreaKey);
    if (!areaN) { areaN = @(AreaForView(v)); objc_setAssociatedObject(v, &kAreaKey, areaN, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    int area = areaN.intValue;

    // The dock is several stacked materials of slightly different sizes;
    // decorating each of them draws overlapping shapes. The dock gets exactly
    // one glass shape from the SBDockView hook instead.
    if (area == LGAreaDock) { RemoveDecor(v); return; }

    CGRect b = v.bounds;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat radius = CornerRadiusFor(v);
    BOOL fullScreen = b.size.width >= screen.width * 0.9 && b.size.height >= screen.height * 0.6;
    BOOL ok = gEnabled && gAreaOn[area] && !fullScreen && radius >= 6 && b.size.width >= 24 && b.size.height >= 24;
    if (area == LGAreaApp && radius < 8) ok = NO;   // only rounded menus, alerts, popovers in apps
    if (!ok) { RemoveDecor(v); return; }

    ApplyDecor(v, &kDecorKey, v.layer, b, radius, below, nil);
}

// ------------------------------------------------------------------- dock ---

static char kDockDecorKey;

static BOOL IsMaterial(UIView *v) {
    static Class mt, wp;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ mt = objc_getClass("MTMaterialView"); wp = objc_getClass("SBWallpaperEffectView"); });
    return (mt && [v isKindOfClass:mt]) || (wp && [v isKindOfClass:wp]) || [v isKindOfClass:UIVisualEffectView.class];
}

// The view that draws the dock's background: SBDockView's backgroundView, or
// else its largest material / background subview.
static UIView *DockBackground(UIView *dock) {
    UIView *bg = nil;
    @try { id v = [dock valueForKey:@"backgroundView"]; if ([v isKindOfClass:UIView.class]) bg = v; }
    @catch (NSException *e) { bg = nil; }
    if (bg && [bg isDescendantOfView:dock] && bg.bounds.size.width >= 100) return bg;
    bg = nil;
    CGFloat best = 0;
    for (UIView *s in dock.subviews) {
        NSString *n = NSStringFromClass(s.class);
        if (!IsMaterial(s) && ![n containsString:@"Background"] && ![n containsString:@"Platter"]) continue;
        CGFloat area = s.bounds.size.width * s.bounds.size.height;
        if (area > best) { best = area; bg = s; }
    }
    return bg;
}

static void DecorateDock(UIView *dock) {
    UIView *bg = dock.window ? DockBackground(dock) : nil;
    CALayer *old = objc_getAssociatedObject(dock, &kDockDecorKey);
    if (!bg || !gEnabled || !gAreaOn[LGAreaDock] || !bg.superview || bg.hidden || bg.alpha < 0.01) {
        if (old) { [old removeFromSuperlayer]; objc_setAssociatedObject(dock, &kDockDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        return;
    }
    // Rounded (floating dock on Face ID iPhones) or square (full width).
    CGFloat radius = CornerRadiusFor(bg);
    if (radius <= 0) for (UIView *s in bg.subviews) if (s.layer.cornerRadius > radius && CGRectEqualToRect(s.frame, bg.bounds)) radius = s.layer.cornerRadius;
    radius = MIN(radius, MIN(bg.bounds.size.width, bg.bounds.size.height) / 2);
    // Directly above the background, below the icons.
    ApplyDecor(dock, &kDockDecorKey, bg.superview.layer, bg.frame, radius, nil, bg.layer);
}

// Re-applies after a settings change: walks the view tree of every window.
static void Refresh(UIView *v) {
    for (UIView *s in v.subviews) Refresh(s);
    if (IsMaterial(v) || [NSStringFromClass(v.class) containsString:@"DockView"]) [v setNeedsLayout];
}

static void RefreshAll(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
        if ([scene isKindOfClass:UIWindowScene.class])
            for (UIWindow *w in ((UIWindowScene *)scene).windows) Refresh(w);
}

// ------------------------------------------------------------------- hooks ---

@interface MTMaterialView : UIView
- (void)setWeighting:(double)weighting;
@end
@interface SBWallpaperEffectView : UIView
@end
@interface SBDockView : UIView
@end

%group SBMaterials

%hook MTMaterialView

- (void)layoutSubviews {
    %orig;
    UpdateDecor(self, nil);
}

- (void)didMoveToWindow {
    %orig;
    objc_setAssociatedObject(self, &kAreaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // re-detect area
    [self setNeedsLayout];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    [self setNeedsLayout];
}

// More Clear: scale down how strong the system material is drawn. Scaling (not
// replacing) keeps SpringBoard's own fade-in animations working.
- (void)setWeighting:(double)weighting {
    if (gEnabled && gGlass < 0.5f) {
        NSNumber *a = objc_getAssociatedObject(self, &kAreaKey);
        if (!a || gAreaOn[a.intValue]) weighting *= 0.35 + 0.65 * (gGlass / 0.5);
    }
    %orig(weighting);
}

%end

%end

// SpringBoard's other frosted background (blurred wallpaper), used for the dock
// and folder icons on some devices.
%group SBWallpaperEffect

%hook SBWallpaperEffectView

- (void)layoutSubviews {
    %orig;
    UpdateDecor(self, nil);
}

- (void)didMoveToWindow {
    %orig;
    objc_setAssociatedObject(self, &kAreaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self setNeedsLayout];
}

%end

%end

%group Dock

%hook SBDockView

- (void)layoutSubviews {
    %orig;
    DecorateDock(self);
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    [self setNeedsLayout];
}

%end

%end

%group Effects

%hook UIVisualEffectView

- (void)layoutSubviews {
    %orig;
    if ([self.effect isKindOfClass:UIBlurEffect.class]) UpdateDecor(self, self.contentView.layer);
    else RemoveDecor(self);
}

- (void)didMoveToWindow {
    %orig;
    objc_setAssociatedObject(self, &kAreaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self setNeedsLayout];
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    %orig;
    [self setNeedsLayout];
}

%end

%end

// ------------------------------------------------------------------- icons ---

// -[SBIcon generateIconImageWithInfo:] (iOS 13 - 17). Its argument is this
// struct; the hook is only installed when the method's type encoding says so.
typedef struct { CGSize size; CGFloat scale; CGFloat continuousCornerRadius; } LGIconImageInfo;
typedef UIImage *(*LGGenerateFn)(id, SEL, LGIconImageInfo);

static __thread int gIconDepth = 0;   // a subclass calling super must not restyle twice

static UIImage *StyleIconImage(UIImage *image, CGFloat cornerRadius) {
    CGImageRef src = image.CGImage;
    if (!src) return image;
    size_t w = CGImageGetWidth(src), h = CGImageGetHeight(src);
    if (w < 16 || h < 16 || w > 2048 || h > 2048) return image;
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(NULL, w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrderDefault);
    CGColorSpaceRelease(cs);
    if (!ctx) return image;
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), src);
    uint8_t *data = CGBitmapContextGetData(ctx);
    if (data) {
        lg_params p = { gIconStyle, { gTint[0], gTint[1], gTint[2] }, gIconGlass ? 0.55f + 0.45f * gHighlights : 0,
                        cornerRadius > 0 ? (float)(cornerRadius * image.scale / w) : 0.225f };
        // CG memory is top row first, which is what the styler expects.
        lg_style_icon(data, (int)w, (int)h, CGBitmapContextGetBytesPerRow(ctx), &p);
    }
    CGImageRef out = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!out) return image;
    UIImage *result = [UIImage imageWithCGImage:out scale:image.scale orientation:image.imageOrientation];
    CGImageRelease(out);
    return result ?: image;
}

static BOOL ShouldStyleIcon(id icon) {
    if (!gEnabled || !gIconsOn) return NO;
    if (gIconStyle == LG_DEFAULT && !gIconGlass) return NO;
    NSString *n = NSStringFromClass([icon class]);
    // Folders are drawn from their apps' icons; widgets are not icons.
    return ![n containsString:@"Folder"] && ![n containsString:@"Widget"];
}

static void HookGenerateIconImage(Class cls) {
    SEL sel = NSSelectorFromString(@"generateIconImageWithInfo:");
    unsigned int count = 0;
    Method *list = class_copyMethodList(cls, &count);
    Method m = NULL;
    for (unsigned int i = 0; i < count; i++) if (method_getName(list[i]) == sel) { m = list[i]; break; }
    free(list);
    if (!m) return;   // inherits it: the superclass's hook covers it

    const char *types = method_getTypeEncoding(m);
    if (!types || types[0] != '@' || !strstr(types, "={CGSize=dd}dd}")) {
        NSLog(@"[Lucent] %@ generateIconImageWithInfo: has an unexpected signature (%s); icons left alone", cls, types);
        return;
    }
    __block LGGenerateFn orig = NULL;
    IMP replacement = imp_implementationWithBlock(^UIImage *(id self, LGIconImageInfo info) {
        gIconDepth++;
        UIImage *img = orig(self, sel, info);
        gIconDepth--;
        if (gIconDepth == 0 && img && ShouldStyleIcon(self)) img = StyleIconImage(img, info.continuousCornerRadius);
        return img;
    });
    orig = (LGGenerateFn)method_setImplementation(m, replacement);
}

static void HookIcons(void) {
    Class base = objc_getClass("SBIcon");
    if (!base) return;
    int n = objc_getClassList(NULL, 0);
    Class *classes = (Class *)malloc(sizeof(Class) * n);
    n = objc_getClassList(classes, n);
    for (int i = 0; i < n; i++) {
        for (Class c = classes[i]; c; c = class_getSuperclass(c))
            if (c == base) { HookGenerateIconImage(classes[i]); break; }
    }
    free(classes);
}

// ------------------------------------------------------------------- setup ---

%ctor {
    @autoreleasepool {
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"";
        gIsSpringBoard = [bundleID isEqualToString:@"com.apple.springboard"];
        BOOL isApp = [NSBundle.mainBundle.bundlePath hasSuffix:@".app"];
        if (!gIsSpringBoard && !isApp) return;

        LoadPrefs();
        if (!gEnabled) return;   // nothing is hooked; switching on needs a respring / app relaunch

        if (!gIsSpringBoard && !gAreaOn[LGAreaApp]) return;   // apps: only for glass menus
        if (gIsSpringBoard) {
            if (objc_getClass("MTMaterialView")) %init(SBMaterials);
            if (objc_getClass("SBWallpaperEffectView")) %init(SBWallpaperEffect);
            if (objc_getClass("SBDockView")) %init(Dock);
            HookIcons();
        }
        %init(Effects);

        int token;
        notify_register_dispatch(kChanged, &token, dispatch_get_main_queue(), ^(int t) {
            LoadPrefs();
            RefreshAll();
        });
    }
}
