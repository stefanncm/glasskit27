// GlassKit 27: a Liquid Glass look for iOS 15 - 17 (Dopamine rootless / roothide).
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
#import <dlfcn.h>
#import "LGIconStyler.h"

// Private: a layer whose contents are marked opaque is drawn as fully solid.
@interface CALayer (GK27Private)
@property (nonatomic) BOOL contentsOpaque;
@end

#define kDomain  @"com.stefanncm.glasskit27.prefs"
#define kChanged "com.stefanncm.glasskit27.prefs/changed"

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
static BOOL  gRoundCC = YES;
static BOOL  gLockWidgets = YES, gLockWidgetsRect = NO;   // glass on lock screen widgets (round / rectangular)
static float gTodayBlur = 1, gLibraryBlur = 1;   // blur behind the widgets page / App Library, 0..1
static int   gHomePage = 0;                      // 1 = widgets page on screen, 2 = App Library         // iOS 26/27-style round Control Center modules
static BOOL  gDebug = NO;            // save menu / Control Center structure to a file
static int   gIconCalls[3], gIconStyledCount;   // icon hook counters, for the diagnostic
static NSMutableArray *gIconHookLog;
static int   gDebugMenus = 0, gDebugSliders = 0, gDebugPages = 0;
static NSMutableSet *gDebugSeen;

static NSDictionary *TintColors(void) {
    return @{ @"blue": @[@0.25, @0.55, @1.0],  @"purple": @[@0.62, @0.42, @1.0], @"pink": @[@1.0, @0.38, @0.62],
              @"red": @[@1.0, @0.33, @0.30],   @"orange": @[@1.0, @0.60, @0.20], @"yellow": @[@1.0, @0.82, @0.20],
              @"green": @[@0.30, @0.82, @0.40], @"mint": @[@0.30, @0.88, @0.78],  @"teal": @[@0.25, @0.75, @0.90],
              @"graphite": @[@0.62, @0.64, @0.68] };
}

static BOOL PBool(NSDictionary *p, NSString *k, BOOL d) { id v = p[k]; return [v respondsToSelector:@selector(boolValue)] ? [v boolValue] : d; }
static float PFloat(NSDictionary *p, NSString *k, float d) { id v = p[k]; return [v respondsToSelector:@selector(floatValue)] ? [v floatValue] : d; }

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

static void LoadPrefs(void) {
    static dispatch_once_t once; dispatch_once(&once, ^{ MigrateOldSettings(); });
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
    gRoundCC = PBool(p, @"roundCC", YES);
    gLockWidgets     = PBool(p, @"lockWidgets", YES);
    gLockWidgetsRect = PBool(p, @"lockWidgetsRect", NO);
    gTodayBlur   = fminf(fmaxf(PFloat(p, @"todayBlur", 100) / 100.f, 0), 1);
    gLibraryBlur = fminf(fmaxf(PFloat(p, @"libraryBlur", 100) / 100.f, 0), 1);
    gAreaOn[LGAreaApp]    = PBool(p, @"apps", YES);
    gIconsOn   = PBool(p, @"icons", YES);
    gIconStyle = (int)PFloat(p, @"iconStyle", LG_DEFAULT);
    if (gIconStyle < LG_DEFAULT || gIconStyle > LG_TINT_DARK) gIconStyle = LG_DEFAULT;
    gIconGlass = PBool(p, @"iconGlass", YES);
    BOOL debugWasOn = gDebug;
    gDebug     = PBool(p, @"debug", NO);
    if (gDebug && !debugWasOn) { gDebugMenus = 0; gDebugSliders = 0; gDebugPages = 0; [gDebugSeen removeAllObjects]; }
    // Tint colour: a hex colour from the colour picker ("#RRGGBB"), or one of the
    // named colours of versions before 1.0.27.
    NSString *hex = [p[@"tintColor"] isKindOfClass:NSString.class] ? p[@"tintColor"] : nil;
    unsigned int rgb = 0;
    if (hex.length == 7 && [hex hasPrefix:@"#"] && [[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&rgb]) {
        gTint[0] = ((rgb >> 16) & 0xFF) / 255.f; gTint[1] = ((rgb >> 8) & 0xFF) / 255.f; gTint[2] = (rgb & 0xFF) / 255.f;
    } else {
        NSArray *t = TintColors()[[p[@"tint"] isKindOfClass:NSString.class] ? p[@"tint"] : @"blue"] ?: TintColors()[@"blue"];
        for (int i = 0; i < 3; i++) gTint[i] = [t[i] floatValue];
    }
}

// The full-screen blur behind the widgets page (Today view) or the App Library:
// 1 / 2, else 0. Recognised by the views it sits in, or, for a blur the two
// pages share, by which page is on screen.
// One light/dark decision for every tint: the system's appearance. Views'
// own traits can't be used, because lock screen widgets and Control Center
// report light even in dark mode, which tinted them white next to dark glass.
static BOOL LGDark(void) {
    return UIScreen.mainScreen.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
}

// More Tinted: from the middle of the slider to the far right the glass fills
// in with near-black (in dark and light mode), up to 88% at the end.
static float MoreTintedAlpha(void) {
    if (gGlass <= 0.5f) return 0;
    float t = (gGlass - 0.5f) / 0.5f;
    return 0.88f * t * (2.f - t) * 0.5f + 0.88f * t * 0.5f;   // eases in, reaches 0.88
}

static int HomeBackdropKind(UIView *v) {
    if (!gIsSpringBoard) return 0;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    if (v.bounds.size.width < screen.width * 0.9 || v.bounds.size.height < screen.height * 0.9) return 0;
    int depth = 0;
    BOOL homeScreen = NO;
    for (UIView *s = v.superview; s && depth < 16; s = s.superview, depth++) {
        NSString *n = NSStringFromClass(s.class);
        if ([n containsString:@"Today"]) return 1;
        if ([n containsString:@"Library"]) return 2;
        if ([n containsString:@"HomeScreen"] || [n containsString:@"RootFolder"] || [n containsString:@"IconList"]) homeScreen = YES;
        if ([n containsString:@"ControlCenter"] || [n containsString:@"CoverSheet"] || ([n containsString:@"Folder"] && ![n containsString:@"RootFolder"])) return 0;
    }
    return homeScreen ? gHomePage : 0;
}

static char kRawWeightingKey;
static char kManagedDecorKey;   // glass drawn by a dedicated hook; the generic effect-view hook leaves it alone

// ------------------------------------------------------------- glass decor ---

// GlassKit 27's glass layers never take part in hit testing. Some widgets (iOS 17
// interactive widgets) find the tapped element by asking the layers under the
// finger; a glass layer on top must not answer instead of the widget.
@interface LGPassLayer : CALayer
@end
@implementation LGPassLayer
- (CALayer *)hitTest:(CGPoint)p { return nil; }
- (BOOL)containsPoint:(CGPoint)p { return NO; }
@end

// Touches are routed between processes by the render server: a tap goes to
// whichever process owns the topmost hit-testable layer under the finger.
// Widgets are drawn by their own process, so a SpringBoard glass layer on top
// of one took its taps (only long presses, handled by SpringBoard, worked).
// Mark every glass layer as not hit-testable for the render server too.
static void NoHitTesting(CALayer *layer) {
    static SEL sel;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ sel = NSSelectorFromString(@"setAllowsHitTesting:"); });
    if ([layer respondsToSelector:sel]) ((void (*)(id, SEL, BOOL))objc_msgSend)(layer, sel, NO);
    for (CALayer *sub in layer.sublayers) NoHitTesting(sub);
    if (layer.mask) NoHitTesting(layer.mask);
}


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
// Whether a layer (or one of its parents) is being animated in size, position
// or shape right now, e.g. while a Control Center module expands. The glass
// edge is only drawn on settled shapes: on the in-between shapes of such an
// animation it showed as ghost outlines. It comes back once the shape settles.
static BOOL ShapeIsAnimating(CALayer *l) {
    for (int i = 0; l && i < 6; i++, l = l.superlayer)
        for (NSString *k in l.animationKeys)
            if ([k hasPrefix:@"bounds"] || [k hasPrefix:@"position"] || [k hasPrefix:@"cornerRadius"] ||
                [k hasPrefix:@"transform"] || [k hasPrefix:@"frame"]) return YES;
    return NO;
}

static void ApplyDecor(UIView *owner, const void *key, CALayer *host, CGRect frame, CGFloat radius,
                       CALayer *below, CALayer *above, BOOL overContent) {
    CALayer *decor = objc_getAssociatedObject(owner, key);
    if (decor && ![decor.name isEqualToString:@"GK27Glass"]) {   // was drawn along an outline before
        [decor removeFromSuperlayer]; decor = nil;
    }
    CALayer *tint, *rimMask; CAGradientLayer *sheen, *rimLayer;
    if (!decor) {
        decor = [LGPassLayer layer];
        decor.name = @"GK27Glass";
        decor.allowsGroupOpacity = NO;
        tint = [CALayer layer];
        sheen = [CAGradientLayer layer];
        rimLayer = [CAGradientLayer layer];
        // The edge line is the border of a mask layer, so its corners use exactly
        // the same (continuous) rounding as the system view it sits on. A
        // separately drawn path has differently shaped corners on very round
        // shapes like the dock, and the real edge then pokes out behind it.
        rimMask = [CALayer layer];
        rimMask.backgroundColor = UIColor.clearColor.CGColor;
        rimMask.borderColor = UIColor.blackColor.CGColor;
        if (@available(iOS 13.0, *)) rimMask.cornerCurve = kCACornerCurveContinuous;
        rimLayer.mask = rimMask;
        rimLayer.startPoint = CGPointMake(0, 0); rimLayer.endPoint = CGPointMake(1, 1);
        sheen.startPoint = CGPointMake(0.5, 0); sheen.endPoint = CGPointMake(0.5, 0.55);
        for (CALayer *l in @[tint, sheen]) { l.masksToBounds = YES; if (@available(iOS 13.0, *)) l.cornerCurve = kCACornerCurveContinuous; }
        [decor addSublayer:tint]; [decor addSublayer:sheen]; [decor addSublayer:rimLayer];
        NoHitTesting(decor);
        objc_setAssociatedObject(owner, key, decor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        tint = decor.sublayers[0]; sheen = (CAGradientLayer *)decor.sublayers[1]; rimLayer = (CAGradientLayer *)decor.sublayers[2];
        rimMask = rimLayer.mask;
    }

    // Hidden while its shape is animating; looked at again shortly after.
    BOOL animating = ShapeIsAnimating(host);
    if (decor.hidden != animating) {
        [CATransaction begin]; [CATransaction setDisableActions:YES];
        decor.hidden = animating;
        [CATransaction commit];
    }
    if (animating) {
        __weak UIView *weakOwner = owner;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.45 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *o = weakOwner;
            [o setNeedsLayout];
            for (UIView *s in o.subviews) [s setNeedsLayout];
        });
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

    BOOL dark = LGDark();
    float tintAlpha = MoreTintedAlpha();
    if (overContent) tintAlpha = 0;   // on top of menu rows: never wash out their text
    float hi = gHighlights;
    CGRect b = { CGPointZero, frame.size };

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    decor.frame = frame;
    tint.frame = b; sheen.frame = b; rimLayer.frame = b; rimMask.frame = b;
    tint.cornerRadius = radius; sheen.cornerRadius = radius;
    tint.backgroundColor = [UIColor colorWithWhite:0.03 alpha:tintAlpha].CGColor;
    sheen.colors = @[(id)[UIColor colorWithWhite:1 alpha:(dark ? 0.10 : 0.18) * hi * (overContent ? 0.5 : 1)].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
    rimLayer.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.75 * hi].CGColor,
                        (id)[UIColor colorWithWhite:1 alpha:0.12 * hi].CGColor,
                        (id)[UIColor colorWithWhite:1 alpha:0.08 * hi].CGColor,
                        (id)[UIColor colorWithWhite:1 alpha:0.45 * hi].CGColor];
    rimLayer.locations = @[@0, @0.42, @0.62, @1];
    CGFloat lw = 1.1;
    rimMask.borderWidth = lw;
    rimMask.cornerRadius = radius;
    [CATransaction commit];
}

// Glass along a custom outline (a mask shape), for menus whose shape is not a
// rounded rectangle, like the Paste/Select menu with its pointer arrow. Edge
// light and a faint sheen only: it is drawn over the menu's rows.
static void ApplyPathDecor(UIView *owner, const void *key, CALayer *host, CGRect frame, CGPathRef path, CALayer *above) {
    CALayer *decor = objc_getAssociatedObject(owner, key);
    if (decor && ![decor.name isEqualToString:@"GK27GlassPath"]) { [decor removeFromSuperlayer]; decor = nil; }
    CAGradientLayer *sheen, *rim; CAShapeLayer *fillMask, *strokeMask;
    if (!decor) {
        decor = [LGPassLayer layer];
        decor.name = @"GK27GlassPath";
        sheen = [CAGradientLayer layer]; rim = [CAGradientLayer layer];
        fillMask = [CAShapeLayer layer]; strokeMask = [CAShapeLayer layer];
        fillMask.fillColor = UIColor.blackColor.CGColor;
        strokeMask.fillColor = UIColor.clearColor.CGColor;
        strokeMask.strokeColor = UIColor.blackColor.CGColor;
        sheen.mask = fillMask; rim.mask = strokeMask;
        sheen.startPoint = CGPointMake(0.5, 0); sheen.endPoint = CGPointMake(0.5, 0.55);
        rim.startPoint = CGPointMake(0, 0); rim.endPoint = CGPointMake(1, 1);
        [decor addSublayer:sheen]; [decor addSublayer:rim];
        NoHitTesting(decor);
        objc_setAssociatedObject(owner, key, decor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else {
        sheen = (CAGradientLayer *)decor.sublayers[0]; rim = (CAGradientLayer *)decor.sublayers[1];
        fillMask = (CAShapeLayer *)sheen.mask; strokeMask = (CAShapeLayer *)rim.mask;
    }
    if (decor.superlayer != host || (above && above.superlayer == host && [host.sublayers indexOfObject:decor] < [host.sublayers indexOfObject:above])) {
        [decor removeFromSuperlayer];
        if (above && above.superlayer == host) [host insertSublayer:decor above:above]; else [host addSublayer:decor];
    }
    BOOL dark = LGDark();
    float hi = gHighlights;
    CGRect b = { CGPointZero, frame.size };
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    decor.frame = frame;
    sheen.frame = b; rim.frame = b; fillMask.frame = b; strokeMask.frame = b;
    fillMask.path = path; strokeMask.path = path;
    strokeMask.lineWidth = 2.2;   // the outer half is cut off by the menu's own mask
    sheen.colors = @[(id)[UIColor colorWithWhite:1 alpha:(dark ? 0.05 : 0.09) * hi].CGColor, (id)[UIColor colorWithWhite:1 alpha:0].CGColor];
    rim.colors = @[(id)[UIColor colorWithWhite:1 alpha:0.75 * hi].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.12 * hi].CGColor,
                   (id)[UIColor colorWithWhite:1 alpha:0.08 * hi].CGColor, (id)[UIColor colorWithWhite:1 alpha:0.45 * hi].CGColor];
    rim.locations = @[@0, @0.42, @0.62, @1];
    [CATransaction commit];
}

// A shape mask (CAShapeLayer with a path) on this view's layer or its mask view.
static CAShapeLayer *ShapeMaskOf(UIView *v) {
    CALayer *m = v.layer.mask;
    if (!m && v.maskView) m = v.maskView.layer;
    if ([m isKindOfClass:CAShapeLayer.class] && ((CAShapeLayer *)m).path) return (CAShapeLayer *)m;
    for (CALayer *sub in m.sublayers)   // sometimes the shape is one level down
        if ([sub isKindOfClass:CAShapeLayer.class] && ((CAShapeLayer *)sub).path) return (CAShapeLayer *)sub;
    return nil;
}

// Control Center module tiles. A slider is: container > slider > ... > track
// material (full size, in a full-size parent) + fill material (full size, but
// inside a smaller clipping view that cuts its top off flat). Glass goes inside
// the track material only, so it has the track's exact, live shape (it also
// follows the expand animation) and sits below the fill.
static Class gCCContainerClass;
static UIView *CCContainerOf(UIView *v) {
    if (!gCCContainerClass) return nil;
    for (UIView *s = v.superview; s; s = s.superview) if ([s isKindOfClass:gCCContainerClass]) return s;
    return nil;
}
static char kCCDecorKey;   // a tile's own (top-level) glass, for tiles without a track
static BOOL SameSize(CGSize a, CGSize b) { return fabs(a.width - b.width) < 2 && fabs(a.height - b.height) < 2; }

// A slider's fill is a full-size rounded material inside a clipping view whose
// top edge is the fill level, so it must be square. The volume slider keeps a
// hidden twin whose clipping view is rounded; when they swap (collapsing the
// expanded view, switching outputs) the rounding can end up on the visible one
// and the fill shows as a rounded blob (seen in a diagnostic file). Square any
// fill-clipping view that is shorter than its slider.
static void SquareSliderFillClips(UIView *root, CGFloat fullHeight, int depth) {
    static Class mt;
    if (!mt) mt = objc_getClass("MTMaterialView");
    for (UIView *v in root.subviews) {
        if (mt && v.clipsToBounds && v.layer.cornerRadius > 0 && v.bounds.size.height < fullHeight - 1) {
            for (UIView *c in v.subviews)
                if ([c isKindOfClass:mt] && c.frame.origin.y < -0.5 && c.bounds.size.height > v.bounds.size.height + 1) {
                    v.layer.cornerRadius = 0;
                    break;
                }
        }
        if (depth > 0) SquareSliderFillClips(v, fullHeight, depth - 1);
    }
}
// The unit a track belongs to: its slider view if it is in one (in the expanded
// volume view the slider is 140 pt wide inside a 333 pt container), else the
// module container.
static UIView *TrackUnit(UIView *v, UIView *container) {
    for (UIView *s = v.superview; s && s != container; s = s.superview) {
        NSString *n = NSStringFromClass(s.class);
        if ([n hasSuffix:@"SliderView"] && ![n hasPrefix:@"_"]) return s;
    }
    return container;
}
// A tile's frosted background: a material that fills its own parent view. That
// covers slider tracks, module backgrounds and the expanded music player (a
// 333x556 platter in an invisible 333x852 container). A slider's fill never
// qualifies: it always sits in a smaller clipping view.
static BOOL IsCCTrack(UIView *v, UIView *container) {
    if (!container || !v.superview) return NO;
    CGSize sz = v.bounds.size;
    return sz.width >= 40 && sz.height >= 40 && SameSize(sz, v.superview.bounds.size);
}

// ------------------------------------------------------------ More Clear ---
// The Liquid Glass slider's clear side, the same for every frosted background:
// at the default (middle) a background is drawn as iOS draws it; towards More
// Clear it thins to 35%. (More Tinted adds the shared tint layer in ApplyDecor.)
// It is applied actively whenever a background lays out, not only when iOS sets
// a strength, because many backgrounds (notifications, banners) get theirs once.
static BOOL gSettingWeighting;
static char kClearedBackdropKey;
static double ClearFactorMin(double lo) { return gGlass < 0.5f ? lo + (1.0 - lo) * (gGlass / 0.5f) : 1.0; }
static double ClearFactor(void) { return ClearFactorMin(0.77); }

// How far a background thins at More Clear, so they all end up equally clear.
// The dock and the widgets page use a light material: 35% of it matches. The
// others (notifications, Control Center, App Library, folders, lock screen
// widgets and buttons) use a much heavier one: at 35% they measured about four
// times darker than the dock, so they thin to 9%.
static char kSharedMaterialKey;
static double ClearFactorFor(UIView *v) {
    NSNumber *a = objc_getAssociatedObject(v, &kAreaKey);
    int area = a ? a.intValue : (v.window ? AreaForView(v) : LGAreaUnknown);
    if (area == LGAreaDock) return ClearFactor();
    // Menus measured 55% darker at 35%: 6% brings them to the dock's level.
    if (area == LGAreaMenu) return ClearFactorMin(0.13);
    // An open folder's panel already measures like the dock. A folder icon's
    // background (blurred-wallpaper glass) measured about three times darker.
    // Notifications (and the lock screen glass that copies them) measured 12%
    // darker at 9% strength against the dock's 9%: a little less still.
    // GlassKit 27's own copies on the lock screen buttons and widgets measured
    // lighter (6%) than real notifications (15%) at the same strength.
    if (area == LGAreaNotif && objc_getAssociatedObject(v, &kSharedMaterialKey)) return ClearFactorMin(0.40);
    if (area == LGAreaNotif) return ClearFactorMin(0.16);
    // Control Center buttons measured only 7% darker at 18%.
    if (area == LGAreaCC) return ClearFactorMin(0.50);
    // A folder icon's own blur measured 28% darker at 35%, like the heavy ones.
    if (area == LGAreaFolder && [NSStringFromClass(v.superview.class) containsString:@"FolderIconImageView"]) return ClearFactorMin(0.15);
    if (area == LGAreaFolder) {
        static Class wp; static dispatch_once_t once;
        dispatch_once(&once, ^{ wp = objc_getClass("SBWallpaperEffectView"); });
        return (wp && [v isKindOfClass:wp]) ? ClearFactorMin(0.15) : ClearFactor();
    }
    if (area == LGAreaWidget) {
        int depth = 0;
        for (UIView *s = v.superview; s && depth < 20; s = s.superview, depth++)
            if ([NSStringFromClass(s.class) containsString:@"Library"]) return ClearFactorMin(0.24);
        return ClearFactor();
    }
    return ClearFactorMin(0.24);
}

static BOOL ClearApplies(UIView *v) {
    if (!gEnabled) return NO;
    NSNumber *a = objc_getAssociatedObject(v, &kAreaKey);
    int area = a ? a.intValue : (v.window ? AreaForView(v) : LGAreaUnknown);
    if (area == LGAreaCC) {
        // Only a module's background, never a slider's fill.
        UIView *container = CCContainerOf(v);
        if (!container || !gAreaOn[LGAreaCC] || !IsCCTrack(v, container)) return NO;
        // Inside a slider (brightness, volume, the flashlight button): thin its
        // background track like the other buttons, never its white fill. The
        // track is a material placed directly in a _CCUIBaseSliderContentView;
        // the fill is a material inside a plain clipping view sized to the value.
        BOOL inSlider = NO;
        int depth = 0;
        for (UIView *s = v.superview; s && s != container && depth < 12; s = s.superview, depth++)
            if ([NSStringFromClass(s.class) containsString:@"Slider"]) { inSlider = YES; break; }
        if (!inSlider) return YES;
        return [NSStringFromClass(v.superview.class) containsString:@"SliderContentView"];
    }
    return area == LGAreaUnknown || area == LGAreaOther || gAreaOn[area];
}

static void ApplyClearWeighting(UIView *v) {
    if (!v.window || HomeBackdropKind(v)) return;   // the widgets page / App Library have their own sliders
    SEL get = NSSelectorFromString(@"weighting");
    if (![v respondsToSelector:get] || ![v respondsToSelector:@selector(setWeighting:)]) return;
    double cur = ((double (*)(id, SEL))objc_msgSend)(v, get);
    NSNumber *raw = objc_getAssociatedObject(v, &kRawWeightingKey);
    if (!raw) { raw = @(cur); objc_setAssociatedObject(v, &kRawWeightingKey, raw, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    double want = raw.doubleValue * (ClearApplies(v) ? ClearFactorFor(v) : 1.0);
    if (fabs(cur - want) < 0.002) return;
    gSettingWeighting = YES;
    ((void (*)(id, SEL, double))objc_msgSend)(v, @selector(setWeighting:), want);
    gSettingWeighting = NO;
}

// UIKit blur views have no strength to scale: fade their blur and tint layers
// together instead (a material's strength thins both), keeping the content.
static char kOrigAlphaKey;
static void ApplyClearToEffectView(UIView *v, BOOL decorated) {
    BOOL on = decorated && ClearApplies(v) && gGlass < 0.5f;
    if (!on && !objc_getAssociatedObject(v, &kClearedBackdropKey)) return;
    for (UIView *s in v.subviews) {
        NSString *n = NSStringFromClass(s.class);
        if (!([n containsString:@"VisualEffectBackdropView"] || [n containsString:@"VisualEffectSubview"])) continue;
        NSNumber *orig = objc_getAssociatedObject(s, &kOrigAlphaKey);
        if (on) {
            if (!orig) { orig = @(s.alpha); objc_setAssociatedObject(s, &kOrigAlphaKey, orig, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            CGFloat want = orig.doubleValue * ClearFactorFor(v);
            if (fabs(s.alpha - want) > 0.002) s.alpha = want;
        } else if (orig) {
            s.alpha = orig.doubleValue;
            objc_setAssociatedObject(s, &kOrigAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    objc_setAssociatedObject(v, &kClearedBackdropKey, on ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void ApplyClearToWallpaperGlass(UIView *v, BOOL decorated) {
    BOOL on = decorated && ClearApplies(v) && gGlass < 0.5f;
    if (!on && !objc_getAssociatedObject(v, &kClearedBackdropKey)) return;
    for (UIView *s in v.subviews) {
        NSNumber *orig = objc_getAssociatedObject(s, &kOrigAlphaKey);
        if (on) {
            if (!orig) { orig = @(s.alpha); objc_setAssociatedObject(s, &kOrigAlphaKey, orig, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
            CGFloat want = orig.doubleValue * ClearFactorFor(v);
            if (fabs(s.alpha - want) > 0.002) s.alpha = want;
        } else if (orig) {
            s.alpha = orig.doubleValue;
            objc_setAssociatedObject(s, &kOrigAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
    }
    objc_setAssociatedObject(v, &kClearedBackdropKey, on ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

// ------------------------------------------------- notification material ---
// Lock screen widgets and the flashlight/camera buttons get a real copy of the
// material notifications use (its recipe is read from a notification), so the
// Liquid Glass slider, the tint and the edges treat all three exactly alike.
static char kSharedTintKey, kWidgetMaterialKey, kButtonMaterialKey;
static long long gNotifRecipe = -1, gNotifConfig = -1;
static BOOL OnLockScreenAncestor(UIView *v) {
    int depth = 0;
    for (UIView *s = v.superview; s && depth < 30; s = s.superview, depth++)
        if ([NSStringFromClass(s.class) containsString:@"CoverSheet"]) return YES;
    return NO;
}
static NSHashTable *gSharedMaterials;

static UIView *NewNotifMaterial(void) {
    Class mt = objc_getClass("MTMaterialView");
    long long recipe = gNotifRecipe >= 0 ? gNotifRecipe : 1;   // 1: notifications
    long long config = gNotifConfig >= 0 ? gNotifConfig : 1;
    UIView *m = nil;
    SEL s1 = NSSelectorFromString(@"materialViewWithRecipe:configuration:"), s2 = NSSelectorFromString(@"materialViewWithRecipe:options:");
    if ([mt respondsToSelector:s1]) m = ((id (*)(id, SEL, long long, long long))objc_msgSend)(mt, s1, recipe, config);
    else if ([mt respondsToSelector:s2]) m = ((id (*)(id, SEL, long long, unsigned long long))objc_msgSend)(mt, s2, recipe, 2);
    if (!m) return nil;
    m.userInteractionEnabled = NO;
    m.clipsToBounds = YES;
    objc_setAssociatedObject(m, &kSharedMaterialKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(m, &kAreaKey, @(LGAreaNotif), OBJC_ASSOCIATION_RETAIN_NONATOMIC);   // follows the Notifications switch
    if (!gSharedMaterials) gSharedMaterials = [NSHashTable weakObjectsHashTable];
    [gSharedMaterials addObject:m];
    return m;
}

// Remembers a notification's recipe; materials made before that are updated.
static void NoteNotifMaterial(UIView *m) {
    if (gNotifRecipe >= 0 || !OnLockScreenAncestor(m)) return;
    SEL r = NSSelectorFromString(@"recipe"), c = NSSelectorFromString(@"configuration");
    if (![m respondsToSelector:r]) return;
    gNotifRecipe = ((long long (*)(id, SEL))objc_msgSend)(m, r);
    if ([m respondsToSelector:c]) gNotifConfig = ((long long (*)(id, SEL))objc_msgSend)(m, c);
    SEL setR = NSSelectorFromString(@"setRecipe:"), setC = NSSelectorFromString(@"setConfiguration:");
    for (UIView *x in gSharedMaterials.allObjects) {
        if (gNotifConfig >= 0 && [x respondsToSelector:setC]) ((void (*)(id, SEL, long long))objc_msgSend)(x, setC, gNotifConfig);
        if ([x respondsToSelector:setR]) ((void (*)(id, SEL, long long))objc_msgSend)(x, setR, gNotifRecipe);
    }
}

// Puts (or removes) the shared material at frame inside parent, below `below`.
static UIView *PlaceNotifMaterial(UIView *owner, char *key, UIView *parent, UIView *below, CGRect frame, CGFloat radius, BOOL want) {
    UIView *m = objc_getAssociatedObject(owner, key);
    if (!want) {
        [m removeFromSuperview];
        objc_setAssociatedObject(owner, key, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return nil;
    }
    if (!m) {
        m = NewNotifMaterial();
        if (!m) return nil;
        objc_setAssociatedObject(owner, key, m, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (m.superview != parent || (below && parent.subviews.count && [parent.subviews indexOfObject:m] + 1 != [parent.subviews indexOfObject:below]) || (!below && parent.subviews.firstObject != m)) {
        [m removeFromSuperview];
        if (below && below.superview == parent) [parent insertSubview:m belowSubview:below];
        else [parent insertSubview:m atIndex:0];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    m.frame = frame;
    m.layer.cornerRadius = radius;
    if (@available(iOS 13.0, *)) m.layer.cornerCurve = kCACornerCurveContinuous;
    // More Tinted: the same tint the other glass gets.
    CALayer *tint = objc_getAssociatedObject(m, &kSharedTintKey);
    if (!tint) { tint = [LGPassLayer layer]; objc_setAssociatedObject(m, &kSharedTintKey, tint, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    if (tint.superlayer != m.layer || m.layer.sublayers.lastObject != tint) { [tint removeFromSuperlayer]; [m.layer addSublayer:tint]; }
    float tintAlpha = MoreTintedAlpha();
    tint.frame = m.bounds;
    tint.backgroundColor = [UIColor colorWithWhite:0.03 alpha:tintAlpha].CGColor;
    [CATransaction commit];
    return m;
}


// iOS 26/27-style round Control Center modules: single buttons become circles,
// sliders and wide modules capsules (also when expanded), big tiles rounded
// squares with large corners. Only the module's outline and the full-size
// layers inside it are rounded, never a slider's fill-clipping view (rounding
// that one turns the fill into a blob).
static CGFloat RoundCCRadius(CGSize sz) {
    CGFloat mn = MIN(sz.width, sz.height), mx = MAX(sz.width, sz.height);
    if (mn <= 0) return 0;
    (void)mx;
    if (mn <= 80) return mn / 2;          // single buttons: circle; small sliders, wide tiles: capsule
    return MIN(mn * 0.3, 56);             // big tiles and expanded modules: rounded rectangle
}

// Set a view's corner radius the way UIKit / Materials do it, so frosted views
// also round their inner backdrop layers (setting layer.cornerRadius alone left
// the visible blur with its old corners while the glass edge used the new ones).
static void SetContinuousRadius(UIView *v, CGFloat r) {
    static SEL sel;
    if (!sel) sel = NSSelectorFromString(@"_setContinuousCornerRadius:");
    if ([v respondsToSelector:sel]) ((void (*)(id, SEL, CGFloat))objc_msgSend)(v, sel, r);
    else v.layer.cornerRadius = r;
    if (fabs(v.layer.cornerRadius - r) > 0.5) v.layer.cornerRadius = r;
    if (@available(iOS 13.0, *)) v.layer.cornerCurve = kCACornerCurveContinuous;
}

// Whether a view's rounding differs from r. Checks the layer and UIKit's own
// continuous corner radius: they can differ, and some views (Control Center
// buttons) pass the latter on to their "on" background (the Screen Recording
// button: layer 36, continuous radius 20, white background 20).
static BOOL RadiusDiffers(UIView *v, CGFloat r) {
    if (fabs(v.layer.cornerRadius - r) > 0.5) return YES;
    if ([v respondsToSelector:@selector(_continuousCornerRadius)]) {
        CGFloat c = ((CGFloat (*)(id, SEL))objc_msgSend)(v, @selector(_continuousCornerRadius));
        if (c > 0 && fabs(c - r) > 0.5) return YES;
    }
    return NO;
}

static void RoundFullSize(UIView *v, CGSize full, CGFloat r, int depth) {
    // In small modules every full-size layer is rounded, also ones without a
    // radius yet (the Screen Recording button's "on" background); in big ones
    // only those already rounded, so square content is never cut.
    BOOL small = MIN(full.width, full.height) <= 80;
    for (UIView *s in v.subviews) {
        // The volume slider keeps a hidden twin at an offset: same size counts.
        if (SameSize(s.bounds.size, full) && (small || s.layer.cornerRadius > 0) && RadiusDiffers(s, r))
            SetContinuousRadius(s, r);
        if (depth > 0) RoundFullSize(s, full, r, depth - 1);
    }
}

static void RoundSliders(UIView *v, int depth) {
    for (UIView *s in v.subviews) {
        NSString *n = NSStringFromClass(s.class);
        if ([n hasSuffix:@"SliderView"] && ![n hasPrefix:@"_"]) {
            // A slider is rounded by its own size (in the expanded volume view
            // it sits in a wider container).
            CGFloat r = MIN(s.bounds.size.width, s.bounds.size.height) / 2;   // sliders are capsules
            if (r > 0) {
                if (RadiusDiffers(s, r)) SetContinuousRadius(s, r);
                RoundFullSize(s, s.bounds.size, r, 8);
                // Wrappers around the slider of the same size (the flashlight
                // slider sits in a rounded wrapper view) and the backgrounds in
                // them take the capsule too, or their own corners show behind it.
                for (UIView *a = s.superview; a && a != v.superview; a = a.superview) {
                    if (!SameSize(a.bounds.size, s.bounds.size)) break;
                    if (a.layer.cornerRadius > 0 && RadiusDiffers(a, r)) SetContinuousRadius(a, r);
                    RoundFullSize(a, a.bounds.size, r, 3);
                    if (a == v) break;
                }
                SquareSliderFillClips(s, s.bounds.size.height, 8);
            }
            continue;
        }
        if (depth > 0) RoundSliders(s, depth - 1);
    }
}

static BOOL HasSlider(UIView *v, int depth) {
    for (UIView *s in v.subviews) {
        NSString *n = NSStringFromClass(s.class);
        if ([n hasSuffix:@"SliderView"] && ![n hasPrefix:@"_"]) return YES;
        if (depth > 0 && HasSlider(s, depth - 1)) return YES;
    }
    return NO;
}

// The corner radius a module tile should have at its current size, or `stock`
// to keep iOS's own value. Decided by size (not by where the tile is), so it
// also gives the right value at the start of an expand/collapse animation, when
// Control Center sets the radius it animates to.
//  - slider tiles (tall, with a slider): capsule, small and expanded
//  - small tiles (up to 170 pt, the grid sizes 72 and 159): circle / capsule /
//    rounded square
//  - other expanded modules (menus, calculator, music): iOS's own radius
static CGFloat DesiredCCRadius(UIView *container, CGFloat stock) {
    CGSize sz = container.bounds.size;
    CGFloat mn = MIN(sz.width, sz.height), mx = MAX(sz.width, sz.height);
    if (mn <= 0) return stock;
    if (mx / mn >= 1.8 && HasSlider(container, 5)) return mn / 2;
    if (mx <= 170) return RoundCCRadius(sz);
    return stock;
}

// If v is a Control Center slider or one of its inner layers, the capsule radius
// for it (half the slider's short side), else -1. The fill-clipping view is a
// plain UIView that iOS never rounds, so it is not affected.
static CGFloat SliderCapsuleRadius(UIView *v) {
    if (!gEnabled || !gRoundCC || !gCCContainerClass) return -1;
    UIView *slider = nil;
    int i = 0;
    for (UIView *s = v; s && i < 8; s = s.superview, i++) {
        if ([s isKindOfClass:gCCContainerClass]) break;
        NSString *n = NSStringFromClass(s.class);
        if ([n hasSuffix:@"SliderView"] && ![n hasPrefix:@"_"]) { slider = s; break; }
    }
    if (!slider || !CCContainerOf(slider)) return -1;
    CGSize sz = slider.bounds.size;
    CGFloat mn = MIN(sz.width, sz.height);
    return mn > 0 ? mn / 2 : -1;
}

static void RoundCCModule(UIView *container) {
    if (!gEnabled || !gRoundCC || !container.window) return;
    CGSize full = container.bounds.size;
    CGFloat stock = container.layer.cornerRadius;
    if (ShapeIsAnimating(container.layer)) {   // look again once the expand/collapse has settled
        __weak UIView *weakContainer = container;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIView *c = weakContainer;
            if (c) RoundCCModule(c);
        });
    }
    CGFloat r = DesiredCCRadius(container, -1);
    // Expanded modules (other than sliders) keep iOS's own shapes: their menus
    // and calculator rows run to the edges. Their sliders are still capsules.
    if (r < 0) { (void)stock; RoundSliders(container, 6); SquareSliderFillClips(container, full.height, 10); return; }
    if (r <= 0) return;
    if (RadiusDiffers(container, r)) SetContinuousRadius(container, r);
    // Small tiles clip their contents to the round shape: some buttons (Screen
    // Recording) keep re-applying their own corners to their "on" background.
    static char kClipKey;
    BOOL compact = MAX(full.width, full.height) <= 170;
    if (compact && !container.layer.masksToBounds) {
        container.layer.masksToBounds = YES;
        objc_setAssociatedObject(container, &kClipKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    } else if (!compact && objc_getAssociatedObject(container, &kClipKey)) {
        container.layer.masksToBounds = NO;
        objc_setAssociatedObject(container, &kClipKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    RoundFullSize(container, full, r, 10);
    RoundSliders(container, 6);
    SquareSliderFillClips(container, full.height, 10);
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
    // Control Center: glass only inside a tile's track material (see above);
    // nothing else, so sliders' fills and expanded views are never touched.
    if (area == LGAreaCC) {
        UIView *container = CCContainerOf(v);
        static Class mt;
        if (!mt) mt = objc_getClass("MTMaterialView");
        if (container) RoundCCModule(container);
        // Inside a slider (brightness, volume, flashlight): the white fill is a
        // material of the track's size, so it can pass for the track; only a
        // material placed directly in a _CCUIBaseSliderContentView is the
        // track. And no More Tinted tint in sliders at all: the fill and the
        // flashlight's segments blend with what is under them and turn gray.
        BOOL inSlider = NO;
        for (UIView *s = v.superview; s && s != container; s = s.superview)
            if ([NSStringFromClass(s.class) containsString:@"Slider"]) { inSlider = YES; break; }
        BOOL sliderFill = inSlider && ![NSStringFromClass(v.superview.class) containsString:@"SliderContentView"];
        if (container && mt && [v isKindOfClass:mt] && !sliderFill && IsCCTrack(v, container) && gEnabled && gAreaOn[LGAreaCC]) {
            CGFloat r = CornerRadiusFor(v);
            if (r <= 0) r = CornerRadiusFor(TrackUnit(v, container));
            ApplyDecor(v, &kDecorKey, v.layer, v.bounds, MIN(r, MIN(v.bounds.size.width, v.bounds.size.height) / 2), nil, nil, inSlider);
            // The tile no longer needs top-level glass (it may predate the track).
            CALayer *own = objc_getAssociatedObject(container, &kCCDecorKey);
            if (own) { [own removeFromSuperlayer]; objc_setAssociatedObject(container, &kCCDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        } else RemoveDecor(v);
        if (container && gEnabled && gAreaOn[LGAreaCC]) SquareSliderFillClips(container, container.bounds.size.height, 8);
        return;
    }

    CGRect b = v.bounds;
    CGSize screen = UIScreen.mainScreen.bounds.size;
    CGFloat radius = CornerRadiusFor(v);

    // Menus (long-press menus, Paste/Select menus, many popovers) have a square
    // blur, rounded by a container further up that clips it. Draw the glass in
    // that container's shape, directly above the branch holding the blur.
    if (radius < 6) {
        UIView *child = v;
        for (UIView *anc = v.superview; anc && anc != v.window; child = anc, anc = anc.superview) {
            if (child != v && [child.superview isKindOfClass:UIWindow.class]) break;
            CGFloat r = anc.layer.cornerRadius;
            CGRect ab = anc.bounds;
            BOOL clips = anc.clipsToBounds || anc.layer.masksToBounds || anc.layer.mask;
            CGRect vf = [v convertRect:v.bounds toView:anc];
            CGRect inter = CGRectIntersection(vf, ab);
            BOOL covers = ab.size.width * ab.size.height > 0 &&
                          inter.size.width * inter.size.height >= 0.85 * ab.size.width * ab.size.height;
            if (clips && r >= 6 && covers) {
                BOOL fs = ab.size.width >= screen.width * 0.9 && ab.size.height >= screen.height * 0.6;
                if (gEnabled && gAreaOn[area] && !fs && ab.size.width >= 24 && ab.size.height >= 24) {
                    ApplyDecor(v, &kDecorKey, anc.layer, ab, MIN(r, MIN(ab.size.width, ab.size.height) / 2), nil, child.layer, YES);
                    return;
                }
                break;
            }
            if (!covers) break;   // the blur is only part of this view: stop looking
            if ([anc isKindOfClass:UIWindow.class]) break;
        }
    }
    // Shaped by a mask outline (the blur itself or a container it covers).
    if (radius < 6 && gEnabled && gAreaOn[area]) {
        UIView *child = nil;
        for (UIView *t = v; t && ![t isKindOfClass:UIWindow.class]; child = t, t = t.superview) {
            if (t != v) {
                CGRect vf = [v convertRect:v.bounds toView:t], tb = t.bounds, inter = CGRectIntersection(vf, tb);
                if (!(tb.size.width * tb.size.height > 0 && inter.size.width * inter.size.height >= 0.85 * tb.size.width * tb.size.height)) break;
            }
            CAShapeLayer *shape = ShapeMaskOf(t);
            if (!shape) continue;
            CGRect sb = t.bounds;
            BOOL fs = sb.size.width >= screen.width * 0.9 && sb.size.height >= screen.height * 0.6;
            if (fs || sb.size.width < 24 || sb.size.height < 24) break;
            // The mask's frame is in t's coordinates; draw in t (above the blur's
            // branch), or inside the blur itself when the mask is its own.
            CALayer *host = t.layer;
            CALayer *above = (t == v) ? nil : child.layer;
            if (t == v) above = nil;
            ApplyPathDecor(v, &kDecorKey, host, shape.frame, shape.path, above);
            if (t == v) {   // inside the blur: keep it under the content
                CALayer *d = objc_getAssociatedObject(v, &kDecorKey);
                if (below && below.superlayer == host && d) { [d removeFromSuperlayer]; [host insertSublayer:d below:below]; }
            }
            return;
        }
    }
    BOOL fullScreen = b.size.width >= screen.width * 0.9 && b.size.height >= screen.height * 0.6;
    BOOL ok = gEnabled && gAreaOn[area] && !fullScreen && radius >= 6 && b.size.width >= 24 && b.size.height >= 24;
    if (area == LGAreaApp && radius < 8) ok = NO;   // only rounded menus, alerts, popovers in apps
    if (!ok) { RemoveDecor(v); return; }

    // A notification's material fades its whole layer when thinned (More
    // Clear), glass edge included: draw the edge just above it instead.
    static Class mtc; if (!mtc) mtc = objc_getClass("MTMaterialView");
    if (area == LGAreaNotif && mtc && [v isKindOfClass:mtc] && v.superview && v.layer.superlayer == v.superview.layer &&
        CGAffineTransformIsIdentity(v.transform)) {
        CALayer *inside = objc_getAssociatedObject(v, &kDecorKey);
        if (inside && inside.superlayer == v.layer) RemoveDecor(v);
        ApplyDecor(v, &kDecorKey, v.superview.layer, v.frame, radius, nil, v.layer, NO);
        return;
    }
    ApplyDecor(v, &kDecorKey, v.layer, b, radius, below, nil, NO);
}

// ------------------------------------------------------------------- dock ---

static char kDockDecorKey;

static BOOL IsMaterial(UIView *v) {
    static Class mt, wp;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ mt = objc_getClass("MTMaterialView"); wp = objc_getClass("SBWallpaperEffectView"); });
    return (mt && [v isKindOfClass:mt]) || (wp && [v isKindOfClass:wp]) || [v isKindOfClass:UIVisualEffectView.class];
}

// The frosted view that is actually visible as the dock: the largest visible
// material inside SBDockView (searched a few levels down).
static void FindLargestMaterial(UIView *v, int depth, UIView **best, CGFloat *bestArea) {
    for (UIView *s in v.subviews) {
        if (s.hidden || s.alpha < 0.01) continue;
        if (IsMaterial(s)) {
            CGFloat area = s.bounds.size.width * s.bounds.size.height;
            if (area > *bestArea) { *bestArea = area; *best = s; }
        }
        if (depth > 0) FindLargestMaterial(s, depth - 1, best, bestArea);
    }
}

static UIView *DockBackground(UIView *dock) {
    UIView *best = nil; CGFloat area = 0;
    FindLargestMaterial(dock, 5, &best, &area);
    if (best && best.bounds.size.width >= 100) return best;
    @try { id v = [dock valueForKey:@"backgroundView"]; if ([v isKindOfClass:UIView.class] && [v isDescendantOfView:dock]) return v; }
    @catch (NSException *e) {}
    return nil;
}

// The dock is built from more than one background layer (frosted views of
// slightly different frames). With glass on, GlassKit 27 keeps exactly one: the
// largest material gets the glass, and the dock's other background layers are
// hidden with an empty mask (not alpha or hidden, which SpringBoard animates).
static char kDockHiddenKey;
static CALayer *EmptyMask(void) { CALayer *m = [CALayer layer]; m.name = @"GK27Hide"; return m; }

static void CollectDockBackgrounds(UIView *v, int depth, NSMutableArray *out) {
    for (UIView *s in v.subviews) {
        NSString *n = NSStringFromClass(s.class);
        if ([n containsString:@"Icon"]) continue;   // the icons themselves
        BOOL background = IsMaterial(s) || [n containsString:@"Background"] || [n containsString:@"Platter"] ||
                          [n containsString:@"Highlight"] || [n containsString:@"Shadow"] || [n containsString:@"Effect"];
        if (background) [out addObject:s];
        else if (depth > 0) CollectDockBackgrounds(s, depth - 1, out);
    }
}

static void RestoreDockBackgrounds(UIView *dock) {
    NSHashTable *hidden = objc_getAssociatedObject(dock, &kDockHiddenKey);
    for (UIView *v in hidden.allObjects) if ([v.layer.mask.name isEqualToString:@"GK27Hide"]) v.layer.mask = nil;
    objc_setAssociatedObject(dock, &kDockHiddenKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DecorateDock(UIView *dock) {
    UIView *bg = dock.window ? DockBackground(dock) : nil;
    CALayer *decor = objc_getAssociatedObject(dock, &kDockDecorKey);
    if (!bg || !gEnabled || !gAreaOn[LGAreaDock]) {
        if (decor) { [decor removeFromSuperlayer]; objc_setAssociatedObject(dock, &kDockDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        RestoreDockBackgrounds(dock);
        return;
    }
    // Hide every other background layer of the dock, so only one shape shows.
    NSMutableArray *backgrounds = [NSMutableArray array];
    CollectDockBackgrounds(dock, 3, backgrounds);
    NSHashTable *hidden = objc_getAssociatedObject(dock, &kDockHiddenKey);
    if (!hidden) { hidden = [NSHashTable weakObjectsHashTable]; objc_setAssociatedObject(dock, &kDockHiddenKey, hidden, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    for (UIView *v in backgrounds) {
        if (v == bg || [bg isDescendantOfView:v] || [v isDescendantOfView:bg]) continue;
        if (!v.layer.mask) { v.layer.mask = EmptyMask(); [hidden addObject:v]; }
    }
    // The kept one must not be masked by an earlier pass.
    for (UIView *v = bg; v && v != dock; v = v.superview)
        if ([v.layer.mask.name isEqualToString:@"GK27Hide"]) v.layer.mask = nil;

    // Rounded (floating dock on Face ID iPhones) or square (full width).
    CGFloat radius = CornerRadiusFor(bg);
    radius = MIN(radius, MIN(bg.bounds.size.width, bg.bounds.size.height) / 2);
    // Drawn inside the kept material, on top of its blur, so it has exactly its
    // shape and moves with it.
    ApplyDecor(dock, &kDockDecorKey, bg.layer, bg.bounds, radius, nil, nil, NO);
}

// --------------------------------------------------------- control center ---

// Every Control Center module sits in a rounded container. Decorating the
// container (not the module's own background, which differs per module: the
// music module draws its own) gives every module exactly one glass edge.

static void DecorateCCModule(UIView *container) {
    RoundCCModule(container);
    CGRect b = container.bounds;
    CGFloat radius = CornerRadiusFor(container);
    for (UIView *s in container.subviews)   // rounding may be on a full-size child
        if (radius <= 0 && fabs(s.bounds.size.width - b.size.width) < 2 && fabs(s.bounds.size.height - b.size.height) < 2)
            radius = CornerRadiusFor(s);
    CGSize screen = UIScreen.mainScreen.bounds.size;
    BOOL ok = container.window && gEnabled && gAreaOn[LGAreaCC] && radius >= 6 && b.size.width >= 30 && b.size.height >= 30 &&
              !(b.size.width >= screen.width * 0.9 && b.size.height >= screen.height * 0.6);
    if (!ok) {
        CALayer *d = objc_getAssociatedObject(container, &kCCDecorKey);
        [d removeFromSuperlayer]; objc_setAssociatedObject(container, &kCCDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    // Tiles with a track material are decorated inside it (UpdateDecor). Only
    // tiles without one (the music module draws its own background) get glass
    // here: on top, edge light and faint sheen only, never a tint over content.
    static Class mt;
    if (!mt) mt = objc_getClass("MTMaterialView");
    BOOL hasTrack = NO;
    NSMutableArray *queue = [NSMutableArray arrayWithArray:container.subviews];
    for (int level = 0; level < 6 && queue.count && !hasTrack; level++) {
        NSMutableArray *next = [NSMutableArray array];
        for (UIView *v in queue) {
            if (mt && [v isKindOfClass:mt] && IsCCTrack(v, container) &&
                v.bounds.size.width * v.bounds.size.height >= 0.4 * b.size.width * b.size.height) { hasTrack = YES; break; }
            [next addObjectsFromArray:v.subviews];
        }
        queue = next;
    }
    CALayer *own = objc_getAssociatedObject(container, &kCCDecorKey);
    if (hasTrack) { [own removeFromSuperlayer]; objc_setAssociatedObject(container, &kCCDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); return; }
    CGFloat r = MIN(radius, MIN(b.size.width, b.size.height) / 2);
    ApplyDecor(container, &kCCDecorKey, container.layer, b, r, nil, nil, YES);
}

// ---------------------------------------------------------------- widgets ---

static char kWidgetDecorKey, kWidgetBlurKey, kWidgetContentKey, kWidgetAlphaKey;

// The widget's content: the outermost view inside the icon view that covers the
// widget's frame. Its corner radius is the widget's.
static UIView *WidgetContent(UIView *iconView, CGRect rect, UIView *skip, CGFloat *radius) {
    NSMutableArray *queue = [NSMutableArray arrayWithArray:iconView.subviews];
    UIView *found = nil;
    for (int level = 0; level < 4 && queue.count && !found; level++) {
        NSMutableArray *next = [NSMutableArray array];
        for (UIView *s in queue) {
            if (s == skip) continue;
            CGRect f = [s.superview convertRect:s.frame toView:iconView];
            if (fabs(f.size.width - rect.size.width) < 4 && fabs(f.size.height - rect.size.height) < 4) { found = s; break; }
            [next addObjectsFromArray:s.subviews];
        }
        queue = next;
    }
    *radius = 0;
    // The rounding may be on the content view or a little deeper.
    for (UIView *v = found; v && *radius <= 0; v = v.subviews.firstObject) {
        if (v.layer.cornerRadius > 4) *radius = v.layer.cornerRadius;
        if (!CGSizeEqualToSize(v.bounds.size, found.bounds.size)) break;
    }
    if (*radius <= 0) *radius = MIN(22, MIN(rect.size.width, rect.size.height) / 2);
    return found;
}

static char kWidgetRetryKey;
static void RetryWidgetLater(UIView *iconView) {
    int tries = [objc_getAssociatedObject(iconView, &kWidgetRetryKey) intValue];
    if (tries >= 8) return;
    objc_setAssociatedObject(iconView, &kWidgetRetryKey, @(tries + 1), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakView = iconView;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * (tries + 1) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [weakView setNeedsLayout];
    });
}

// The App Library's category boxes draw their dark background with a plain
// tinted layer (SBHLibraryCategoryPodBackgroundView), not a blur. At More Clear
// it measured about four times darker than the dock: fade it to a quarter.
static UIView *FindView(UIView *v, BOOL (^match)(UIView *));
static char kPodAlphaKey;
static void ApplyClearToLibraryPods(UIView *iconView) {
    if (![NSStringFromClass(iconView.class) containsString:@"LibraryPod"]) return;
    UIView *bg = FindView(iconView, ^BOOL(UIView *x) { return [NSStringFromClass(x.class) isEqualToString:@"SBHLibraryCategoryPodBackgroundView"]; });
    if (!bg) return;
    NSNumber *orig = objc_getAssociatedObject(bg, &kPodAlphaKey);
    if (gEnabled && gAreaOn[LGAreaWidget] && gGlass < 0.5f) {
        if (!orig) { orig = @(bg.alpha); objc_setAssociatedObject(bg, &kPodAlphaKey, orig, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
        CGFloat want = orig.doubleValue * ClearFactorMin(0.53);
        if (fabs(bg.alpha - want) > 0.002) bg.alpha = want;
    } else if (orig) {
        bg.alpha = orig.doubleValue;
        objc_setAssociatedObject(bg, &kPodAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    // More Tinted: the box background is not a blur, so darken it with a layer
    // of its shape just above it (under the icons).
    static char kPodTintKey;
    CALayer *tint = objc_getAssociatedObject(bg, &kPodTintKey);
    float a = (gEnabled && gAreaOn[LGAreaWidget]) ? MoreTintedAlpha() : 0;
    if (a <= 0 || !bg.superview) { [tint removeFromSuperlayer]; objc_setAssociatedObject(bg, &kPodTintKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); return; }
    if (!tint) {
        tint = [CALayer layer];
        tint.name = @"GK27PodTint";
        objc_setAssociatedObject(bg, &kPodTintKey, tint, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (tint.superlayer != bg.superview.layer) { [tint removeFromSuperlayer]; [bg.superview.layer insertSublayer:tint above:bg.layer]; }
    [CATransaction begin]; [CATransaction setDisableActions:YES];
    tint.frame = bg.frame;
    tint.cornerRadius = bg.layer.cornerRadius;
    tint.cornerCurve = bg.layer.cornerCurve;
    tint.backgroundColor = [UIColor colorWithWhite:0.03 alpha:a].CGColor;
    [CATransaction commit];
}

static void DecorateWidget(UIView *iconView) {
    ApplyClearToLibraryPods(iconView);
    id icon = [iconView respondsToSelector:@selector(icon)] ? [iconView performSelector:@selector(icon)] : nil;
    NSString *iconClass = icon ? NSStringFromClass([icon class]) : @"";
    // Widgets, and the App Library's category boxes, which are large icons too
    // (not frosted panels), so the panel glass never reaches them.
    BOOL isWidget = icon && ([iconClass containsString:@"Widget"] || [iconClass containsString:@"Library"] ||
                             [iconClass containsString:@"Pod"] || [iconClass containsString:@"Category"]);
    UIVisualEffectView *blur = objc_getAssociatedObject(iconView, &kWidgetBlurKey);
    UIView *content = objc_getAssociatedObject(iconView, &kWidgetContentKey);
    NSNumber *setAlpha = objc_getAssociatedObject(iconView, &kWidgetAlphaKey);

    if (isWidget && !iconView.window) return;   // decorated when it reaches the screen (didMoveToWindow)
    if (!isWidget || !gEnabled || !gAreaOn[LGAreaWidget]) {
        CALayer *d = objc_getAssociatedObject(iconView, &kWidgetDecorKey);
        [d removeFromSuperlayer]; objc_setAssociatedObject(iconView, &kWidgetDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [blur removeFromSuperview]; objc_setAssociatedObject(iconView, &kWidgetBlurKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        if (content && setAlpha && fabs(content.alpha - setAlpha.doubleValue) < 0.001) content.alpha = 1;
        objc_setAssociatedObject(iconView, &kWidgetAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }

    CGRect rect = iconView.bounds;
    if ([iconView respondsToSelector:@selector(iconImageFrame)])
        rect = ((CGRect (*)(id, SEL))objc_msgSend)(iconView, @selector(iconImageFrame));
    CGFloat radius;
    content = rect.size.width >= 40 && rect.size.height >= 40 ? WidgetContent(iconView, rect, blur, &radius) : nil;
    if (!content) {
        // Widgets are often laid out before they are sized or their content has
        // loaded, and may not be laid out again for a while: look again shortly.
        RetryWidgetLater(iconView);
        if (rect.size.width < 40 || rect.size.height < 40) return;
        radius = MIN(22, MIN(rect.size.width, rect.size.height) / 2);
    }
    objc_setAssociatedObject(iconView, &kWidgetContentKey, content, OBJC_ASSOCIATION_ASSIGN);

    // (Versions 1.0.3 - 1.0.9 also made widgets see-through by inserting a blur
    // view and lowering the widget's opacity. That changed the widget's view
    // hierarchy and stopped taps from reaching it, so it is gone; clean up any
    // leftover from those versions.)
    if (blur) { [blur removeFromSuperview]; objc_setAssociatedObject(iconView, &kWidgetBlurKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC); }
    if (content && setAlpha && fabs(content.alpha - setAlpha.doubleValue) < 0.001) content.alpha = 1;
    objc_setAssociatedObject(iconView, &kWidgetAlphaKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    // Glass edge and sheen on top of the widget.
    // Drawn on top of the widget, so like menus: edge light and a faint sheen, no
    // tint (More Tinted would otherwise cover and wash out the widget itself).
    ApplyDecor(iconView, &kWidgetDecorKey, iconView.layer, rect, radius, nil, nil, YES);
}

// Re-applies after a settings change: walks the view tree of every window.
static void Refresh(UIView *v) {
    for (UIView *s in v.subviews) Refresh(s);
    NSString *n = NSStringFromClass(v.class);
    if (IsMaterial(v) || [n containsString:@"DockView"] || [n isEqualToString:@"SBIconView"] || [n containsString:@"LibraryPodIconView"] || [n hasPrefix:@"CCUIContentModule"] ||
        [n containsString:@"CoverSheetButton"] || [n hasPrefix:@"CSQuickActions"] || [n hasPrefix:@"CHUISWidgetHost"]) [v setNeedsLayout];
    // Blur strength changes (widgets page / App Library sliders) apply right away.
    NSNumber *raw = objc_getAssociatedObject(v, &kRawWeightingKey);
    if (raw && [v respondsToSelector:@selector(setWeighting:)]) ((void (*)(id, SEL, double))objc_msgSend)(v, @selector(setWeighting:), raw.doubleValue);
}

// Every window of the app: scene windows plus the app's own list (SpringBoard
// keeps some windows, like the one of a long-press menu, outside the scenes).
static NSArray<UIWindow *> *AllWindows(void) {
    NSMutableOrderedSet *set = [NSMutableOrderedSet orderedSet];
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes)
        if ([scene isKindOfClass:UIWindowScene.class]) [set addObjectsFromArray:((UIWindowScene *)scene).windows];
    SEL sel = NSSelectorFromString(@"windows");
    id list = [UIApplication.sharedApplication respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(UIApplication.sharedApplication, sel) : nil;
    if ([list isKindOfClass:NSArray.class]) [set addObjectsFromArray:list];
    return set.array;
}

static void RefreshAll(void) {
    for (UIWindow *w in AllWindows()) Refresh(w);
}

// ------------------------------------------------------------- diagnostic ---

// With "Save Menu Structure" on, SpringBoard writes how a long-press menu and the
// Control Center sliders are built (views, layers, rounding, masks, effects) to
// /var/mobile/Documents/GlassKit27-debug.txt. At most 3 of each, then it stops.
static NSString *DescribeView(UIView *v) {
    NSMutableString *d = [NSMutableString stringWithFormat:@"%@ frame=%@ alpha=%.2f%@%@",
        NSStringFromClass(v.class), NSStringFromCGRect(v.frame), v.alpha, v.hidden ? @" HIDDEN" : @"",
        v.clipsToBounds ? @" clips" : @""];
    CALayer *l = v.layer;
    if (l.cornerRadius > 0) [d appendFormat:@" radius=%.1f", l.cornerRadius];
    if (@available(iOS 13.0, *)) if (l.cornerRadius > 0) [d appendFormat:@" curve=%@", l.cornerCurve];
    if ([v respondsToSelector:@selector(_continuousCornerRadius)]) {
        CGFloat r = ((CGFloat (*)(id, SEL))objc_msgSend)(v, @selector(_continuousCornerRadius));
        if (r > 0) [d appendFormat:@" contRadius=%.1f", r];
    }
    if (l.mask) {
        [d appendFormat:@" MASK=%@ maskFrame=%@", NSStringFromClass(l.mask.class), NSStringFromCGRect(l.mask.frame)];
        if ([l.mask isKindOfClass:CAShapeLayer.class] && ((CAShapeLayer *)l.mask).path)
            [d appendFormat:@" maskPath=%@", NSStringFromCGRect(CGPathGetBoundingBox(((CAShapeLayer *)l.mask).path))];
        if (l.mask.cornerRadius > 0) [d appendFormat:@" maskRadius=%.1f", l.mask.cornerRadius];
        if (l.mask.sublayers.count) [d appendFormat:@" maskSublayers=%lu", (unsigned long)l.mask.sublayers.count];
    }
    if (v.maskView) [d appendFormat:@" MASKVIEW=%@ %@", NSStringFromClass(v.maskView.class), NSStringFromCGRect(v.maskView.frame)];
    if ([v isKindOfClass:UIVisualEffectView.class]) {
        UIVisualEffectView *e = (UIVisualEffectView *)v;
        [d appendFormat:@" effect=%@", e.effect ? NSStringFromClass(e.effect.class) : @"nil"];
        SEL be = NSSelectorFromString(@"backgroundEffects");
        if ([e respondsToSelector:be]) {
            id list = ((id (*)(id, SEL))objc_msgSend)(e, be);
            if ([list isKindOfClass:NSArray.class] && [(NSArray *)list count]) {
                NSMutableArray *names = [NSMutableArray array];
                for (id x in (NSArray *)list) [names addObject:NSStringFromClass([x class])];
                [d appendFormat:@" backgroundEffects=[%@]", [names componentsJoinedByString:@","]];
            }
        }
    }
    SEL wsel = NSSelectorFromString(@"weighting"), rsel = NSSelectorFromString(@"recipe");
    if ([v respondsToSelector:wsel]) {
        [d appendFormat:@" weighting=%.2f", ((double (*)(id, SEL))objc_msgSend)(v, wsel)];
        NSNumber *raw = objc_getAssociatedObject(v, &kRawWeightingKey);
        if (raw) [d appendFormat:@" iosWeighting=%.2f", raw.doubleValue];
        if ([v respondsToSelector:rsel]) [d appendFormat:@" recipe=%lld", ((long long (*)(id, SEL))objc_msgSend)(v, rsel)];
    }
    if (IsMaterial(v)) {
        NSNumber *a = objc_getAssociatedObject(v, &kAreaKey);
        [d appendFormat:@" area=%@ clears=%@ factor=%.2f", a ?: @"?", ClearApplies(v) ? @"yes" : @"no", ClearFactorFor(v)];
        if (objc_getAssociatedObject(v, &kSharedMaterialKey)) [d appendString:@" GK27-shared"];
        if (objc_getAssociatedObject(v, &kDecorKey)) [d appendString:@" GK27-glass"];
    }
    if (l.filters.count) [d appendFormat:@" filters=%lu", (unsigned long)l.filters.count];
    if (l.compositingFilter) [d appendFormat:@" compositing=%@", l.compositingFilter];
    NSMutableArray *subl = [NSMutableArray array];
    for (CALayer *sl in l.sublayers) {
        BOOL isView = NO;
        for (UIView *sv in v.subviews) if (sv.layer == sl) { isView = YES; break; }
        if (!isView) [subl addObject:sl.name.length ? [NSString stringWithFormat:@"%@(%@)", NSStringFromClass(sl.class), sl.name] : NSStringFromClass(sl.class)];
    }
    if (subl.count) [d appendFormat:@" layers=[%@]", [subl componentsJoinedByString:@","]];
    return d;
}

static void DumpTree(UIView *v, int depth, int maxDepth, NSMutableString *out) {
    [out appendFormat:@"%@%@\n", [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0], DescribeView(v)];
    if (depth >= maxDepth) return;
    for (UIView *s in v.subviews) DumpTree(s, depth + 1, maxDepth, out);
}

static void DumpLayers(CALayer *l, int depth, int maxDepth, NSMutableString *out) {
    NSMutableString *d = [NSMutableString stringWithFormat:@"%@%@%@ frame=%@ opacity=%.2f", [@"" stringByPaddingToLength:depth * 2 withString:@" " startingAtIndex:0],
        NSStringFromClass(l.class), l.name.length ? [NSString stringWithFormat:@"(%@)", l.name] : @"", NSStringFromCGRect(l.frame), l.opacity];
    if (l.hidden) [d appendString:@" HIDDEN"];
    if (l.masksToBounds) [d appendString:@" masksToBounds"];
    if (l.filters.count) {
        NSMutableArray *fn = [NSMutableArray array];
        for (id f in l.filters) { id n = [f respondsToSelector:@selector(name)] ? [f valueForKey:@"name"] : nil; [fn addObject:n ?: NSStringFromClass([f class])]; }
        [d appendFormat:@" filters=[%@]", [fn componentsJoinedByString:@","]];
    }
    if (l.compositingFilter) [d appendFormat:@" compositing=%@", l.compositingFilter];
    if (l.backgroundColor) [d appendFormat:@" bg=%@", [UIColor colorWithCGColor:l.backgroundColor]];
    if (l.cornerRadius > 0) [d appendFormat:@" radius=%.1f", l.cornerRadius];
    if (!CGAffineTransformIsIdentity(l.affineTransform)) [d appendFormat:@" transform=%@", NSStringFromCGAffineTransform(l.affineTransform)];
    if (l.mask) {
        [d appendFormat:@" MASK=%@ maskFrame=%@ maskRadius=%.1f", NSStringFromClass(l.mask.class), NSStringFromCGRect(l.mask.frame), l.mask.cornerRadius];
        if ([l.mask isKindOfClass:CAShapeLayer.class] && ((CAShapeLayer *)l.mask).path)
            [d appendFormat:@" maskPath=%@", NSStringFromCGRect(CGPathGetBoundingBox(((CAShapeLayer *)l.mask).path))];
    }
    if (l.delegate && [(id)l.delegate isKindOfClass:UIView.class]) [d appendFormat:@" view=%@", NSStringFromClass([(id)l.delegate class])];
    [out appendFormat:@"%@\n", d];
    if (depth >= maxDepth) return;
    for (CALayer *sub in l.sublayers) DumpLayers(sub, depth + 1, maxDepth, out);
}

static void WriteDebug(NSString *title, UIView *root, UIView *focus) {
    NSMutableString *out = [NSMutableString stringWithFormat:@"\n===== %@ (%@, iOS %@) =====\n", title, [NSDate date], UIDevice.currentDevice.systemVersion];
    [out appendString:@"-- ancestors of the focus view, innermost first --\n"];
    for (UIView *a = focus; a; a = a.superview) [out appendFormat:@"%@\n", DescribeView(a)];
    [out appendString:@"-- tree --\n"];
    DumpTree(root, 0, 16, out);
    [out appendString:@"-- layers --\n"];
    DumpLayers(root.layer, 0, 20, out);
    NSString *dir = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents"];
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *path = [dir stringByAppendingPathComponent:@"GlassKit27-debug.txt"];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
    if (!h) { [[NSData data] writeToFile:path atomically:YES]; h = [NSFileHandle fileHandleForWritingAtPath:path]; }
    [h seekToEndOfFile];
    [h writeData:[out dataUsingEncoding:NSUTF8StringEncoding]];
    [h closeFile];
    NSLog(@"[GlassKit27] wrote %@ to %@", title, path);
}

static UIView *FindView(UIView *v, BOOL (^match)(UIView *)) {
    if (!v.hidden && v.alpha > 0.01 && match(v)) return v;
    for (UIView *s in v.subviews) { UIView *f = FindView(s, match); if (f) return f; }
    return nil;
}


static void CollectViews(UIView *v, BOOL (^match)(UIView *), NSMutableArray *out) {
    if (v.hidden || v.alpha < 0.01) return;
    if (match(v)) [out addObject:v];
    for (UIView *s in v.subviews) CollectViews(s, match, out);
}

// Once the widgets page or the App Library has been open for a moment: every
// window (hidden ones too: the wallpaper's may be hidden while a page covers it)
// and every full-screen blur with its views and layers. Its own limit, so the
// Control Center reports can't use it up.
static void DebugHomePage(void) {
    static int lastPage = 0, steady = 0;
    if (gHomePage != lastPage) { lastPage = gHomePage; steady = 0; return; }
    if (!gHomePage || ++steady != 3 || gDebugPages >= 4) return;
    NSString *seenKey = [NSString stringWithFormat:@"home page %d blur %.2f", gHomePage, gHomePage == 1 ? gTodayBlur : gLibraryBlur];
    if ([gDebugSeen containsObject:seenKey]) return;
    [gDebugSeen addObject:seenKey];
    gDebugPages++;
    NSMutableOrderedSet *wins = [NSMutableOrderedSet orderedSetWithArray:AllWindows()];
    SEL all = NSSelectorFromString(@"allWindowsIncludingInternalWindows:onlyVisibleWindows:");
    if ([UIWindow respondsToSelector:all]) {
        id list = ((id (*)(id, SEL, BOOL, BOOL))objc_msgSend)(UIWindow.class, all, YES, NO);
        if ([list isKindOfClass:NSArray.class]) [wins addObjectsFromArray:list];
    }
    NSMutableString *out = [NSMutableString stringWithFormat:@"%@ open, blur slider %.0f%%. Windows:\n",
        gHomePage == 1 ? @"widgets page" : @"App Library", (gHomePage == 1 ? gTodayBlur : gLibraryBlur) * 100];
    for (UIWindow *w in wins) {
        [out appendFormat:@"  %@ level=%.0f layer.hidden=%d opaque=%d bg=%@ | %@\n", DescribeView(w), w.windowLevel,
            w.layer.hidden, w.opaque, w.backgroundColor, w.rootViewController ? NSStringFromClass(w.rootViewController.class) : @"-"];
        for (UIView *c in w.subviews) [out appendFormat:@"      %@\n", DescribeView(c)];
    }
    CGSize scr = UIScreen.mainScreen.bounds.size;
    int n = 0;
    for (UIWindow *w in wins) {
        if (w.hidden) continue;
        NSMutableArray *blurs = [NSMutableArray array];
        CollectViews(w, ^BOOL(UIView *x) { return IsMaterial(x) && x.bounds.size.width >= scr.width * 0.9 && x.bounds.size.height >= scr.height * 0.9; }, blurs);
        for (UIView *b in blurs) {
            if (++n > 3) break;
            NSNumber *raw = objc_getAssociatedObject(b, &kRawWeightingKey);
            SEL isSnap = NSSelectorFromString(@"isContentReplacedWithSnapshot");
            BOOL snap = [b respondsToSelector:isSnap] && ((BOOL (*)(id, SEL))objc_msgSend)(b, isSnap);
            [out appendFormat:@"full-screen blur in %@: kind %d, weighting given by iOS %@, snapshot %d, contentsOpaque %d\n", NSStringFromClass(w.class), HomeBackdropKind(b), raw ?: @"?", snap, b.layer.contentsOpaque];
            UIView *root = b.superview ?: b;
            if (root.superview) root = root.superview;
            WriteDebug([NSString stringWithFormat:@"home page %d blur %d (%@)", gHomePage, n, NSStringFromClass(b.class)], root, b);
        }
    }
    WriteDebug([NSString stringWithFormat:@"home page %d windows", gHomePage], [[UIView alloc] initWithFrame:CGRectZero], nil);
    NSString *path = [[NSHomeDirectory() stringByAppendingPathComponent:@"Documents"] stringByAppendingPathComponent:@"GlassKit27-debug.txt"];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
    [h seekToEndOfFile];
    [h writeData:[out dataUsingEncoding:NSUTF8StringEncoding]];
    [h closeFile];
}

static void DebugIcons(void) {
    if ([gDebugSeen containsObject:@"icons"]) return;
    [gDebugSeen addObject:@"icons"];
    NSMutableString *out = [NSMutableString stringWithFormat:@"Icon hooks (%lu): %@\nCalls: generateIconImageWithInfo %d, iconImageWithInfo %d, unmaskedIconImageWithInfo %d; images styled %d\nHome screen icons:\n",
        (unsigned long)gIconHookLog.count, [gIconHookLog componentsJoinedByString:@"; "], gIconCalls[0], gIconCalls[1], gIconCalls[2], gIconStyledCount];
    Class iconViewClass = objc_getClass("SBIconView");
    int n = 0;
    for (UIWindow *w in AllWindows()) {
        if (w.hidden || !iconViewClass) continue;
        NSMutableArray *views = [NSMutableArray array];
        CollectViews(w, ^BOOL(UIView *x) { return [x isKindOfClass:iconViewClass]; }, views);
        for (UIView *v in views) {
            if (++n > 16) break;
            id icon = [v respondsToSelector:@selector(icon)] ? ((id (*)(id, SEL))objc_msgSend)(v, @selector(icon)) : nil;
            [out appendFormat:@"  %@ icon=%@\n", NSStringFromClass(v.class), icon ? NSStringFromClass([icon class]) : @"-"];
        }
    }
    WriteDebug(@"icons", [[UIView alloc] initWithFrame:CGRectZero], nil);
    NSString *path = [[NSHomeDirectory() stringByAppendingPathComponent:@"Documents"] stringByAppendingPathComponent:@"GlassKit27-debug.txt"];
    NSFileHandle *h = [NSFileHandle fileHandleForWritingAtPath:path];
    [h seekToEndOfFile];
    [h writeData:[out dataUsingEncoding:NSUTF8StringEncoding]];
    [h closeFile];
}

static BOOL IsBlurView(UIVisualEffectView *v);
static void DebugLockWidgets(void) {
    if ([gDebugSeen containsObject:@"lock widgets"]) return;
    Class host = objc_getClass("CHUISWidgetHostViewControllerView");
    for (UIWindow *w in AllWindows()) {
        if (w.hidden) continue;
        UIView *c = FindView(w, ^BOOL(UIView *x) { return [NSStringFromClass(x.class) containsString:@"Complication"] && x.window && x.subviews.count; });
        if (!c) continue;
        [gDebugSeen addObject:@"lock widgets"];
        UIView *h = host ? FindView(c, ^BOOL(UIView *x) { return [x isKindOfClass:host]; }) : nil;
        UIView *root = c.superview ?: c;
        WriteDebug([NSString stringWithFormat:@"lock screen widgets (host view %@)", h ? NSStringFromClass(h.class) : @"not found"], root, h ?: c);
        return;
    }
}

static void DebugCoverSheetButton(void) {
    if ([gDebugSeen containsObject:@"coversheet button"]) return;
    Class c = objc_getClass("UICoverSheetButton");
    if (!c) return;
    for (UIWindow *w in AllWindows()) {
        if (w.hidden) continue;
        UIView *b = FindView(w, ^BOOL(UIView *x) { return [x isKindOfClass:c] && x.window; });
        if (!b) continue;
        [gDebugSeen addObject:@"coversheet button"];
        Ivar iv = class_getInstanceVariable(c, "_backgroundEffectView");
        UIVisualEffectView *bg = iv ? object_getIvar(b, iv) : nil;
        SEL sel = NSSelectorFromString(@"backgroundEffects");
        id effects = [bg respondsToSelector:sel] ? ((id (*)(id, SEL))objc_msgSend)(bg, sel) : nil;
        WriteDebug([NSString stringWithFormat:@"lock screen button (effect %@, background effects %@, counts as blur %d)", bg.effect, effects, bg ? IsBlurView(bg) : -1], b, bg ?: b);
        return;
    }
}

static void DebugScan(void) {
    static __weak UIView *lastMenu;
    if (!gDebugSeen) gDebugSeen = [NSMutableSet set];
    DebugCoverSheetButton();
    DebugLockWidgets();
    DebugIcons();
    DebugHomePage();
    if (![gDebugSeen containsObject:@"library pod"]) {
        for (UIWindow *w in AllWindows()) {
            if (w.hidden) continue;
            UIView *pod = FindView(w, ^BOOL(UIView *x) { NSString *n = NSStringFromClass(x.class); return [n containsString:@"Library"] && [n containsString:@"Pod"] && x.window && x.bounds.size.width > 60; });
            if (!pod) continue;
            [gDebugSeen addObject:@"library pod"];
            WriteDebug([NSString stringWithFormat:@"App Library box (%@)", NSStringFromClass(pod.class)], pod.superview ?: pod, pod);
            break;
        }
    }
    if (gDebugMenus >= 3 && gDebugSliders >= 8) return;
    for (UIWindow *w in AllWindows()) {
        if (w.hidden) continue;
        if (gDebugMenus < 3) {
            UIView *m = FindView(w, ^BOOL(UIView *x) { return [NSStringFromClass(x.class) containsString:@"ContextMenu"]; });
            if (m && m != lastMenu) {
                lastMenu = m;
                UIView *root = m;
                for (UIView *a = m.superview; a && a != w; a = a.superview)
                    if ([NSStringFromClass(a.class) containsString:@"ContextMenu"]) root = a;
                UIView *focus = FindView(root, ^BOOL(UIView *x) { return [x isKindOfClass:UIVisualEffectView.class]; }) ?: m;
                WriteDebug([NSString stringWithFormat:@"long-press menu %d", ++gDebugMenus], root, focus);
            }
        }
        if (gDebugSliders < 8) {
            // Full-screen blurs (behind the widgets page and the App Library).
            NSMutableArray *blurs = [NSMutableArray array];
            CGSize scr = UIScreen.mainScreen.bounds.size;
            CollectViews(w, ^BOOL(UIView *x) { return IsMaterial(x) && x.bounds.size.width >= scr.width * 0.9 && x.bounds.size.height >= scr.height * 0.9; }, blurs);
            for (UIView *b in blurs) {
                NSMutableString *chain = [NSMutableString string];
                int d = 0;
                for (UIView *a = b; a && d < 6; a = a.superview, d++) [chain appendFormat:@"%@<", NSStringFromClass(a.class)];
                NSString *keyStr = [NSString stringWithFormat:@"blur %@ page %d", chain, gHomePage];
                if ([gDebugSeen containsObject:keyStr] || gDebugSliders >= 8) continue;
                [gDebugSeen addObject:keyStr];
                NSNumber *raw = objc_getAssociatedObject(b, &kRawWeightingKey);
                WriteDebug([NSString stringWithFormat:@"full-screen blur %d (page %d, kind %d, weighting %@): %@", ++gDebugSliders, gHomePage, HomeBackdropKind(b), raw ?: @"?", chain], b.superview ?: b, b);
            }
            // Small tiles whose full-size layers don't match the tile's outline
            // (for example the Screen Recording button's "on" background).
            NSMutableArray *tiles = [NSMutableArray array];
            if (gCCContainerClass) CollectViews(w, ^BOOL(UIView *x) { return [x isKindOfClass:gCCContainerClass]; }, tiles);
            for (UIView *t in tiles) {
                CGSize full = t.bounds.size;
                if (MIN(full.width, full.height) > 80) continue;
                __block BOOL mismatch = NO;
                CGFloat tr = t.layer.cornerRadius;
                NSMutableArray *all = [NSMutableArray array];
                CollectViews(t, ^BOOL(UIView *x) { return x != t && SameSize(x.bounds.size, full); }, all);
                for (UIView *x in all) if (fabs(x.layer.cornerRadius - tr) > 1 && (x.backgroundColor || x.layer.mask || IsMaterial(x))) mismatch = YES;
                if (!mismatch) continue;
                CGRect f = [t convertRect:t.bounds toView:nil];
                NSString *keyStr = [NSString stringWithFormat:@"tile %@", NSStringFromCGRect(f)];
                if ([gDebugSeen containsObject:keyStr] || gDebugSliders >= 8) continue;
                [gDebugSeen addObject:keyStr];
                WriteDebug([NSString stringWithFormat:@"control center tile %d: %@", ++gDebugSliders, keyStr], t, t);
            }
            // The music player in Control Center (small and expanded).
            NSMutableArray *players = [NSMutableArray array];
            CollectViews(w, ^BOOL(UIView *x) { NSString *n = NSStringFromClass(x.class);
                return [n hasPrefix:@"MRUNowPlaying"] && [n hasSuffix:@"View"]; }, players);
            for (UIView *pv in players) {
                BOOL nested = NO;
                for (UIView *o in players) if (o != pv && [pv isDescendantOfView:o]) { nested = YES; break; }
                if (nested) continue;
                CGRect f = [pv convertRect:pv.bounds toView:nil];
                NSString *keyStr = [NSString stringWithFormat:@"%@ %@", NSStringFromClass(pv.class), NSStringFromCGRect(f)];
                if ([gDebugSeen containsObject:keyStr] || gDebugSliders >= 8) continue;
                [gDebugSeen addObject:keyStr];
                UIView *root = pv;
                for (UIView *a = pv.superview; a && a != w; a = a.superview)
                    if (gCCContainerClass && [a isKindOfClass:gCCContainerClass]) { root = a; break; }
                if (root == pv) for (int i = 0; i < 3 && root.superview && root.superview != w; i++) root = root.superview;
                WriteDebug([NSString stringWithFormat:@"control center music %d: %@", ++gDebugSliders, keyStr], root, pv);
            }
            // Every Control Center slider, each once (brightness, volume, ...).
            NSMutableArray *sliders = [NSMutableArray array];
            CollectViews(w, ^BOOL(UIView *x) { NSString *n = NSStringFromClass(x.class);
                return [n containsString:@"Slider"] && ![n hasPrefix:@"_"] && CCContainerOf(x) != nil; }, sliders);
            for (UIView *sl in sliders) {
                // Skip sliders nested in another slider found here.
                BOOL nested = NO;
                for (UIView *o in sliders) if (o != sl && [sl isDescendantOfView:o]) { nested = YES; break; }
                if (nested) continue;
                CGRect f = [sl convertRect:sl.bounds toView:nil];
                NSString *keyStr = [NSString stringWithFormat:@"%@ %@", NSStringFromClass(sl.class), NSStringFromCGRect(f)];
                if ([gDebugSeen containsObject:keyStr] || gDebugSliders >= 8) continue;
                [gDebugSeen addObject:keyStr];
                UIView *root = sl;
                for (UIView *a = sl.superview; a && a != w; a = a.superview)
                    if (gCCContainerClass && [a isKindOfClass:gCCContainerClass]) { root = a; break; }
                WriteDebug([NSString stringWithFormat:@"control center slider %d: %@", ++gDebugSliders, keyStr], root, sl);
            }
        }
    }
}

// ------------------------------------------------------------------- hooks ---

@interface MTMaterialView : UIView
- (void)setWeighting:(double)weighting;
@end
@interface SBWallpaperEffectView : UIView
@end
@interface SBDockView : UIView
@end
@interface SBIconView : UIView
@end
@interface SBTodayViewController : UIViewController
@end
@interface SBHLibraryViewController : UIViewController
@end
@interface CCUIContentModuleContentContainerView : UIView
@end
@interface _CCUIBaseSliderContentView : UIView
@end
@interface CCUIButtonModuleView : UIView
@end
@interface CCUIContinuousSliderView : UIView
@end
@interface CCUISteppedSliderView : UIView
@end
@interface _UIContextMenuListView : UIView
@end
@interface _UIEditMenuListView : UIView
@end

%group SBMaterials

%hook MTMaterialView

- (void)layoutSubviews {
    %orig;
    if (objc_getAssociatedObject(self, &kSharedMaterialKey)) { ApplyClearWeighting(self); return; }   // drawn by its owner
    UpdateDecor(self, nil);
    ApplyClearWeighting(self);
    NSNumber *a = objc_getAssociatedObject(self, &kAreaKey);
    if (a && a.intValue == LGAreaNotif && gNotifRecipe < 0) NoteNotifMaterial(self);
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
    if (gSettingWeighting) { %orig(weighting); return; }   // GlassKit 27's own call (ApplyClearWeighting)
    objc_setAssociatedObject(self, &kRawWeightingKey, @(weighting), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    int page = gEnabled ? HomeBackdropKind(self) : 0;
    if (page == 1) { %orig(weighting * gTodayBlur); return; }
    if (page == 2) { %orig(weighting * gLibraryBlur); return; }
    if (ClearApplies((UIView *)self)) weighting *= ClearFactorFor((UIView *)self);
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
    // This glass is a pre-blurred copy of the wallpaper with no strength to
    // scale: fade it towards More Clear (the sharp wallpaper shows through), the
    // same 35% as every other glass. Never a full-screen one (lock screen).
    CGSize screen = UIScreen.mainScreen.bounds.size;
    BOOL small = self.bounds.size.width < screen.width * 0.9 || self.bounds.size.height < screen.height * 0.9;
    ApplyClearToWallpaperGlass(self, small && objc_getAssociatedObject(self, &kDecorKey) != nil);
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

%group CCSliders
%hook _CCUIBaseSliderContentView
- (void)layoutSubviews {
    %orig;
    UIView *container = CCContainerOf(self);
    if (container) RoundCCModule(container);
    if (container && gEnabled && gAreaOn[LGAreaCC]) SquareSliderFillClips(self, container.bounds.size.height, 3);
}
%end
%end

%group CCButtons
%hook CCUIButtonModuleView
- (void)layoutSubviews { %orig; UIView *c = CCContainerOf(self); if (c) RoundCCModule(c); }
- (void)setSelected:(BOOL)selected { %orig; UIView *c = CCContainerOf(self); if (c) RoundCCModule(c); }
%end
%end

%group CCSliderRadius
// Control Center sets the corners of a slider's inner layers directly (also
// after an expand animation, without a layout pass), which left expanded
// brightness and flashlight sliders with iOS's smaller corners inside the
// capsule. Give these setters the capsule value.
%hook CCUIContinuousSliderView
- (void)_setContinuousCornerRadius:(CGFloat)r { CGFloat c = SliderCapsuleRadius(self); %orig(c > 0 ? c : r); }
%end
%hook CCUISteppedSliderView
- (void)_setContinuousCornerRadius:(CGFloat)r { CGFloat c = SliderCapsuleRadius(self); %orig(c > 0 ? c : r); }
%end
%hook _CCUIBaseSliderContentView
- (void)_setContinuousCornerRadius:(CGFloat)r { CGFloat c = SliderCapsuleRadius(self); %orig(c > 0 ? c : r); }
%end
%hook MTMaterialView
- (void)_setContinuousCornerRadius:(CGFloat)r { CGFloat c = SliderCapsuleRadius(self); %orig(c > 0 ? c : r); }
%end
%end

%group CCRadius
%hook CCUIContentModuleContentContainerView
// Control Center sets a tile's corner radius when it lays out the grid and when
// it expands or collapses a module (inside the animation). Give it the iOS
// 27-style value right there, so it animates straight between the right shapes
// instead of showing its own shape and snapping at the end.
- (void)_setContinuousCornerRadius:(CGFloat)radius {
    if (gEnabled && gRoundCC) {
        CGFloat r = DesiredCCRadius(self, -1);
        if (r > 0) radius = r;
    }
    %orig(radius);
}
%end
%end

%group ControlCenter

%hook CCUIContentModuleContentContainerView

- (void)layoutSubviews {
    %orig;
    DecorateCCModule(self);
}

- (void)didMoveToWindow {
    %orig;
    [self setNeedsLayout];
}

%end

%end

%group TodayPage
%hook SBTodayViewController
- (void)viewWillAppear:(BOOL)animated { %orig; gHomePage = 1; RefreshAll(); }
- (void)viewDidDisappear:(BOOL)animated { %orig; if (gHomePage == 1) gHomePage = 0; }
%end
%end

// Once the App Library has finished opening, iOS swaps its live blur for a frozen
// snapshot of it, drawn as a solid layer ("Replacing background with snapshot").
// With App Library Blur turned down, that snapshot is empty and shows as black,
// so keep the background live while the slider is below 100%.
static void KeepLiveLibraryBackground(id overlay) {
    if (!(gEnabled && gHomePage == 2 && gLibraryBlur < 0.99f)) return;
    UIView *bg = [overlay respondsToSelector:@selector(backgroundView)] ? ((id (*)(id, SEL))objc_msgSend)(overlay, @selector(backgroundView)) : nil;
    if (![bg isKindOfClass:UIView.class]) return;
    SEL isSnap = NSSelectorFromString(@"isContentReplacedWithSnapshot"), setSnap = NSSelectorFromString(@"setContentReplacedWithSnapshot:");
    if ([bg respondsToSelector:isSnap] && ((BOOL (*)(id, SEL))objc_msgSend)(bg, isSnap) && [bg respondsToSelector:setSnap])
        ((void (*)(id, SEL, BOOL))objc_msgSend)(bg, setSnap, NO);
    bg.layer.contentsOpaque = NO;
}

%group LibraryPage
%hook SBHLibraryViewController
- (void)viewWillAppear:(BOOL)animated { %orig; gHomePage = 2; RefreshAll(); }
- (void)viewDidDisappear:(BOOL)animated { %orig; if (gHomePage == 2) gHomePage = 0; }
%end
%end

%group LibraryBackground
%hook SBHomeScreenOverlayViewController
- (void)_updateBackgroundView { %orig; KeepLiveLibraryBackground(self); }
%end
%end

// The lock screen's flashlight and camera buttons (UICoverSheetButton). Their round
// background is a blur view whose effects iOS rebuilds from the screen brightness
// once the lock screen settles; afterwards they no longer read as a blur, and the
// generic hook took the glass off again a second after a respring. Give the
// background its round glass here instead, whatever its effects are.
// iOS re-adds the blur and tint layers when it rebuilds the effects, on top of
// the glass; keep the glass directly beneath the content layer, i.e. above them.
static void KeepGlassAboveBlur(UIVisualEffectView *bg) {
    CALayer *decor = objc_getAssociatedObject(bg, &kDecorKey);
    CALayer *content = bg.contentView.layer;
    if (!decor || decor.superlayer != bg.layer || content.superlayer != bg.layer) return;
    NSArray *subs = bg.layer.sublayers;
    NSUInteger mine = [subs indexOfObject:decor], ci = [subs indexOfObject:content];
    if (mine != NSNotFound && ci != NSNotFound && mine + 1 == ci) return;
    [decor removeFromSuperlayer];
    [bg.layer insertSublayer:decor below:content];
}

static char kHiddenBlurKey;
static void HideEffectBlur(UIView *bg, BOOL hide) {
    if (!hide && !objc_getAssociatedObject(bg, &kHiddenBlurKey)) return;
    for (UIView *s in bg.subviews) {
        NSString *n = NSStringFromClass(s.class);
        if (!([n containsString:@"VisualEffectBackdropView"] || [n containsString:@"VisualEffectSubview"])) continue;
        s.hidden = hide;
    }
    objc_setAssociatedObject(bg, &kHiddenBlurKey, hide ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void DecorateCoverSheetButton(UIView *button) {
    Ivar iv = class_getInstanceVariable(object_getClass(button), "_backgroundEffectView");
    UIView *bg = iv ? object_getIvar(button, iv) : nil;
    if (![bg isKindOfClass:UIVisualEffectView.class]) return;
    objc_setAssociatedObject(bg, &kManagedDecorKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGSize sz = bg.bounds.size;
    if (!bg.window || !gEnabled || !gAreaOn[LGAreaOther] || sz.width < 24 || sz.height < 24) {
        RemoveDecor(bg);
        PlaceNotifMaterial(button, &kButtonMaterialKey, bg.superview, bg, CGRectZero, 0, NO);
        HideEffectBlur(bg, NO);
        return;
    }
    // Off: the notification material, under iOS's own (hidden) blur. On (lit
    // flashlight): iOS's white background as it is.
    BOOL selected = [button respondsToSelector:@selector(isSelected)] && ((BOOL (*)(id, SEL))objc_msgSend)(button, @selector(isSelected));
    UIView *m = PlaceNotifMaterial(button, &kButtonMaterialKey, bg.superview, bg, bg.frame, MIN(sz.width, sz.height) / 2, !selected && bg.superview);
    HideEffectBlur(bg, m != nil);
    ApplyDecor(bg, &kDecorKey, bg.layer, bg.bounds, MIN(sz.width, sz.height) / 2, ((UIVisualEffectView *)bg).contentView.layer, nil, m != nil);
    KeepGlassAboveBlur((UIVisualEffectView *)bg);
}

%group CoverSheetButtons
%hook UICoverSheetButton
- (void)layoutSubviews { %orig; DecorateCoverSheetButton((UIView *)self); }
- (void)setSelected:(BOOL)selected { %orig; DecorateCoverSheetButton((UIView *)self); }
- (void)didMoveToWindow { %orig; DecorateCoverSheetButton((UIView *)self); }
%end
%end

// Lock screen widgets. Their contents are drawn by the widget's app in its own
// process; SpringBoard only hosts the result, so the glass is an edge and sheen
// drawn over the host view (like Home Screen widgets). Round widgets get a glass
// circle; rectangular ones a glass rounded rectangle when that setting is on.
static char kLockWidgetDecorKey;
static BOOL OnLockScreen(UIView *v) {
    int depth = 0;
    for (UIView *s = v.superview; s && depth < 24; s = s.superview, depth++) {
        NSString *n = NSStringFromClass(s.class);
        if ([n containsString:@"SBIconView"] || [n containsString:@"HomeScreen"] || [n containsString:@"Today"]) return NO;
        if ([n containsString:@"Complication"] || [n hasPrefix:@"CSProminent"] || [n containsString:@"CoverSheet"]) return YES;
    }
    return NO;
}
// The frosting behind a lock screen widget: a backdrop (blur) layer and a faint
// white veil, at the bottom of the widget's host view, under its contents.
// Layers only (no views), and they never take part in hit testing.
// It follows the Liquid Glass slider the way the other glass does: the lock
// screen renders backdrops at a low resolution, so any blur radius already looks
// fully frosted. Instead the frosting fades in from More Clear (none) to the
// default (full frost), and from there to More Tinted a tint layer grows with the
// same colour and strength as the other glass. (The edges follow Highlights.)
// Same rule as every other frosted background (ClearFactor): iOS's strength at
// the default, thinning to 35% at More Clear.
static float LockFrostOpacity(void) { return (float)ClearFactorMin(0.16); }
static char kLockWidgetBlurKey;
static void UpdateLockBlur(UIView *host, CGRect frame, CGFloat radius, BOOL want) {
    CALayer *box = objc_getAssociatedObject(host, &kLockWidgetBlurKey);
    if (!want || LockFrostOpacity() <= 0.01f) {
        [box removeFromSuperlayer]; objc_setAssociatedObject(host, &kLockWidgetBlurKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    Class backdropClass = NSClassFromString(@"CABackdropLayer"), filterClass = NSClassFromString(@"CAFilter");
    if (!backdropClass || ![filterClass respondsToSelector:@selector(filterWithType:)]) return;
    if (!box) {
        box = [LGPassLayer layer];
        box.name = @"GK27LockBlur";
        CALayer *backdrop = [backdropClass layer];
        backdrop.name = @"blur";
        [backdrop setValue:@1.0 forKey:@"scale"];   // full resolution: a downscaled backdrop blurs far more than asked
        CALayer *veil = [CALayer layer];
        veil.name = @"veil";
        [box addSublayer:backdrop];
        [box addSublayer:veil];
        objc_setAssociatedObject(host, &kLockWidgetBlurKey, box, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (box.superlayer != host.layer || host.layer.sublayers.firstObject != box) {
        [box removeFromSuperlayer];
        [host.layer insertSublayer:box atIndex:0];
    }
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    box.frame = frame;
    box.cornerRadius = radius;
    box.masksToBounds = YES;
    if (@available(iOS 13.0, *)) box.cornerCurve = kCACornerCurveContinuous;
    CALayer *backdrop = box.sublayers.count > 0 ? box.sublayers[0] : nil, *veil = box.sublayers.count > 1 ? box.sublayers[1] : nil;
    backdrop.frame = box.bounds;
    veil.frame = box.bounds;
    id blur = ((id (*)(id, SEL, NSString *))objc_msgSend)(filterClass, @selector(filterWithType:), @"gaussianBlur");
    [blur setValue:@6.0 forKey:@"inputRadius"];
    [blur setValue:@YES forKey:@"inputNormalizeEdges"];
    backdrop.filters = @[blur];
    BOOL dark = LGDark();
    float tintAlpha = MoreTintedAlpha();
    // The base veil matches a notification background's own tint, so lock screen
    // widgets and notifications look alike at every slider position.
    veil.backgroundColor = (dark ? [UIColor colorWithWhite:0.1 alpha:fminf(0.92f, 0.30f + tintAlpha)] : tintAlpha > 0.30f ? [UIColor colorWithWhite:0.1 alpha:fminf(0.92f, tintAlpha)] : [UIColor colorWithWhite:1 alpha:0.30f - tintAlpha]).CGColor;
    box.opacity = LockFrostOpacity();
    [CATransaction commit];
    NoHitTesting(box);
}

static void DecorateLockWidget(UIView *host) {
    if (!OnLockScreen(host)) return;
    CGSize sz = host.bounds.size;
    BOOL round = fabs(sz.width - sz.height) <= 6;
    BOOL want = gEnabled && gLockWidgets && host.window && sz.width >= 30 && sz.height >= 30 && (round || gLockWidgetsRect);
    if (!want) {
        CALayer *d = objc_getAssociatedObject(host, &kLockWidgetDecorKey);
        [d removeFromSuperlayer]; objc_setAssociatedObject(host, &kLockWidgetDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UpdateLockBlur(host, CGRectZero, 0, NO);
        PlaceNotifMaterial(host, &kWidgetMaterialKey, host, nil, CGRectZero, 0, NO);
        return;
    }
    // A round widget's own circle is drawn about 9% in from each side of its
    // host view: put the glass on that circle, not on the host's edge.
    CGRect frame = host.bounds;
    CGFloat radius;
    if (round) {
        CGFloat d = MIN(sz.width, sz.height) * 0.82;
        frame = CGRectMake((sz.width - d) / 2, (sz.height - d) / 2, d, d);
        radius = d / 2;
    } else {
        radius = MIN(16, sz.height / 2);
    }
    UpdateLockBlur(host, CGRectZero, 0, NO);   // the old hand-made blur, if any
    if (!PlaceNotifMaterial(host, &kWidgetMaterialKey, host, nil, frame, radius, YES)) UpdateLockBlur(host, frame, radius, YES);
    ApplyDecor(host, &kLockWidgetDecorKey, host.layer, frame, radius, nil, nil, YES);
}

%group LockWidgets
%hook CHUISWidgetHostViewControllerView
- (void)layoutSubviews { %orig; DecorateLockWidget((UIView *)self); }
- (void)didMoveToWindow { %orig; DecorateLockWidget((UIView *)self); }
%end
%end

%group Widgets

%hook SBIconView

- (void)layoutSubviews {
    %orig;
    DecorateWidget(self);
}

- (void)didMoveToWindow {
    %orig;
    if (self.window) {
        objc_setAssociatedObject(self, &kWidgetRetryKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [self setNeedsLayout];
    }
}

%end

%end

// A blur either through the public effect, or through the private list of
// background effects that UIKit uses for its own menus.
static BOOL IsBlurView(UIVisualEffectView *v) {
    if ([v.effect isKindOfClass:UIBlurEffect.class]) return YES;
    SEL sel = NSSelectorFromString(@"backgroundEffects");
    if ([v respondsToSelector:sel]) {
        id list = ((id (*)(id, SEL))objc_msgSend)(v, sel);
        if ([list isKindOfClass:NSArray.class])
            for (id e in (NSArray *)list) if ([e isKindOfClass:UIBlurEffect.class]) return YES;
    }
    return NO;
}

// Menus. A diagnostic file from iOS 17.3.1 showed that a long-press menu is
// _UIContextMenuListView > a square clipping view > blur + rows, with no
// rounding or mask on any of these views. So the glass goes on the menu list
// view itself, with iOS 17's menu corner radius, on top of the rows (edge
// light and a faint sheen only). The Paste/Select menu (_UIEditMenuListView)
// comes from the same menu system.
static char kMenuDecorKey;
static void DecorateMenu(UIView *menu, CGFloat fallbackRadius) {
    int area = gIsSpringBoard ? LGAreaMenu : LGAreaApp;
    CGRect b = menu.bounds;
    if (!menu.window || !gEnabled || !gAreaOn[area] || b.size.width < 30 || b.size.height < 24) {
        CALayer *d = objc_getAssociatedObject(menu, &kMenuDecorKey);
        [d removeFromSuperlayer]; objc_setAssociatedObject(menu, &kMenuDecorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    CGFloat r = CornerRadiusFor(menu);
    if (r < 4) r = fallbackRadius;
    ApplyDecor(menu, &kMenuDecorKey, menu.layer, b, MIN(r, MIN(b.size.width, b.size.height) / 2), nil, nil, YES);
}

%group ContextMenus
%hook _UIContextMenuListView
- (void)layoutSubviews { %orig; DecorateMenu(self, 13); }
- (void)didMoveToWindow { %orig; [self setNeedsLayout]; }
%end
%end

%group EditMenus
%hook _UIEditMenuListView
- (void)layoutSubviews { %orig; DecorateMenu(self, 8); }
- (void)didMoveToWindow { %orig; [self setNeedsLayout]; }
%end
%end

%group Effects

%hook UIVisualEffectView

- (void)layoutSubviews {
    %orig;
    if (objc_getAssociatedObject(self, &kManagedDecorKey)) {   // a lock screen button's (see below)
        KeepGlassAboveBlur(self);
        if (objc_getAssociatedObject(self, &kHiddenBlurKey)) HideEffectBlur(self, YES);   // iOS rebuilt its blur
        else ApplyClearToEffectView(self, objc_getAssociatedObject(self, &kDecorKey) != nil);
        return;
    }
    if (IsBlurView(self)) UpdateDecor(self, self.contentView.layer);
    else RemoveDecor(self);
    // Menus carry the glass edge on the view around the blur, not on the blur.
    BOOL menuBlur = NO;
    if (!objc_getAssociatedObject(self, &kDecorKey) && self.window) {
        NSNumber *a = objc_getAssociatedObject(self, &kAreaKey);
        CGSize scr = UIScreen.mainScreen.bounds.size;
        menuBlur = (a ? a.intValue : AreaForView(self)) == LGAreaMenu &&
                   self.bounds.size.width < scr.width * 0.9 && self.bounds.size.height < scr.height * 0.9;
    }
    ApplyClearToEffectView(self, objc_getAssociatedObject(self, &kDecorKey) != nil || menuBlur);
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

// An image is styled once. The styled copy is tagged, and remembered on the
// original, so an image that iOS hands out again from its icon cache gets the
// same styled copy back instead of being styled a second time.
static char kStyledTagKey, kStyledCopyKey;

// Styled icons by what the original looks like. iOS 16 throws its icon images away
// while an app is open (on phones with less memory) and redraws them all when you
// go back Home; without this, every redrawn icon was styled again before the Home
// Screen could show it. The key is a fingerprint of the original's pixels, size,
// scale and corner radius, so an app whose icon changes gets restyled.
static NSCache *gStyledCache;

static NSString *IconFingerprint(UIImage *img, CGFloat cornerRadius) {
    CGImageRef src = img.CGImage;
    if (!src) return nil;
    enum { N = 24 };
    uint8_t px[N * N * 4] = {0};
    CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
    CGContextRef ctx = CGBitmapContextCreate(px, N, N, 8, N * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrderDefault);
    CGColorSpaceRelease(cs);
    if (!ctx) return nil;
    CGContextSetInterpolationQuality(ctx, kCGInterpolationLow);
    CGContextDrawImage(ctx, CGRectMake(0, 0, N, N), src);
    CGContextRelease(ctx);
    uint64_t h = 1469598103934665603ULL;   // FNV-1a
    for (size_t i = 0; i < sizeof px; i++) { h ^= px[i]; h *= 1099511628211ULL; }
    return [NSString stringWithFormat:@"%016llx %zux%zu@%.1f r%.2f", h, CGImageGetWidth(src), CGImageGetHeight(src), img.scale, cornerRadius];
}

static UIImage *StyledOnce(id icon, UIImage *img, CGFloat cornerRadius) {
    if (!img || objc_getAssociatedObject(img, &kStyledTagKey)) return img;
    UIImage *done = objc_getAssociatedObject(img, &kStyledCopyKey);
    if (done) return done;
    if (!ShouldStyleIcon(icon)) return img;
    NSString *key = IconFingerprint(img, cornerRadius);
    UIImage *styled = key ? [gStyledCache objectForKey:key] : nil;
    if (!styled) {
        styled = StyleIconImage(img, cornerRadius);
        if (styled == img) return img;
        objc_setAssociatedObject(styled, &kStyledTagKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        CGImageRef c = styled.CGImage;
        if (key && c) [gStyledCache setObject:styled forKey:key cost:CGImageGetBytesPerRow(c) * CGImageGetHeight(c)];
        gIconStyledCount++;
    }
    objc_setAssociatedObject(img, &kStyledCopyKey, styled, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return styled;
}

// Hooks one of the two icon image methods on a class that defines it:
//   generateIconImageWithInfo: (draws an icon image; iOS 17 icons come from here)
//   iconImageWithInfo:         (hands out an icon image, often from iOS's own cache;
//                               iOS 16 app icons come from here)
// Only the outermost call styles, so a method calling the other, or super, is fine.
static void HookIconImageMethod(Class cls, NSString *name, int which) {
    SEL sel = NSSelectorFromString(name);
    unsigned int count = 0;
    Method *list = class_copyMethodList(cls, &count);
    Method m = NULL;
    for (unsigned int i = 0; i < count; i++) if (method_getName(list[i]) == sel) { m = list[i]; break; }
    free(list);
    if (!m) return;   // inherits it: the superclass's hook covers it

    const char *types = method_getTypeEncoding(m);
    if (!types || types[0] != '@' || !strstr(types, "={CGSize=dd}dd}")) {
        NSLog(@"[GlassKit27] %@ %@ has an unexpected signature (%s); left alone", cls, name, types);
        [gIconHookLog addObject:[NSString stringWithFormat:@"%@ %@ SKIPPED (%s)", cls, name, types]];
        return;
    }
    [gIconHookLog addObject:[NSString stringWithFormat:@"%@ %@", cls, name]];
    __block LGGenerateFn orig = NULL;
    IMP replacement = imp_implementationWithBlock(^UIImage *(id self, LGIconImageInfo info) {
        gIconCalls[which]++;
        gIconDepth++;
        UIImage *img = orig(self, sel, info);
        gIconDepth--;
        if (gIconDepth == 0) img = StyledOnce(self, img, info.continuousCornerRadius);
        return img;
    });
    orig = (LGGenerateFn)method_setImplementation(m, replacement);
}

static void HookGenerateIconImage(Class cls) {
    HookIconImageMethod(cls, @"generateIconImageWithInfo:", 0);
    // iOS 17 draws every icon through generateIconImageWithInfo:, which already
    // works there; iOS 15 and 16 hand app icons out of their cache instead, and
    // use the square (unmasked) image for the app open / close zoom.
    if ([NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){17, 0, 0}]) return;
    HookIconImageMethod(cls, @"iconImageWithInfo:", 1);
    HookIconImageMethod(cls, @"unmaskedIconImageWithInfo:", 2);
}

static void HookIcons(void) {
    Class base = objc_getClass("SBIcon");
    if (!base) return;
    gIconHookLog = [NSMutableArray array];
    gStyledCache = [NSCache new];
    gStyledCache.totalCostLimit = 40 * 1024 * 1024;   // about 40 MB of styled icons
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

// --------------------------------------------------------------- clock icon ---

// The Clock icon is drawn live: the clock view makes its own face image
// (contentsImage / squareContentsImage) and moves hand layers over it, so it never
// passes through the icon methods above. Style the face here, and when the styled
// face comes out dark, turn the black hour / minute hands and centre dot white
// (the orange seconds hand stays as it is).
static char kClockDarkFaceKey;

static BOOL FaceIsDark(UIImage *face) {
    NSNumber *known = objc_getAssociatedObject(face, &kClockDarkFaceKey);
    if (known) return known.boolValue;
    CGImageRef src = face.CGImage;
    BOOL dark = NO;
    if (src) {
        enum { N = 32 };
        uint8_t px[N * N * 4] = {0};
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGContextRef ctx = CGBitmapContextCreate(px, N, N, 8, N * 4, cs, kCGImageAlphaPremultipliedLast | kCGBitmapByteOrderDefault);
        CGColorSpaceRelease(cs);
        if (ctx) {
            CGContextDrawImage(ctx, CGRectMake(0, 0, N, N), src);
            CGContextRelease(ctx);
            // The ring where the hands sweep, inside the numbers: 15% - 30% of the width from the centre.
            double sum = 0; int n = 0;
            for (int y = 0; y < N; y++) for (int x = 0; x < N; x++) {
                double dx = x + 0.5 - N / 2.0, dy = y + 0.5 - N / 2.0, r = sqrt(dx * dx + dy * dy) / N;
                if (r < 0.15 || r > 0.30) continue;
                uint8_t *q = px + (y * N + x) * 4;
                if (q[3] < 128) continue;
                sum += (0.2126 * q[0] + 0.7152 * q[1] + 0.0722 * q[2]) * 255.0 / q[3];
                n++;
            }
            dark = n > 0 && sum / n < 110;
        }
    }
    objc_setAssociatedObject(face, &kClockDarkFaceKey, @(dark), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return dark;
}

static UIImage *StyledClockFace(UIView *view, UIImage *face) {
    if (!face || ![face isKindOfClass:UIImage.class]) return face;
    id icon = [view respondsToSelector:@selector(icon)] ? ((id (*)(id, SEL))objc_msgSend)(view, @selector(icon)) : nil;
    if (!icon) return face;
    return StyledOnce(icon, face, 0);
}

static void UpdateClockHands(UIView *view) {
    if (!gEnabled || !gIconsOn) return;
    UIImage *face = [view respondsToSelector:@selector(contentsImage)] ? ((id (*)(id, SEL))objc_msgSend)(view, @selector(contentsImage)) : nil;
    BOOL dark = [face isKindOfClass:UIImage.class] && objc_getAssociatedObject(face, &kStyledTagKey) && FaceIsDark(face);
    static id invert;
    if (!invert) {
        Class f = NSClassFromString(@"CAFilter");
        if ([f respondsToSelector:@selector(filterWithType:)]) invert = ((id (*)(id, SEL, NSString *))objc_msgSend)(f, @selector(filterWithType:), @"colorInvert");
    }
    if (!invert) return;
    for (NSString *name in @[@"_hours", @"_minutes", @"_hourMinuteDot"]) {
        Ivar iv = class_getInstanceVariable(view.class, name.UTF8String);
        CALayer *l = iv ? object_getIvar(view, iv) : nil;
        if (![l isKindOfClass:CALayer.class]) continue;
        BOOL has = l.filters.count > 0;
        if (dark && !has) l.filters = @[invert];
        else if (!dark && has) l.filters = nil;
    }
}

%group ClockIcon
%hook SBHClockApplicationIconImageView
- (id)contentsImage { return StyledClockFace((UIView *)self, %orig); }
- (id)squareContentsImage { return StyledClockFace((UIView *)self, %orig); }
- (void)layoutSubviews { %orig; UpdateClockHands((UIView *)self); }
%end
%end

%ctor {
    @autoreleasepool {
        NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"";
        gIsSpringBoard = [bundleID isEqualToString:@"com.apple.springboard"];
        BOOL isApp = [NSBundle.mainBundle.bundlePath hasSuffix:@".app"];
        if (!gIsSpringBoard && !isApp) return;

        LoadPrefs();

        // Respring on request from the settings page: Settings itself may not
        // restart SpringBoard, but SpringBoard can restart itself.
        if (gIsSpringBoard) {
            int respringToken;
            notify_register_dispatch("com.stefanncm.glasskit27.respring", &respringToken, dispatch_get_main_queue(), ^(int t) {
                UIApplication *app = UIApplication.sharedApplication;
                SEL relaunch = NSSelectorFromString(@"_relaunchSpringBoardNow");
                if ([app respondsToSelector:relaunch]) { ((void (*)(id, SEL))objc_msgSend)(app, relaunch); return; }
                Class actionClass = NSClassFromString(@"SBSRelaunchAction"), serviceClass = NSClassFromString(@"FBSSystemService");
                id action = actionClass ? ((id (*)(Class, SEL, NSString *, NSUInteger, NSURL *))objc_msgSend)(
                    actionClass, NSSelectorFromString(@"actionWithReason:options:targetURL:"), @"RestartRenderServer", 4, nil) : nil;
                id service = serviceClass ? ((id (*)(Class, SEL))objc_msgSend)(serviceClass, NSSelectorFromString(@"sharedService")) : nil;
                if (action && service)
                    ((void (*)(id, SEL, NSSet *, id))objc_msgSend)(service, NSSelectorFromString(@"sendActions:withResult:"), [NSSet setWithObject:action], nil);
            });
        }

        if (!gEnabled) return;   // nothing is hooked; switching on needs a respring / app relaunch

        if (!gIsSpringBoard && !gAreaOn[LGAreaApp]) return;   // apps: only for glass menus
        if (gIsSpringBoard) {
            if (objc_getClass("MTMaterialView")) %init(SBMaterials);
            if (objc_getClass("SBWallpaperEffectView")) %init(SBWallpaperEffect);
            if (objc_getClass("SBDockView")) %init(Dock);
            if (objc_getClass("SBIconView")) %init(Widgets);
            if (objc_getClass("UICoverSheetButton")) %init(CoverSheetButtons);
            if (objc_getClass("CHUISWidgetHostViewControllerView")) %init(LockWidgets);
            if (objc_getClass("SBHClockApplicationIconImageView")) %init(ClockIcon);
            if (objc_getClass("SBTodayViewController")) %init(TodayPage);
            if (objc_getClass("SBHLibraryViewController")) %init(LibraryPage);
            if (class_getInstanceMethod(objc_getClass("SBHomeScreenOverlayViewController"), NSSelectorFromString(@"_updateBackgroundView"))) %init(LibraryBackground);
            // Control Center's UI may load later than SpringBoard's own classes.
            if (!objc_getClass("CCUIContentModuleContentContainerView"))
                dlopen("/System/Library/PrivateFrameworks/ControlCenterUI.framework/ControlCenterUI", RTLD_LAZY);
            gCCContainerClass = objc_getClass("CCUIContentModuleContentContainerView");
            if (gCCContainerClass) %init(ControlCenter);
            if (gCCContainerClass && class_getInstanceMethod(gCCContainerClass, NSSelectorFromString(@"_setContinuousCornerRadius:"))) %init(CCRadius);
            if (gCCContainerClass && objc_getClass("CCUIContinuousSliderView") && objc_getClass("CCUISteppedSliderView") &&
                objc_getClass("_CCUIBaseSliderContentView") && objc_getClass("MTMaterialView") &&
                class_getInstanceMethod(objc_getClass("MTMaterialView"), NSSelectorFromString(@"_setContinuousCornerRadius:")))
                %init(CCSliderRadius);
            if (objc_getClass("_CCUIBaseSliderContentView")) %init(CCSliders);
            if (objc_getClass("CCUIButtonModuleView") && class_getInstanceMethod(objc_getClass("CCUIButtonModuleView"), @selector(setSelected:))) %init(CCButtons);
            HookIcons();
        }
        %init(Effects);
        if (objc_getClass("_UIContextMenuListView")) %init(ContextMenus);
        if (objc_getClass("_UIEditMenuListView")) %init(EditMenus);

        if (gIsSpringBoard)
            [NSTimer scheduledTimerWithTimeInterval:0.6 repeats:YES block:^(NSTimer *t) { if (gDebug) DebugScan(); }];

        int token;
        notify_register_dispatch(kChanged, &token, dispatch_get_main_queue(), ^(int t) {
            LoadPrefs();
            [gStyledCache removeAllObjects];
            RefreshAll();
        });
    }
}
